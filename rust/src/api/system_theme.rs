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
            // 默认强调色（Material 紫）
            accent: (255, 103, 80, 164),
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

#[cfg(not(target_os = "windows"))]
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
