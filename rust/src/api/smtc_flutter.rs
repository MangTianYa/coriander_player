#[cfg(target_os = "windows")]
use std::sync::{
    atomic::{AtomicU32, Ordering},
    Mutex,
};
#[cfg(target_os = "windows")]
use std::time::Duration;

use flutter_rust_bridge::frb;
#[cfg(target_os = "windows")]
use windows::{
    core::HSTRING,
    Foundation::{EventRegistrationToken, TimeSpan, TypedEventHandler},
    Media::{
        MediaPlaybackStatus, MediaPlaybackType, Playback::MediaPlayer,
        SystemMediaTransportControls, SystemMediaTransportControlsButton,
        SystemMediaTransportControlsButtonPressedEventArgs,
        SystemMediaTransportControlsTimelineProperties,
    },
    Storage::{
        FileProperties::ThumbnailMode,
        StorageFile,
        Streams::{DataWriter, InMemoryRandomAccessStream, RandomAccessStreamReference},
    },
};

use crate::frb_generated::StreamSink;

#[cfg(target_os = "windows")]
use super::{logger::log_to_dart, tag_reader};

#[cfg(target_os = "windows")]
pub struct SMTCFlutter {
    _smtc: Option<SystemMediaTransportControls>,
    _player: Option<MediaPlayer>,
    _button_token: Mutex<Option<i64>>,
    _duration_ms: AtomicU32,
}

#[cfg(not(target_os = "windows"))]
pub struct SMTCFlutter;

pub enum SMTCControlEvent {
    Play,
    Pause,
    Previous,
    Next,
    Unknown,
}

pub enum SMTCState {
    Paused,
    Playing,
}

/// Apis for Flutter
impl SMTCFlutter {
    #[frb(sync)]
    pub fn new() -> Self {
        #[cfg(target_os = "windows")]
        {
            match Self::_new() {
                Ok(v) => v,
                Err(err) => {
                    log_to_dart(format!("SMTC unavailable, running without SMTC: {}", err));
                    Self {
                        _smtc: None,
                        _player: None,
                        _button_token: Mutex::new(None),
                        _duration_ms: AtomicU32::new(0),
                    }
                }
            }
        }
        #[cfg(not(target_os = "windows"))]
        {
            SMTCFlutter
        }
    }

    pub fn subscribe_to_control_events(&self, sink: StreamSink<SMTCControlEvent>) {
        #[cfg(target_os = "windows")]
        {
            let Some(smtc) = self._smtc.as_ref() else {
                return;
            };
            match smtc.ButtonPressed(&TypedEventHandler::<
                SystemMediaTransportControls,
                SystemMediaTransportControlsButtonPressedEventArgs,
            >::new(move |_, event| {
                let Some(args) = event.as_ref() else {
                    return Ok(());
                };
                let Ok(button) = args.Button() else {
                    return Ok(());
                };
                let mapped = match button {
                    SystemMediaTransportControlsButton::Play => SMTCControlEvent::Play,
                    SystemMediaTransportControlsButton::Pause => SMTCControlEvent::Pause,
                    SystemMediaTransportControlsButton::Next => SMTCControlEvent::Next,
                    SystemMediaTransportControlsButton::Previous => SMTCControlEvent::Previous,
                    _ => SMTCControlEvent::Unknown,
                };
                let _ = sink.add(mapped);
                Ok(())
            })) {
                Ok(token) => {
                    if let Ok(mut guard) = self._button_token.lock() {
                        if let Some(old) = guard.replace(token.Value) {
                            let _ = smtc.RemoveButtonPressed(EventRegistrationToken { Value: old });
                        }
                    }
                }
                Err(err) => {
                    log_to_dart(format!("fail to subscribe SMTC button events: {}", err));
                }
            }
        }
        #[cfg(not(target_os = "windows"))]
        {
            // 非 Windows 平台暂不支持系统媒体控制（SMTС），保持 sink 存活但不推送事件
            let _ = (&self, sink);
        }
    }

    pub fn update_state(&self, state: SMTCState) {
        #[cfg(target_os = "windows")]
        {
            if let Err(err) = self._update_state(state) {
                log_to_dart(format!("fail to update state: {}", err));
            }
        }
        #[cfg(not(target_os = "windows"))]
        {
            let _ = (&self, state);
        }
    }

    /// progress, duration: ms
    pub fn update_time_properties(&self, progress: u32) {
        #[cfg(target_os = "windows")]
        {
            if let Err(err) = self._update_time_properties(progress) {
                log_to_dart(format!("fail to update state: {}", err));
            }
        }
        #[cfg(not(target_os = "windows"))]
        {
            let _ = (&self, progress);
        }
    }

    pub fn update_display(
        &self,
        title: String,
        artist: String,
        album: String,
        duration: u32,
        path: String,
    ) {
        #[cfg(target_os = "windows")]
        {
            if let Err(err) = self._update_display(
                HSTRING::from(title),
                HSTRING::from(artist),
                HSTRING::from(album),
                duration,
                HSTRING::from(path),
            ) {
                log_to_dart(format!("fail to update display: {}", err));
            }
        }
        #[cfg(not(target_os = "windows"))]
        {
            let _ = (&self, title, artist, album, duration, path);
        }
    }

    pub fn close(self) {
        #[cfg(target_os = "windows")]
        {
            if let Some(smtc) = self._smtc.as_ref() {
                if let Ok(mut guard) = self._button_token.lock() {
                    if let Some(tok) = guard.take() {
                        let _ = smtc.RemoveButtonPressed(EventRegistrationToken { Value: tok });
                    }
                }
            }
            if let Some(player) = self._player.as_ref() {
                let _ = player.Close();
            }
        }
    }
}

#[cfg(target_os = "windows")]
impl SMTCFlutter {
    fn _init_controls(smtc: &SystemMediaTransportControls) -> Result<(), windows::core::Error> {
        // 下一首
        smtc.SetIsNextEnabled(true)?;
        // 暂停
        smtc.SetIsPauseEnabled(true)?;
        // 播放（恢复）
        smtc.SetIsPlayEnabled(true)?;
        // 上一首
        smtc.SetIsPreviousEnabled(true)?;

        Ok(())
    }

    fn _new() -> Result<Self, windows::core::Error> {
        let _player = MediaPlayer::new()?;
        _player.CommandManager()?.SetIsEnabled(false)?;

        let _smtc = _player.SystemMediaTransportControls()?;
        Self::_init_controls(&_smtc)?;

        Ok(Self {
            _smtc: Some(_smtc),
            _player: Some(_player),
            _button_token: Mutex::new(None),
            _duration_ms: AtomicU32::new(0),
        })
    }

    fn _update_state(&self, state: SMTCState) -> Result<(), windows::core::Error> {
        let Some(smtc) = self._smtc.as_ref() else {
            return Ok(());
        };
        let state = match state {
            SMTCState::Playing => MediaPlaybackStatus::Playing,
            SMTCState::Paused => MediaPlaybackStatus::Paused,
        };
        smtc.SetPlaybackStatus(state)?;

        Ok(())
    }

    /// progress, duration: ms
    fn _update_time_properties(&self, progress: u32) -> Result<(), windows::core::Error> {
        let Some(smtc) = self._smtc.as_ref() else {
            return Ok(());
        };
        let duration = self._duration_ms.load(Ordering::Relaxed);
        let clamped_progress = if duration > 0 && progress > duration {
            duration
        } else {
            progress
        };
        let time_properties = SystemMediaTransportControlsTimelineProperties::new()?;
        time_properties.SetStartTime(TimeSpan { Duration: 0 })?;
        time_properties.SetMinSeekTime(TimeSpan { Duration: 0 })?;
        time_properties.SetEndTime(TimeSpan::from(Duration::from_millis(duration.into())))?;
        time_properties.SetMaxSeekTime(TimeSpan::from(Duration::from_millis(duration.into())))?;
        time_properties.SetPosition(TimeSpan::from(Duration::from_millis(
            clamped_progress.into(),
        )))?;
        smtc.UpdateTimelineProperties(&time_properties)?;

        Ok(())
    }

    fn _ras_ref_from_pic_data(
        picture_data: &[u8],
    ) -> Result<RandomAccessStreamReference, windows::core::Error> {
        let stream = InMemoryRandomAccessStream::new()?;

        let writer = DataWriter::CreateDataWriter(&stream)?;
        writer.WriteBytes(picture_data)?;
        writer.StoreAsync()?.get()?;

        // 调用 DetachStream() 的意义在于“把流从 DataWriter 脱附”，
        // 这样可以安全地释放/关闭 DataWriter 而不影响流的生命周期。
        // stream 不会因为 writer drop 而被销毁
        writer.DetachStream()?;

        stream.Seek(0)?;

        Ok(RandomAccessStreamReference::CreateFromStream(&stream)?)
    }

    fn _load_thumbnail(path: &HSTRING) -> Option<RandomAccessStreamReference> {
        let path_str = path.to_string();
        if path_str.is_empty() {
            return None;
        }
        if let Some(pic_data) = tag_reader::get_picture_from_path(path_str.clone(), 256, 256) {
            if let Ok(stream_ref) = Self::_ras_ref_from_pic_data(&pic_data) {
                return Some(stream_ref);
            }
        }
        let file = StorageFile::GetFileFromPathAsync(path).ok()?.get().ok()?;
        let thumbnail = file
            .GetThumbnailAsyncOverloadDefaultSizeDefaultOptions(ThumbnailMode::MusicView)
            .ok()?
            .get()
            .ok()?;
        RandomAccessStreamReference::CreateFromStream(&thumbnail).ok()
    }

    fn _update_display(
        &self,
        title: HSTRING,
        artist: HSTRING,
        album: HSTRING,
        duration: u32,
        path: HSTRING,
    ) -> Result<(), windows::core::Error> {
        let Some(smtc) = self._smtc.as_ref() else {
            return Ok(());
        };
        self._duration_ms.store(duration, Ordering::Relaxed);
        let updater = smtc.DisplayUpdater()?;
        updater.SetType(MediaPlaybackType::Music)?;

        let time_properties = SystemMediaTransportControlsTimelineProperties::new()?;
        time_properties.SetStartTime(TimeSpan { Duration: 0 })?;
        time_properties.SetEndTime(TimeSpan::from(Duration::from_millis(duration.into())))?;
        time_properties.SetMinSeekTime(TimeSpan { Duration: 0 })?;
        time_properties.SetMaxSeekTime(TimeSpan::from(Duration::from_millis(duration.into())))?;
        smtc.UpdateTimelineProperties(&time_properties)?;

        let music_properties = updater.MusicProperties()?;
        music_properties.SetTitle(&title)?;
        music_properties.SetArtist(&artist)?;
        music_properties.SetAlbumTitle(&album)?;

        if let Some(pic_stream_ref) = Self::_load_thumbnail(&path) {
            let _ = updater.SetThumbnail(&pic_stream_ref);
        }

        updater.Update()?;

        if !(smtc.IsEnabled()?) {
            smtc.SetIsEnabled(true)?;
        }

        Ok(())
    }
}
