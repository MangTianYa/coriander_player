use std::{
    collections::HashSet,
    fs::{self},
    io::{self, Cursor, Write},
    path::{Path, PathBuf},
    sync::{Condvar, Mutex, OnceLock},
    time::{Duration, UNIX_EPOCH},
};

use image::imageops;
use lofty::prelude::{Accessor, AudioFile, ItemKey, TaggedFileExt};
#[cfg(target_os = "windows")]
use windows::{
    core::Interface,
    core::HSTRING,
    Storage::{
        FileProperties::ThumbnailMode,
        StorageFile,
        Streams::{DataReader, IInputStream},
    },
};

use crate::frb_generated::StreamSink;

use super::logger::log_to_dart;

/// K: extension, V: can read tags by using Lofty
static SUPPORT_FORMAT: phf::Map<&'static str, bool> = phf::phf_map! {
    "mp3" => true, "mp2" => false, "mp1" => false,
    "ogg" => true,
    "wav" => true, "wave" => true,
    "aif" => true, "aiff" => true, "aifc" => true,
    // 通过 Windows 系统支持
    "asf" => false, "wma" => false,
    "aac" => true, "adts" => true,
    "m4a" => true,
    "ac3" => false,
    "amr" => false, "3ga" => false,
    "flac" => true,
    "mpc" => true,
    // 插件支持
    "mid" => false,
    "wv" => true, "wvc" => true,
    "opus" => true,
    "dsf" => false, "dff" => false,
    "ape" => true,
};

pub struct IndexActionState {
    /// completed / total
    pub progress: f64,

    /// describe action state
    pub message: String,
}

#[derive(Debug)]
struct Audio {
    title: String,
    artist: String,
    album: String,
    track: Option<u32>,
    /// in secs
    duration: u64,
    /// kbps
    bitrate: Option<u32>,
    sample_rate: Option<u32>,
    /// absolute path
    path: String,
    /// secs since UNIX_EPOCH
    modified: u64,
    /// secs since UNIX_EPOCH
    created: u64,
    /// 标签获取方式
    by: Option<String>,
    /// ReplayGain 曲目增益（dB，参考 -18 LUFS；R128 标签已换算到同一参考）
    replaygain_track_gain: Option<f64>,
    /// ReplayGain 曲目峰值（线性，1.0 表示 0 dBFS）
    replaygain_track_peak: Option<f64>,
    /// ReplayGain 专辑增益（dB，参考 -18 LUFS）
    replaygain_album_gain: Option<f64>,
    /// ReplayGain 专辑峰值（线性）
    replaygain_album_peak: Option<f64>,
}

/// 解析形如 "-6.54 dB" 的增益字符串
fn parse_gain_db(s: &str) -> Option<f64> {
    let s = s.trim();
    let s = s
        .strip_suffix("dB")
        .or_else(|| s.strip_suffix("db"))
        .or_else(|| s.strip_suffix("DB"))
        .unwrap_or(s)
        .trim();
    s.parse::<f64>().ok().filter(|v| v.is_finite())
}

/// 解析峰值字符串（线性）
fn parse_peak(s: &str) -> Option<f64> {
    s.trim()
        .parse::<f64>()
        .ok()
        .filter(|v| v.is_finite() && *v > 0.0)
}

/// 从 Lofty 标签中读取 ReplayGain / R128 信息。
/// R128_TRACK_GAIN / R128_ALBUM_GAIN 以 -23 LUFS 为参考、单位 1/256 dB，
/// 换算为 ReplayGain 的 -18 LUFS 参考（+5 dB），方便后续统一处理。
fn read_replaygain_from_tag(tag: &lofty::tag::Tag) -> (Option<f64>, Option<f64>, Option<f64>, Option<f64>) {
    let mut track_gain = tag
        .get_string(&ItemKey::ReplayGainTrackGain)
        .and_then(parse_gain_db);
    let mut track_peak = tag
        .get_string(&ItemKey::ReplayGainTrackPeak)
        .and_then(parse_peak);
    let mut album_gain = tag
        .get_string(&ItemKey::ReplayGainAlbumGain)
        .and_then(parse_gain_db);
    let mut album_peak = tag
        .get_string(&ItemKey::ReplayGainAlbumPeak)
        .and_then(parse_peak);

    if track_gain.is_none() {
        let r128_track = tag
            .get_string(&ItemKey::Unknown("R128_TRACK_GAIN".to_string()))
            .or_else(|| tag.get_string(&ItemKey::Unknown("r128_track_gain".to_string())))
            .and_then(|s| s.trim().parse::<i32>().ok());
        if let Some(v) = r128_track {
            track_gain = Some(v as f64 / 256.0 + 5.0);
        }
    }
    if album_gain.is_none() {
        let r128_album = tag
            .get_string(&ItemKey::Unknown("R128_ALBUM_GAIN".to_string()))
            .or_else(|| tag.get_string(&ItemKey::Unknown("r128_album_gain".to_string())))
            .and_then(|s| s.trim().parse::<i32>().ok());
        if let Some(v) = r128_album {
            album_gain = Some(v as f64 / 256.0 + 5.0);
        }
    }
    if track_peak.is_none() {
        track_peak = None;
    }
    if album_peak.is_none() {
        album_peak = None;
    }

    (track_gain, track_peak, album_gain, album_peak)
}

impl Audio {
    fn new_with_path(path: impl AsRef<Path>, by: Option<String>) -> Option<Self> {
        let path = path.as_ref();
        Some(Audio {
            title: path.file_name()?.to_string_lossy().to_string(),
            artist: "UNKNOWN".to_string(),
            album: "UNKNOWN".to_string(),
            track: None,
            duration: 0,
            bitrate: None,
            sample_rate: None,
            path: path.to_string_lossy().to_string(),
            modified: 0,
            created: 0,
            by,
            replaygain_track_gain: None,
            replaygain_track_peak: None,
            replaygain_album_gain: None,
            replaygain_album_peak: None,
        })
    }

    fn to_json_value(&self) -> serde_json::Value {
        serde_json::json!({
            "title": self.title,
            "artist": self.artist,
            "album": self.album,
            "track": self.track,
            "duration": self.duration,
            "bitrate": self.bitrate,
            "sample_rate": self.sample_rate,
            "path": self.path,
            "modified": self.modified,
            "created": self.created,
            "by": self.by,
            "replaygain_track_gain": self.replaygain_track_gain,
            "replaygain_track_peak": self.replaygain_track_peak,
            "replaygain_album_gain": self.replaygain_album_gain,
            "replaygain_album_peak": self.replaygain_album_peak
        })
    }

    /// 不支持：None  
    /// Lofty 能获取到信息：read_by_lofty  
    /// 不能的话：read_by_win_music_properties  
    /// 再不能的话：title: filename 代替
    fn read_from_path(path: impl AsRef<Path>) -> Option<Self> {
        let path = path.as_ref();
        let lofty_support: bool =
            *SUPPORT_FORMAT.get(&path.extension()?.to_ascii_lowercase().to_string_lossy())?;

        let file_metadata = match fs::metadata(path) {
            Ok(val) => val,
            Err(err) => {
                log_to_dart(err.to_string());
                return None;
            }
        };
        let modified = file_metadata
            .modified()
            .unwrap_or(UNIX_EPOCH)
            .duration_since(UNIX_EPOCH)
            .unwrap_or(Duration::ZERO)
            .as_secs();
        let created = file_metadata
            .created()
            .unwrap_or(UNIX_EPOCH)
            .duration_since(UNIX_EPOCH)
            .unwrap_or(Duration::ZERO)
            .as_secs();

        if lofty_support {
            if let Some(value) = Self::read_by_lofty(path, modified, created) {
                return Some(value);
            }
        }

        #[cfg(target_os = "windows")]
        {
            match Self::read_by_win_music_properties(path, modified, created) {
                Ok(value) => return Some(value),
                Err(err) => {
                    log_to_dart(format!("{:?}: {}", path, err));
                }
            }
        }

        Self::new_with_path(path, None)
    }

    /// 使用 lofty 获取音乐标签。只在文件名不正确、没有标签或包含不支持的编码时返回 None
    fn read_by_lofty(path: impl AsRef<Path>, modified: u64, created: u64) -> Option<Self> {
        let path = path.as_ref();
        let tagged_file = match lofty::read_from_path(path) {
            Ok(val) => val,
            Err(err) => {
                log_to_dart(format!("{:?}: {}", path, err));
                return None;
            }
        };

        let properties = tagged_file.properties();

        if let Some(tag) = tagged_file
            .primary_tag()
            .or_else(|| tagged_file.first_tag())
        {
            let artist_strs: Vec<_> = tag.get_strings(&ItemKey::TrackArtist).collect();
            let artist = if artist_strs.is_empty() {
                std::borrow::Cow::Borrowed("UNKNOWN").to_string()
            } else {
                artist_strs.join("/")
            };

            let (rg_track_gain, rg_track_peak, rg_album_gain, rg_album_peak) =
                read_replaygain_from_tag(tag);

            return Some(Audio {
                title: tag
                    .title()
                    .unwrap_or(path.file_name()?.to_string_lossy())
                    .to_string(),
                artist,
                album: tag
                    .album()
                    .unwrap_or(std::borrow::Cow::Borrowed("UNKNOWN"))
                    .to_string(),
                track: tag.track(),
                duration: properties.duration().as_secs(),
                bitrate: properties.audio_bitrate(),
                sample_rate: properties.sample_rate(),
                path: path.to_string_lossy().to_string(),
                modified,
                created,
                by: Some("Lofty".to_string()),
                replaygain_track_gain: rg_track_gain,
                replaygain_track_peak: rg_track_peak,
                replaygain_album_gain: rg_album_gain,
                replaygain_album_peak: rg_album_peak,
            });
        }

        return Some(Audio {
            title: path.file_name()?.to_string_lossy().to_string(),
            artist: std::borrow::Cow::Borrowed("UNKNOWN").to_string(),
            album: std::borrow::Cow::Borrowed("UNKNOWN").to_string(),
            track: None,
            duration: properties.duration().as_secs(),
            bitrate: properties.audio_bitrate(),
            sample_rate: properties.sample_rate(),
            path: path.to_string_lossy().to_string(),
            modified,
            created,
            by: Some("Lofty".to_string()),
            replaygain_track_gain: None,
            replaygain_track_peak: None,
            replaygain_album_gain: None,
            replaygain_album_peak: None,
        });
    }

    /// 使用 Windows Api 获取音乐标签。会因为各种原因返回 Err
    #[cfg(target_os = "windows")]
    fn read_by_win_music_properties(
        path: impl AsRef<Path>,
        modified: u64,
        created: u64,
    ) -> Result<Self, windows::core::Error> {
        let path = path.as_ref();
        let storage_file = StorageFile::GetFileFromPathAsync(&HSTRING::from(path))?.get()?;
        let music_properties = storage_file
            .Properties()?
            .GetMusicPropertiesAsync()?
            .get()?;

        let duration: Duration = music_properties.Duration()?.into();

        let mut title = music_properties
            .Title()
            .or_else(|_| storage_file.Name())?
            .to_string();
        if title.is_empty() {
            title = storage_file.Name()?.to_string();
        }

        let mut artist = music_properties
            .Artist()
            .unwrap_or(HSTRING::from("UNKNOWN"))
            .to_string();
        if artist.is_empty() {
            artist = "UNKNOWN".to_string();
        }

        let mut album = music_properties
            .Album()
            .unwrap_or(HSTRING::from("UNKNOWN"))
            .to_string();
        if album.is_empty() {
            album = "UNKNOWN".to_string();
        }

        Ok(Audio {
            title,
            artist,
            album,
            track: Some(music_properties.TrackNumber()?),
            duration: duration.as_secs(),
            bitrate: Some(music_properties.Bitrate()? / 1000),
            sample_rate: None,
            path: path.to_string_lossy().to_string(),
            modified,
            created,
            by: Some("Windows".to_string()),
            replaygain_track_gain: None,
            replaygain_track_peak: None,
            replaygain_album_gain: None,
            replaygain_album_peak: None,
        })
    }
}

#[derive(Debug)]
struct AudioFolder {
    path: String,
    /// secs since UNIX_EPOCH
    modified: u64,
    /// biggest created in audios. secs since UNIX_EPOCH
    latest: u64,
    audios: Vec<Audio>,
}

impl AudioFolder {
    fn to_json_value(&self) -> serde_json::Value {
        let mut audios_json: Vec<serde_json::Value> = vec![];
        for audio in &self.audios {
            audios_json.push(audio.to_json_value());
        }

        serde_json::json!({
            "path": self.path,
            "modified": self.modified,
            "latest": self.latest,
            "audios": audios_json,
        })
    }

    /// 扫描路径为 path 的文件夹
    fn read_from_folder(path: impl AsRef<Path>) -> Result<AudioFolder, io::Error> {
        let path = path.as_ref();

        let dir = match fs::read_dir(path) {
            Ok(val) => val,
            Err(err) => {
                log_to_dart(format!("{:?}: {}", path, err));
                return Err(err);
            }
        };

        let mut file_paths: Vec<PathBuf> = vec![];
        for item in dir {
            let entry = match item {
                Ok(value) => value,
                Err(_) => continue,
            };

            let file_type = match entry.file_type() {
                Ok(value) => value,
                Err(_) => continue,
            };

            if file_type.is_file() && is_supported_audio_path(&entry.path()) {
                file_paths.push(entry.path());
            }
        }

        let audios = read_audios_parallel(&file_paths);
        let mut latest: u64 = 0;
        for audio_item in &audios {
            if audio_item.created > latest {
                latest = audio_item.created;
            }
        }

        if !audios.is_empty() {
            return Ok(AudioFolder {
                path: path.to_string_lossy().to_string(),
                modified: fs::metadata(path)?
                    .modified()?
                    .duration_since(UNIX_EPOCH)
                    .unwrap_or(Duration::ZERO)
                    .as_secs(),
                latest,
                audios,
            });
        }

        Err(io::Error::new(
            io::ErrorKind::NotFound,
            path.to_string_lossy() + " has no music.",
        ))
    }

    /// 扫描路径为 path 的文件夹及其所有子文件夹。
    fn read_from_folder_recursively(
        folder: impl AsRef<Path>,
        result: &mut Vec<Self>,
        scaned_count: &mut u64,
        total_count: &mut u64,
        scaned_folders: &mut HashSet<String>,
        sink: &StreamSink<IndexActionState>,
    ) -> Result<(), io::Error> {
        let folder = folder.as_ref();
        if scaned_folders.contains(&folder.to_string_lossy().to_string()) {
            return Ok(());
        }

        let dir = match fs::read_dir(folder) {
            Ok(val) => val,
            Err(err) => {
                log_to_dart(format!("{:?}: {}", folder, err));
                return Ok(());
            }
        };

        let _ = sink.add(IndexActionState {
            progress: *scaned_count as f64 / *total_count as f64,
            message: String::from("正在扫描 ") + &folder.to_string_lossy(),
        });

        scaned_folders.insert(folder.to_string_lossy().to_string());
        let mut file_paths: Vec<PathBuf> = vec![];

        for item in dir {
            let entry = match item {
                Ok(value) => value,
                Err(err) => {
                    log_to_dart(err.to_string());
                    continue;
                }
            };

            let file_type = match entry.file_type() {
                Ok(value) => value,
                Err(err) => {
                    log_to_dart(err.to_string());
                    continue;
                }
            };

            if file_type.is_dir() {
                *total_count += 1;
                let _ = Self::read_from_folder_recursively(
                    entry.path(),
                    result,
                    scaned_count,
                    total_count,
                    scaned_folders,
                    sink,
                );
            } else if is_supported_audio_path(&entry.path()) {
                file_paths.push(entry.path());
            }
        }

        // 并行读取本文件夹内音频标签，加快安卓端扫描速度
        let audios = read_audios_parallel(&file_paths);
        let mut latest: u64 = 0;
        for metadata in &audios {
            if metadata.created > latest {
                latest = metadata.created;
            }
        }

        if !audios.is_empty() {
            if let Ok(metadata) = fs::metadata(folder) {
                if let Ok(modified) = metadata.modified() {
                    result.push(AudioFolder {
                        path: folder.to_string_lossy().to_string(),
                        modified: modified
                            .duration_since(UNIX_EPOCH)
                            .unwrap_or(Duration::ZERO)
                            .as_secs(),
                        latest,
                        audios,
                    });
                }
            }
        }

        *scaned_count += 1;
        let _ = sink.add(IndexActionState {
            progress: *scaned_count as f64 / *total_count as f64,
            message: String::new(),
        });

        Ok(())
    }
}

/// 根据扩展名判断文件是否为可扫描的音频格式
fn is_supported_audio_path(path: &Path) -> bool {
    path.extension()
        .and_then(|e| e.to_str())
        .map(|e| SUPPORT_FORMAT.contains_key(e.to_ascii_lowercase().as_str()))
        .unwrap_or(false)
}

/// 并行读取多个音频文件的标签（最多 4 线程，保持输入顺序）。
fn read_audios_parallel(paths: &[PathBuf]) -> Vec<Audio> {
    if paths.is_empty() {
        return Vec::new();
    }
    let threads = std::thread::available_parallelism()
        .map(|n| n.get())
        .unwrap_or(1)
        .clamp(1, 4);
    if threads <= 1 || paths.len() < 4 {
        return paths
            .iter()
            .filter_map(|p| Audio::read_from_path(p))
            .collect();
    }
    let chunk_size = (paths.len() + threads - 1) / threads;
    let mut results: Vec<Vec<Audio>> = Vec::new();
    std::thread::scope(|scope| {
        let mut handles = Vec::new();
        for chunk in paths.chunks(chunk_size) {
            handles.push(scope.spawn(move || {
                chunk
                    .iter()
                    .filter_map(|p| Audio::read_from_path(p))
                    .collect::<Vec<Audio>>()
            }));
        }
        for handle in handles {
            if let Ok(audios) = handle.join() {
                results.push(audios);
            }
        }
    });
    results.into_iter().flatten().collect()
}

#[cfg(target_os = "windows")]
fn _get_picture_by_windows(path: &String) -> Result<Vec<u8>, windows::core::Error> {
    let file = StorageFile::GetFileFromPathAsync(&HSTRING::from(path))?.get()?;
    let thumbnail = file
        .GetThumbnailAsyncOverloadDefaultSizeDefaultOptions(ThumbnailMode::MusicView)?
        .get()?;

    let size = thumbnail.Size()? as u32;
    let stream: IInputStream = thumbnail.cast()?;

    let mut buffer = vec![0u8; size as usize];
    let data_reader = DataReader::CreateDataReader(&stream)?;
    data_reader.LoadAsync(size)?.get()?;
    data_reader.ReadBytes(&mut buffer)?;

    data_reader.Close()?;
    stream.Close()?;

    Ok(buffer)
}

fn _get_picture_by_lofty(path: &String) -> Option<Vec<u8>> {
    if let Ok(tagged_file) = lofty::read_from_path(&path) {
        let tag = tagged_file
            .primary_tag()
            .or_else(|| tagged_file.first_tag())?;

        return Some(tag.pictures().first()?.data().to_vec());
    }

    None
}

/// 限制封面图片并发解码数（最多 2 路并行）：
/// 避免滚动大曲库时 30+ 线程池同时解码高分辨率 FLAC 内嵌封面导致 glibc 创建大量
/// 线程私有 malloc arena 并长期滞留数百 MB 匿名内存。
struct CoverDecodeGuard {
    lock: &'static (Mutex<usize>, Condvar),
}

impl CoverDecodeGuard {
    fn acquire() -> Self {
        static SEM: OnceLock<(Mutex<usize>, Condvar)> = OnceLock::new();
        let lock = SEM.get_or_init(|| (Mutex::new(2), Condvar::new()));
        let mut avail = lock.0.lock().unwrap_or_else(|e| e.into_inner());
        while *avail == 0 {
            avail = lock.1.wait(avail).unwrap_or_else(|e| e.into_inner());
        }
        *avail -= 1;
        Self { lock }
    }
}

impl Drop for CoverDecodeGuard {
    fn drop(&mut self) {
        let mut avail = self.lock.0.lock().unwrap_or_else(|e| e.into_inner());
        *avail += 1;
        self.lock.1.notify_one();
    }
}

#[cfg(all(target_os = "linux", target_env = "gnu"))]
fn maybe_trim_linux_heap() {
    use std::sync::atomic::{AtomicUsize, Ordering};
    extern "C" {
        fn malloc_trim(pad: usize) -> std::os::raw::c_int;
    }
    static DECODES: AtomicUsize = AtomicUsize::new(0);
    if (DECODES.fetch_add(1, Ordering::Relaxed) + 1) % 16 == 0 {
        unsafe {
            malloc_trim(0);
        }
    }
}

/// for Flutter  
/// 如果无法通过 Lofty 获取则通过 Windows 获取
pub fn get_picture_from_path(path: String, width: u32, height: u32) -> Option<Vec<u8>> {
    let _guard = CoverDecodeGuard::acquire();
    #[cfg(target_os = "windows")]
    let mut pic_option = _get_picture_by_lofty(&path);
    #[cfg(not(target_os = "windows"))]
    let pic_option = _get_picture_by_lofty(&path);

    #[cfg(target_os = "windows")]
    if pic_option.is_none() {
        pic_option = match _get_picture_by_windows(&path) {
            Ok(val) => Some(val),
            Err(err) => {
                log_to_dart(format!("fail to get pic: {}", err));
                None
            }
        };
    }

    let result = match pic_option {
        Some(pic) => {
            if let Ok(loaded_pic) = image::load_from_memory(&pic) {
                // 图片本身不超过目标尺寸时直接返回原始字节，避免无意义的重新编码
                if loaded_pic.width() <= width && loaded_pic.height() <= height {
                    Some(pic)
                } else {
                    // 计算新的宽高，保持原比例
                    let pic_ratio = loaded_pic.width() as f32 / loaded_pic.height() as f32;

                    let (result_width, result_height) = if pic_ratio > 1.0 {
                        (width, ((width as f32 / pic_ratio).round() as u32).max(1))
                    } else {
                        (((height as f32 * pic_ratio).round() as u32).max(1), height)
                    };

                    // 缩略图使用快速缩放 + JPEG 编码（比 PNG 编码快很多），
                    // 降低滚动加载封面时的 CPU 占用与卡顿
                    let resized_img =
                        imageops::thumbnail(&loaded_pic.to_rgb8(), result_width, result_height);

                    let mut output = Cursor::new(Vec::new());
                    if image::DynamicImage::ImageRgb8(resized_img)
                        .write_to(&mut output, image::ImageFormat::Jpeg)
                        .is_ok()
                    {
                        Some(output.into_inner())
                    } else {
                        Some(pic)
                    }
                }
            } else {
                Some(pic)
            }
        }
        None => None,
    };

    #[cfg(all(target_os = "linux", target_env = "gnu"))]
    maybe_trim_linux_heap();

    result
}

fn _get_lyric_from_lofty(path: &String) -> Option<String> {
    if let Ok(tagged_file) = lofty::read_from_path(&path) {
        let tag = tagged_file
            .primary_tag()
            .or_else(|| tagged_file.first_tag())?;
        let lyric_tag = tag.get(&ItemKey::Lyrics)?;
        let lyric = lyric_tag.value().text()?;

        return Some(lyric.to_string());
    }

    None
}

fn _get_lyric_from_lrc_file(path: &String) -> anyhow::Result<String> {
    let mut lrc_file_path = PathBuf::from(path);
    lrc_file_path.set_extension("lrc");

    let lrc_bytes = fs::read(lrc_file_path)?;

    let is_le = lrc_bytes.starts_with(&[0xFF, 0xFE]);
    let is_utf16 = (is_le || lrc_bytes.starts_with(&[0xFE, 0xFF])) && lrc_bytes.len() % 2 == 0;

    if is_utf16 {
        let convert_fn = match is_le {
            true => u16::from_le_bytes,
            false => u16::from_be_bytes,
        };

        let mut u16_bytes: Vec<u16> = vec![];
        let mut chunk_iter = lrc_bytes.chunks_exact(2);
        chunk_iter.next();

        for chunk in chunk_iter {
            u16_bytes.push(convert_fn([chunk[0], chunk[1]]));
        }
        return Ok(String::from_utf16(&u16_bytes)?);
    }

    return Ok(String::from_utf8(lrc_bytes)?);
}

/// for Flutter   
/// 只支持读取 ID3V2, VorbisComment, Mp4Ilst 存储的内嵌歌词
/// 以及相同目录相同文件名的 .lrc 外挂歌词（utf-8 or utf-16）
pub fn get_lyric_from_path(path: String) -> Option<String> {
    return _get_lyric_from_lofty(&path).or_else(|| match _get_lyric_from_lrc_file(&path) {
        Ok(val) => Some(val),
        Err(err) => {
            log_to_dart(format!("fail to get lrc: {}", err.to_string()));
            None
        }
    });
}

/// for Flutter  
/// 扫描给定路径下所有子文件夹（包括自己）的音乐文件并把索引保存在 index_path/index.json。
pub fn build_index_from_folders_recursively(
    folders: Vec<String>,
    index_path: String,
    sink: StreamSink<IndexActionState>,
) -> Result<(), io::Error> {
    let mut audio_folders: Vec<AudioFolder> = vec![];
    let mut scaned: u64 = 0;
    let mut total: u64 = folders.len() as u64;
    let mut scaned_folders: HashSet<String> = HashSet::new();

    for item in &folders {
        let _ = AudioFolder::read_from_folder_recursively(
            Path::new(item),
            &mut audio_folders,
            &mut scaned,
            &mut total,
            &mut scaned_folders,
            &sink,
        );
    }

    let mut audio_folders_json: Vec<serde_json::Value> = vec![];
    for item in &audio_folders {
        audio_folders_json.push(item.to_json_value());
    }
    let json_value = serde_json::json!({
        "version": 111,
        "folders": audio_folders_json,
    });

    let mut index_path = PathBuf::from(index_path);
    index_path.push("index.json");
    fs::File::create(index_path)?.write_all(json_value.to_string().as_bytes())?;

    Ok(())
}

fn _update_index_below_1_1_0(
    index: &serde_json::Value,
    index_path: &PathBuf,
    sink: &StreamSink<IndexActionState>,
) -> Result<(), io::Error> {
    let mut audio_folders_json: Vec<serde_json::Value> = vec![];
    let folders = index.as_array().unwrap();
    for item in folders {
        let path = item["path"].as_str().unwrap();
        let _ = sink.add(IndexActionState {
            progress: audio_folders_json.len() as f64 / folders.len() as f64,
            message: String::from("正在扫描 ") + path,
        });
        let folder_path = Path::new(path);
        if let Ok(audio_folder) = AudioFolder::read_from_folder(folder_path) {
            audio_folders_json.push(audio_folder.to_json_value());
            let _ = sink.add(IndexActionState {
                progress: audio_folders_json.len() as f64 / folders.len() as f64,
                message: String::new(),
            });
        }
    }
    fs::File::create(index_path)?.write_all(
        serde_json::json!({
            "version": 111,
            "folders": audio_folders_json,
        })
        .to_string()
        .as_bytes(),
    )?;

    Ok(())
}

/// for Flutter   
/// 读取 index_path/index.json，检查更新。不可能重新读取被修改的文件夹下所有的音乐标签，这样太耗时。  
///
/// [LOWEST_VERSION] 指定可以继承的 index 的最低版本。
/// 如果 index version < [LOWEST_VERSION] 或者是 index 根本没有 version 再或者格式不符合要求，就转到
/// [_update_index_below_1_1_0] 更新 index；
/// 如果 index version >= [LOWEST_VERSION] 则进行更新。
///
/// 如果文件夹不存在，删除记录。  
/// 遍历文件夹索引：
/// 1. 判断文件是否存在，不存在则删除记录
/// 2. 如果文件被修改（再次读取到的 modified > 记录的 modified），重新读取标签；没有则跳过它
///    （原地重写标签不会改变目录 mtime，因此每个文件夹都会逐个检查文件 mtime）
/// 3. 如果文件夹被修改（再次读取到的 modified > 记录的 modified），更新文件夹记录并扫描新增（读取到的 created > 记录的 latest）的音乐文件
pub fn update_index(index_path: String, sink: StreamSink<IndexActionState>) -> anyhow::Result<()> {
    let mut index_path = PathBuf::from(index_path);
    index_path.push("index.json");
    let index = fs::read(&index_path)?;
    let mut index: serde_json::Value = serde_json::from_slice(&index)?;

    let version = index["version"].as_u64();
    if version.is_none() {
        return Ok(_update_index_below_1_1_0(&index, &index_path, &sink)?);
    }

    // 索引版本 < 111：一次性重新读取所有曲目标签，补充 ReplayGain / R128 字段
    if version.unwrap_or(0) < 111 {
        if let Some(folders_val) = index["folders"].as_array_mut() {
            for folder_item in folders_val.iter_mut() {
                if let Some(audios) = folder_item["audios"].as_array_mut() {
                    for audio_item in audios.iter_mut() {
                        if let Some(path) = audio_item["path"].as_str() {
                            if let Some(new_audio) = Audio::read_from_path(Path::new(path)) {
                                *audio_item = new_audio.to_json_value();
                            }
                        }
                    }
                }
            }
        }
        index["version"] = serde_json::json!(111);
    }

    let Some(folders) = index["folders"].as_array_mut() else {
        return Ok(());
    };
    // 删除访问不到的文件夹的记录
    folders.retain(|item| {
        item["path"]
            .as_str()
            .map(|p| Path::new(p).exists())
            .unwrap_or(false)
    });

    let mut known_folders: HashSet<String> = folders
        .iter()
        .filter_map(|item| item["path"].as_str().map(|s| s.to_string()))
        .collect();
    let mut new_subdirs: Vec<PathBuf> = vec![];

    let mut updated = 0;
    let total = folders.len().max(1);

    for folder_item in folders.iter_mut() {
        let Some(folder_path) = folder_item["path"].as_str().map(|s| s.to_string()) else {
            continue;
        };
        let latest = folder_item["latest"].as_u64().unwrap_or(0);
        let old_folder_modified = folder_item["modified"].as_u64().unwrap_or(0);

        let new_folder_modified = match fs::metadata(&folder_path) {
            Ok(value) => match value.modified() {
                Ok(value) => value
                    .duration_since(UNIX_EPOCH)
                    .unwrap_or(Duration::ZERO)
                    .as_secs(),
                Err(_) => continue,
            },
            Err(_) => continue,
        };

        // 文件夹自身被修改（有文件增删、重命名）时更新记录并扫描新增文件
        let folder_changed = new_folder_modified > old_folder_modified;
        if folder_changed {
            let _ = sink.add(IndexActionState {
                progress: updated as f64 / total as f64,
                message: String::from("正在更新 ") + &folder_path,
            });

            folder_item["modified"] = serde_json::json!(new_folder_modified);
        }

        // 删除访问不到的文件记录并按路径去重
        let Some(audios) = folder_item["audios"].as_array_mut() else {
            continue;
        };
        let mut existing_paths: HashSet<String> = HashSet::new();
        audios.retain(|item| {
            let Some(path) = item["path"].as_str() else {
                return false;
            };
            if !Path::new(path).exists() {
                return false;
            }
            existing_paths.insert(path.to_string())
        });

        // 检查已有文件是否被修改。
        // 原地修改文件内容（例如用 rsgain 等工具重写 ReplayGain 标签）不会更新目录 mtime，
        // 因此即使文件夹未变化也要逐个比对文件 mtime，变化时重新读取标签。
        for audio_item in &mut *audios {
            let old_audio_modified = audio_item["modified"].as_u64().unwrap_or(0);
            let Some(audio_path) = audio_item["path"].as_str() else {
                continue;
            };
            let new_audio_modified = match fs::metadata(audio_path) {
                Ok(value) => match value.modified() {
                    Ok(value) => value
                        .duration_since(UNIX_EPOCH)
                        .unwrap_or(Duration::ZERO)
                        .as_secs(),
                    Err(_) => continue,
                },
                Err(_) => continue,
            };
            // 跳过没有被修改的文件
            if new_audio_modified <= old_audio_modified {
                continue;
            }

            // 重新读取被修改的音乐文件的标签并更新
            if let Some(modified_audio) = Audio::read_from_path(Path::new(audio_path)) {
                *audio_item = modified_audio.to_json_value();
            }
        }

        // 按已有路径集合差集发现新增文件（不再依赖 Android FUSE 不支持的 created()），
        // 同时收集新建子目录在循环外递归扫描。
        if let Ok(dir) = fs::read_dir(&folder_path) {
            let mut new_latest: u64 = latest;
            for entry in dir.flatten() {
                let file_type = match entry.file_type() {
                    Ok(value) => value,
                    Err(_) => continue,
                };
                let entry_path = entry.path();
                let entry_path_str = entry_path.to_string_lossy().to_string();
                if file_type.is_dir() {
                    if folder_changed && !known_folders.contains(&entry_path_str) {
                        new_subdirs.push(entry_path);
                    }
                    continue;
                }
                if existing_paths.contains(&entry_path_str) {
                    continue;
                }
                if let Some(new_audio) = Audio::read_from_path(&entry_path) {
                    if new_audio.modified > new_latest {
                        new_latest = new_audio.modified;
                    }
                    existing_paths.insert(entry_path_str);
                    audios.push(new_audio.to_json_value());
                }
            }
            folder_item["latest"] = serde_json::json!(new_latest);
        }

        updated += 1;
        let _ = sink.add(IndexActionState {
            progress: updated as f64 / total as f64,
            message: String::new(),
        });
    }

    if !new_subdirs.is_empty() {
        let mut added_folders: Vec<AudioFolder> = vec![];
        let mut scaned: u64 = 0;
        let mut sub_total: u64 = new_subdirs.len() as u64;
        for subdir in &new_subdirs {
            let _ = AudioFolder::read_from_folder_recursively(
                subdir,
                &mut added_folders,
                &mut scaned,
                &mut sub_total,
                &mut known_folders,
                &sink,
            );
        }
        for af in added_folders {
            folders.push(af.to_json_value());
        }
    }

    let tmp_path = index_path.with_extension("json.tmp");
    fs::File::create(&tmp_path)?.write_all(index.to_string().as_bytes())?;
    fs::rename(&tmp_path, &index_path)?;

    Ok(())
}
