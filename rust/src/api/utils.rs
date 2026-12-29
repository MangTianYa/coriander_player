// show a file in explorer,
// select a directory path,
// open a link in browser, ...

use super::logger::log_to_dart;

#[cfg(target_os = "windows")]
use windows::{
    core::{h, Interface, HSTRING},
    Foundation::Uri,
    Storage::{Pickers::FolderPicker, StorageFile},
    System::{FolderLauncherOptions, Launcher},
    Win32::UI::{Shell::IInitializeWithWindow, WindowsAndMessaging::GetForegroundWindow},
};

/// path: 文件或文件夹的绝对路径。
/// 会打开父级目录并选择路径指向的项。
pub fn show_in_explorer(path: String) -> bool {
    #[cfg(target_os = "windows")]
    {
        match _show_in_explorer(path) {
            Ok(val) => val,
            Err(err) => {
                log_to_dart(format!("fail to show in explorer: {}", err));
                false
            }
        }
    }
    #[cfg(target_os = "linux")]
    {
        _show_in_explorer_linux(&path)
    }
    #[cfg(not(any(target_os = "windows", target_os = "linux")))]
    {
        let _ = path;
        log_to_dart("show_in_explorer is not supported on this platform".to_string());
        false
    }
}

#[cfg(target_os = "linux")]
fn _percent_encode_file_uri(path: &str) -> String {
    let mut out = String::from("file://");
    for byte in path.as_bytes() {
        let b = *byte;
        let is_unreserved = b.is_ascii_alphanumeric()
            || matches!(b, b'/' | b'-' | b'_' | b'.' | b'~');
        if is_unreserved {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{:02X}", b));
        }
    }
    out
}

#[cfg(target_os = "linux")]
fn _show_in_explorer_linux(path: &str) -> bool {
    use std::path::Path;
    use std::process::Command;

    let file_uri = _percent_encode_file_uri(path);
    // 优先通过 freedesktop FileManager1 D-Bus 接口在文件管理器中高亮选中目标文件
    let dbus_ok = Command::new("gdbus")
        .args([
            "call",
            "--session",
            "--dest",
            "org.freedesktop.FileManager1",
            "--object-path",
            "/org/freedesktop/FileManager1",
            "--method",
            "org.freedesktop.FileManager1.ShowItems",
            &format!("['{}']", file_uri.replace('\'', "%27")),
            "",
        ])
        .status()
        .map(|s| s.success())
        .unwrap_or(false);
    if dbus_ok {
        return true;
    }

    // 回退：直接用 xdg-open 打开所在父目录
    let target_dir = Path::new(path)
        .parent()
        .map(|p| p.to_string_lossy().to_string())
        .unwrap_or_else(|| path.to_string());
    match Command::new("xdg-open").arg(&target_dir).spawn() {
        Ok(_) => true,
        Err(err) => {
            log_to_dart(format!("fail to open parent dir with xdg-open: {}", err));
            false
        }
    }
}

#[cfg(target_os = "windows")]
fn _show_in_explorer(path: String) -> Result<bool, windows::core::Error> {
    let file = StorageFile::GetFileFromPathAsync(&HSTRING::from(path))?.get()?;

    let options: FolderLauncherOptions = FolderLauncherOptions::new()?;
    let select_items = options.ItemsToSelect()?;
    select_items.Append(&file)?;

    Launcher::LaunchFolderPathWithOptionsAsync(&file.GetParentAsync()?.get()?.Path()?, &options)?
        .get()
}

pub fn pick_single_folder() -> Option<String> {
    #[cfg(target_os = "windows")]
    {
        match _pick_single_folder() {
            Ok(value) => Some(value),
            Err(_) => None,
        }
    }
    #[cfg(not(target_os = "windows"))]
    {
        log_to_dart("pick_single_folder is not supported on this platform".to_string());
        None
    }
}

#[cfg(target_os = "windows")]
fn _pick_single_folder() -> Result<String, windows::core::Error> {
    let folder_picker = FolderPicker::new()?;

    unsafe {
        let hwnd = GetForegroundWindow();
        // see https://learn.microsoft.com/en-us/windows/apps/develop/ui-input/display-ui-objects#winui-3-with-c
        // see https://github.com/artiga033/winui_rust/blob/b90df60bfc18c33dfd63c380dcf0b615052105be/src/main.rs#L73
        let initialize_with_window = folder_picker.cast::<IInitializeWithWindow>()?;
        initialize_with_window.Initialize(hwnd)?;
    }

    folder_picker.FileTypeFilter()?.Append(h!("*"))?;
    let folder = folder_picker.PickSingleFolderAsync()?.get()?;

    Ok(folder.Path()?.to_string())
}

pub fn launch_in_browser(uri: String) -> bool {
    #[cfg(target_os = "windows")]
    {
        match _launch_in_browser(uri) {
            Ok(val) => val,
            Err(err) => {
                log_to_dart(format!("fail to launch in browser: {}", err));
                false
            }
        }
    }
    #[cfg(target_os = "linux")]
    {
        match std::process::Command::new("xdg-open").arg(&uri).spawn() {
            Ok(_) => true,
            Err(err) => {
                log_to_dart(format!("fail to launch in browser via xdg-open: {}", err));
                false
            }
        }
    }
    #[cfg(not(any(target_os = "windows", target_os = "linux")))]
    {
        let _ = uri;
        log_to_dart("launch_in_browser is not supported on this platform".to_string());
        false
    }
}

#[cfg(target_os = "windows")]
fn _launch_in_browser(uri: String) -> Result<bool, windows::core::Error> {
    Launcher::LaunchUriAsync(&Uri::CreateUri(&HSTRING::from(uri))?)?.get()
}
