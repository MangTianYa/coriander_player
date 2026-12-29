use flutter_rust_bridge::frb;

pub struct SystemTheme {
    /// a, r, g, b
    pub fore: (u8, u8, u8, u8),
    /// a, r, g, b
    pub accent: (u8, u8, u8, u8),
}

impl SystemTheme {
    #[allow(dead_code)]
    fn default() -> Self {
        SystemTheme {
            // 白色前景 → 判定为暗色主题
            fore: (255, 255, 255, 255),
            // 默认强调色（Mochi 鼠尾草青绿 #2B6A5A）
            accent: (255, 43, 106, 90),
        }
    }
}

#[cfg(target_os = "windows")]
mod imp {
    use super::super::logger::log_to_dart;
    use super::SystemTheme;
    use flutter_rust_bridge::frb;
    use windows::UI::ViewManagement::{UIColorType, UISettings};

    impl SystemTheme {
        fn from_ui_settings(ui_settings: UISettings) -> Result<Self, windows::core::Error> {
            let fore = ui_settings.GetColorValue(UIColorType::Foreground)?;
            let accent = ui_settings.GetColorValue(UIColorType::Accent)?;

            Ok(SystemTheme {
                fore: (fore.A, fore.R, fore.G, fore.B),
                accent: (accent.A, accent.R, accent.G, accent.B),
            })
        }

        fn _get_system_theme() -> Result<SystemTheme, windows::core::Error> {
            SystemTheme::from_ui_settings(UISettings::new()?)
        }

        #[frb(sync)]
        pub fn get_system_theme() -> SystemTheme {
            match Self::_get_system_theme() {
                Ok(value) => value,
                Err(err) => {
                    log_to_dart(format!("fail to get sys theme: {}", err));
                    return SystemTheme::default();
                }
            }
        }
    }
}

#[cfg(target_os = "linux")]
mod imp {
    use super::SystemTheme;
    use flutter_rust_bridge::frb;
    use std::process::Command;

    /// 调用 XDG Desktop Portal 读取桌面外观设置（GNOME / KDE / Hyprland / XFCE 通用）。
    fn read_portal_setting(key: &str) -> Option<String> {
        let output = Command::new("gdbus")
            .args([
                "call",
                "--session",
                "--dest",
                "org.freedesktop.portal.Desktop",
                "--object-path",
                "/org/freedesktop/portal/desktop",
                "--method",
                "org.freedesktop.portal.Settings.Read",
                "org.freedesktop.appearance",
                key,
            ])
            .output()
            .ok()?;
        if !output.status.success() {
            return None;
        }
        String::from_utf8(output.stdout).ok()
    }

    /// 解析 `color-scheme`：portal 规范 1=Prefer Dark, 2=Prefer Light, 0=No preference。
    fn parse_color_scheme_is_dark(raw: &str) -> Option<bool> {
        if raw.contains("uint32 1") {
            Some(true)
        } else if raw.contains("uint32 2") {
            Some(false)
        } else {
            None
        }
    }

    /// 解析 `accent-color`：形如 `(<< (0.168, 0.415, 0.352) >>,)` 的 RGB 浮点三元组（0.0..=1.0）。
    fn parse_accent_rgb(raw: &str) -> Option<(u8, u8, u8, u8)> {
        let mut nums = Vec::with_capacity(3);
        let mut cur = String::new();
        for ch in raw.chars() {
            if ch.is_ascii_digit() || ch == '.' || ch == '-' {
                cur.push(ch);
            } else if !cur.is_empty() {
                if let Ok(v) = cur.parse::<f64>() {
                    if v.is_finite() && (0.0..=1.0).contains(&v) {
                        nums.push(v);
                        if nums.len() == 3 {
                            break;
                        }
                    }
                }
                cur.clear();
            }
        }
        if nums.len() < 3 && !cur.is_empty() {
            if let Ok(v) = cur.parse::<f64>() {
                if v.is_finite() && (0.0..=1.0).contains(&v) {
                    nums.push(v);
                }
            }
        }
        if nums.len() == 3 {
            let r = (nums[0] * 255.0).round().clamp(0.0, 255.0) as u8;
            let g = (nums[1] * 255.0).round().clamp(0.0, 255.0) as u8;
            let b = (nums[2] * 255.0).round().clamp(0.0, 255.0) as u8;
            return Some((255, r, g, b));
        }
        None
    }

    impl SystemTheme {
        #[frb(sync)]
        pub fn get_system_theme() -> SystemTheme {
            let mut theme = SystemTheme::default();
            if let Some(raw_scheme) = read_portal_setting("color-scheme") {
                if let Some(is_dark) = parse_color_scheme_is_dark(&raw_scheme) {
                    theme.fore = if is_dark {
                        (255, 255, 255, 255)
                    } else {
                        (255, 0, 0, 0)
                    };
                }
            }
            if let Some(raw_accent) = read_portal_setting("accent-color") {
                if let Some(accent) = parse_accent_rgb(&raw_accent) {
                    theme.accent = accent;
                }
            }
            theme
        }
    }
}

#[cfg(not(any(target_os = "windows", target_os = "linux")))]
mod imp {
    use super::SystemTheme;
    use flutter_rust_bridge::frb;

    impl SystemTheme {
        #[frb(sync)]
        pub fn get_system_theme() -> SystemTheme {
            SystemTheme::default()
        }
    }
}
