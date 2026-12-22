# Coriander Player

**平台**：Windows 10/11（`x64`） · Android 5.0+（`arm64-v8a`） ｜ **框架**：Flutter 3.27.4 + Rust + BASS ｜ **许可证**：[GPL-3.0](LICENSE)

一套代码同时运行在 Windows 与 Android 上的跨平台本地 / Jellyfin 音乐播放器：Flutter 负责界面与交互，Rust 负责音频标签读取与系统集成，Un4seen BASS 负责解码，并为双端分别实现了真正的「独占位完美输出」——Windows 走 **WASAPI 独占**，Android 走自研 **USB Audio Host（usbfs 等时 URB）直通 USB DAC**。

> [!NOTE]
> 本项目是 [Ferry-200/coriander_player](https://github.com/Ferry-200/coriander_player) 的 Fork，在原版桌面播放器的基础上持续扩展了完整 Android 端适配、USB 独占驱动、APP 数字/硬件音量管线、Salt Player 风格移动端交互、Jellyfin 串流与音量平衡等能力。

> [!IMPORTANT]
> 本 Fork 的改动主要由 AI 完成。仓库维护者负责提出需求、测试反馈与方向把控；设计取舍与潜在缺陷由 AI 承担，与原项目作者无关。

---

## 核心特性一览

| 维度 | 说明 |
| :--- | :--- |
| **运行平台** | Windows 10/11（`x64`）、Android 5.0+（`arm64-v8a`，适配 Android 15+ 16 KB 页大小） |
| **音频解码** | Un4seen BASS + 全套插件（FLAC / APE / DSD / WavPack / Opus / AAC / MP3 / MIDI 等） |
| **位完美独占** | Windows：WASAPI 独占；Android：自研 C 驱动 `libcoriander_usb.so`（UAC 1.0/2.0，usbfs 等时直通） |
| **共享输出** | Windows：WASAPI 共享；Android：AAudio / OpenSL ES / Direct（实验性）/ AudioTrack 即时切换 |
| **音量管线** | 独占模式支持高精度 APP 数字音量（`-54 dB` 对数曲线）与 DAC 硬件音量（Feature Unit）自由切换 |
| **响度平衡** | 优先读取 ReplayGain / EBU R128 标签；Windows 支持后台响度分析与内置 `rsgain` 自动写入标签 |
| **曲库与流媒体** | 多文件夹递归扫描与增量去重索引、歌单管理、Jellyfin 原文件直连串流、本地/在线歌词匹配 |
| **界面与交互** | 自建 SaltUI 设计令牌、莫奈动态取色、自定义背景与全局高斯模糊、跟手手势转场、预测性返回 |
| **自动发布** | 推送 `main` 后经 GitHub Actions 自动运行测试、递增版本、构建双端产物并发布 Release |

---

## 相比原版的主要演进

- **完整 Android 端重构**：覆盖音频读取权限、SAF 目录选择、前台播放服务、`MediaSession` 通知栏 / 锁屏 / 蓝牙控制、音频焦点管理（含短暂提示 Ducking）、唤醒锁、后台状态自动持久化、预测性返回手势。
- **Android USB 独占输出（位完美）**：彻底绕过 Android AudioFlinger 与系统 USB Audio HAL，直接通过 Linux `usbfs` 等时 URB 将原始 PCM 送往 USB DAC。
- **APP 数字音量 & DAC 硬件音量双路径**：
  - 数字音量在原生生产者线程以 ppm 精度做 10 ms 线性平滑增益，兼容所有 DAC 并与手机音量键双向同步；
  - 硬件音量直控 DAC Feature Unit（兼容 Master 与 L/R 分声道控制），软件增益恒为 1.0 保持位完美，锁屏通过远程 `VolumeProvider` 响应机身音量键。
- **Salt Player 风格移动端界面**：底部悬浮迷你播放条（上滑跟手展开播放页）、播放页下拉跟手关闭、左右滑动切换「播放列表 / 封面 / 歌词」、高斯模糊侧边抽屉、全屏歌曲操作页、隐藏歌曲与睡眠定时。
- **Jellyfin 媒体服务器支持**：登录认证、曲库本地缓存、`/Audio/{id}/stream?static=true` 原文件直连播放、封面与歌词加载、融入歌单/搜索/上次播放恢复。
- **实用体验增强**：列表内实时搜索与高亮、记忆上次播放曲目/进度/队列、双端音量平衡、应用内版本检查与更新（Windows 静默覆盖安装，Android 跳转系统浏览器下载）。

---

## 音频引擎与独占输出

### Android：USB 独占输出（位完美）

在设置页进入「USB 独占输出（位完美）」或点击播放页独占按钮即可开启，状态自动保存并在下次启动时静默恢复。

**底层工作链路**：
1. **设备接管**：通过 Android `UsbManager` 申请权限后，以 `claimInterface(force = true)` 从内核 `snd-usb-audio` 解绑并接管音频控制/流接口。
2. **UAC 1.0 / 2.0 协商**：原生库 `libcoriander_usb.so` 动态读取配置描述符（支持多配置与最大 16 KB 描述符），按源曲目采样率、声道数、位深与端点带宽（含高速 `bInterval` 周期）协商最佳 alt setting。
3. **等时直通传输**：独立高优先级 I/O 线程与生产者线程通过环形缓冲解耦，队列维持 64 个等时 URB；对具备显式 Feedback 端点的异步 DAC 自动跟踪时钟反馈，对无 Feedback 端点的自适应/同步 DAC 自动跳过反馈 URB。
4. **防爆音与安全保护**：
   - 起播、暂停、恢复均使用 15 ms 线性淡入/淡出，暂停期间保持 DAC 时钟锁定并发送静音；
   - 切歌触发采样率/位深变更时保留当前 DAC 硬件音量并预先应用目标音量策略，避免切歌满音爆音或吞掉曲首缓冲；
   - 仅在真正退出独占交还系统时恢复硬件音量；拔出当前 DAC 时自动无缝切回共享输出续播，拔出其它无关 USB 外设不会误断当前 DAC。

**音量与音量平衡策略**：
- **数字音量（默认）**：原生侧 ppm 精度 10 ms 线性防爆音斜坡 + `-54 dB` 感知对数衰减曲线（100% 音量严格走 1.0 单位增益），通过 `ContentObserver` 与 `VOLUME_CHANGED_ACTION` 广播与手机音量键双向同步；支持同时叠加「音量平衡」。
- **DAC 硬件音量**：关闭「独占模式数字音量」后启用，自动探测 Master 或 L/R 分声道 Feature Unit，将有效调节范围夹紧在顶部 60 dB 感知窗口并在 0% 触发硬件静音；软件增益恒 1.0（自动旁路音量平衡以确保位完美）。若 DAC 不支持硬件音量，会在预填充前自动无损回退至数字音量。
- **音频焦点 Ducking**：导航播报或通知提示触发短暂可压低焦点时，独占输出自动临时衰减音量并在提示结束后恢复。

### Android：共享模式输出后端

关闭 USB 独占时，可在设置页随时切换以下四个共享输出后端（立即生效并保存）：

| 后端 | 实现 | 说明 |
| :--- | :--- | :--- |
| **AAudio** | AAudio | 默认选项，延迟低、功耗表现均衡 |
| **OpenSL ES** | OpenSL ES | 面向旧机型或特殊 ROM 的高兼容方案 |
| **Direct** | AAudio + `BASS_DEVICE_FREQ` | 实验性：按源采样率请求系统 direct 输出；受 ROM AudioPolicy 限制，不支持时回退系统混音 |
| **AudioTrack** | Java AudioTrack | 走系统标准音频轨道 |

### Windows：WASAPI 独占与桌面特性

- 在播放页底部通过 `Shrd / Excl` 按钮切换 WASAPI 独占输出，绕过系统混音器并支持 `BASS_WASAPI_AUTOFORMAT` 自动格式协商。
- 设备不支持源采样率时，通过 BASSMIX 重采样至设备支持的采样率（候选顺序：`48k / 44.1k / 96k / 88.2k / 192k / 176.4k / 32k`）；独占失败自动回退共享模式。
- 独立于系统音量的解码端音量（`BASS_ATTRIB_VOLDSP`），底栏与播放页滑块实时联动并持久化。
- 系统媒体控制（SMTC）兼容本地与远程曲目，未安装 Media Feature Pack 的精简系统可自动降级运行。
- 内置 [rsgain](https://github.com/complexlogic/rsgain)（仅 Windows），可后台自动为缺少 ReplayGain 标签的本地音频写入响度标签（可在设置中关闭）。
- 独立桌面歌词组件（[desktop_lyric](https://github.com/Ferry-200/desktop_lyric)）支持锁定、主题/深浅色联动与控制回调。

---

## 曲库、歌词与交互说明

### 音乐库与歌单
- 由 Rust 侧 [Lofty](https://crates.io/crates/lofty) 读取音频元数据与内嵌封面，支持多文件夹递归建索引；增量刷新按路径集合差集去重并自动发现新子目录，兼容 Android FUSE 存储与外部工具改写标签场景。
- 支持按歌曲、艺术家、专辑、文件夹、歌单及 Jellyfin 浏览，支持自定义艺术家分隔符、排序、列表/网格切换、多选批量操作、单曲「下一首播放」与隐藏/永久删除歌曲。
- 歌单增删改、自定义歌词来源与页面偏好变更均即时原子落盘，并在应用退入后台时兜底保存。

### 歌词系统
- 支持内嵌歌词、同目录 `.lrc` 外挂歌词（UTF-8 / UTF-16）、逐字增强 LRC、KRC、QRC 以及在线三源（QQ / 酷狗 / 网易云）并发独立容错匹配。
- 支持为单曲指定固定默认歌词源（同时兼容本地文件与 `jellyfin://` 远程曲目）。
- 自动识别 LRC 空行间隔 > 5 秒或逐字歌词行间 > 5 秒的间奏段落并展示间奏过渡动画。

### 支持格式

- **播放格式**：`mp3` `mp2` `mp1` `ogg` `wav` `wave` `aif` `aiff` `aifc` `asf` `wma` `aac` `adts` `m4a` `ac3` `amr` `3ga` `flac` `mpc` `mid` `wv` `wvc` `opus` `dsf` `dff` `ape`
- **内嵌歌词**：`aac` `aiff` `flac` `m4a` `mp3` `ogg` `opus` `wav`（WAV 标签需 UTF-8 编码）；其余格式支持外挂 `.lrc` 或在线歌词

### Windows 快捷键

输入框聚焦时自动暂停全局快捷键，失焦或关闭输入页后自动恢复：

| 按键 | 功能 |
| :--- | :--- |
| `Esc` | 返回上一级 |
| `空格` | 播放 / 暂停 |
| `Ctrl + ←` | 上一曲 |
| `Ctrl + →` | 下一曲 |

---

## 下载与安装

前往 [GitHub Releases](https://github.com/MangTianYa/coriander_player/releases/latest) 获取最新发行版：

| 平台 | 产物文件名 | 说明 |
| :--- | :--- | :--- |
| **Windows** | `coriander_player-<版本>-setup.exe` | Inno Setup 安装程序，支持静默覆盖升级 |
| **Windows** | `coriander_player-<版本>-portable.zip` | 便携压缩包，解压即用 |
| **Android** | `coriander_player-<版本>-android-release.apk` | 正式签名包，开启代码混淆与资源压缩（推荐） |
| **Android** | `coriander_player-<版本>-android-debug.apk` | 调试签名包，保留详细日志便于排查问题 |

- Android 的 `release` 与 `debug` 包签名不同，**无法直接互相覆盖安装**，切换前需先卸载旧包。
- Windows 用户也可通过社区 Scoop 仓库安装：
  ```sh
  scoop bucket add jin https://github.com/jinzhongjia/scoop-bucket
  scoop install jin/coriander_player
  ```
- 应用内「检查更新」会对比 Releases 最新版本号：Windows 自动下载并静默覆盖重启；Android 通过系统浏览器打开 APK 下载直链（不申请 `REQUEST_INSTALL_PACKAGES`）。

---

## 从源码构建与测试

<details>
<summary><strong>展开查看环境要求、双端构建命令与签名说明</strong></summary>

### 开发环境
- **Flutter**：`3.27.4`（Dart 3.6.x stable）
- **Rust**：稳定版工具链（通过 `cargokit` 在构建时自动编译）
- **Windows**：Visual Studio Build Tools（「使用 C++ 的桌面开发」）、Inno Setup 6（仅打安装包需要），并准备 64 位 [BASS](https://www.un4seen.com/bass.html) DLL（`bass.dll`、`bassape.dll`、`bassdsd.dll`、`bassflac.dll`、`bassmidi.dll`、`bassmix.dll`、`bassopus.dll`、`basswv.dll`、`basswasapi.dll`）
- **Android**：JDK 17、Android SDK（Platform 35）、NDK `26.1.10909125`、Rust target `aarch64-linux-android`
  - Android 版 `libbass*.so` 已内置于 `android/app/src/main/jniLibs/arm64-v8a/`
  - USB 独占原生 C 代码位于 `android/app/src/main/cpp/usb/`，Gradle `preBuild` 阶段会自动调用 NDK clang 编译为支持 16 KB 页对齐的 `libcoriander_usb.so`

### 首次构建准备
`lib/page/settings_page/cpfeedback_key.dart` 默认留空桩（不影响主功能，仅用于应用内 GitHub 反馈）：
```dart
// ignore_for_file: constant_identifier_names
const String CPFEEDBACK_KEY = "";
```

### 构建 Windows
```sh
flutter pub get
flutter build windows --release
# 将 64 位 BASS DLL 复制到 build\windows\x64\runner\Release\BASS\
# 如需桌面歌词，将 desktop_lyric.exe 放入同级 desktop_lyric\ 目录
ISCC.exe installer\coriander_player.iss
```

### 构建 Android
```sh
flutter pub get
flutter build apk --release   # build/app/outputs/flutter-apk/app-release.apk
flutter build apk --debug     # build/app/outputs/flutter-apk/app-debug.apk
```

如需正式签名，在本地创建 `android/key.properties`（已被 `.gitignore` 忽略）：
```properties
storeFile=coriander-release.jks
storePassword=<keystore 密码>
keyAlias=<密钥别名>
keyPassword=<密钥密码>
```

### 多用户 Android 设备安装
工作资料 / 隐私空间等多用户设备上，建议使用脚本仅安装到当前活动用户：
```powershell
scripts\install_android.ps1
scripts\install_android.ps1 -Apk <apk路径>
```
```sh
scripts/install_android.sh
scripts/install_android.sh <apk路径>
```

### CI / Release Secrets
`.github/workflows/release.yml` 在推送 `main` 后自动执行测试、递增 patch 版本号并发布 Windows + Android 双端产物。Android 正式签名需配置以下仓库 Secrets：`ANDROID_KEYSTORE_BASE64`、`ANDROID_KEYSTORE_PASSWORD`、`ANDROID_KEY_ALIAS`、`ANDROID_KEY_PASSWORD`。

</details>

### 运行单元测试

```sh
flutter test
```

当前共包含 **11 个测试文件、57 项用例**：

| 测试文件 | 用例数 | 覆盖范围 |
| :--- | :---: | :--- |
| `test/enhanced_lrc_test.dart` | 12 | 增强逐字 LRC（CRLF / BOM / offset / 译文）解析 |
| `test/usb_exclusive_format_test.dart` | 11 | USB 独占错误码、硬件音量 60 dB 窗口、数字音量对数曲线、状态模型 |
| `test/check_update_test.dart` | 6 | 版本号解析比较与安装包参数生成 |
| `test/playback_preference_test.dart` | 5 | 播放状态/队列持久化、旧版兼容、USB 独占与 Direct 偏好 |
| `test/uni_page_search_test.dart` | 5 | 列表搜索过滤、空状态、热键暂停/恢复、过滤态全选 |
| `test/exclusive_format_test.dart` | 4 | WASAPI 独占格式候选协商 |
| `test/volume_balance_test.dart` | 4 | ReplayGain / EBU R128 增益与限幅计算 |
| `test/auto_tag_test.dart` | 3 | `rsgain` 候选文件筛选与分批规划 |
| `test/lyric_parser_test.dart` | 3 | KRC / QRC 畸形译文与括号容错、双语分块 LRC 排序时长 |
| `test/predictive_back_test.dart` | 3 | Android 预测性返回转场组件 |
| `test/replaygain_display_test.dart` | 1 | 响度标签展示格式 |

---

## 项目结构

```text
lib/
  main.dart / entry.dart            启动初始化、路由表、主题配置
  salt_ui.dart                      SaltUI 设计令牌与通用样式
  app_preference.dart               用户偏好模型与序列化
  app_lifecycle.dart / app_exit.dart 后台/退出状态与数据落盘
  page/                             音乐、艺术家、专辑、文件夹、歌单、Jellyfin、搜索、设置页
  page/now_playing_page/            正在播放页（桌面 / Android 双布局及歌词/队列组件）
  component/                        列表项、迷你播放条、播放页 Sheet 路由、抽屉、预测性返回等
  library/                          本地曲库、歌单、Jellyfin 数据层与凭据存储
  lyric/                            LRC / 增强 LRC / KRC / QRC 解析与歌词源持久化
  play_service/                     播放、歌词、桌面歌词、响度、睡眠定时、USB 独占与音量桥接
  src/bass/                         BASS / BASSWASAPI / libcoriander_usb FFI 绑定与 BassPlayer
  src/rust/                         flutter_rust_bridge 生成胶水代码
rust/src/api/                       Rust 侧：音频标签与增量索引、SMTC、系统主题、字体、日志
android/
  app/src/main/kotlin/...           MainActivity 平台桥、UsbExclusiveBridge、MediaPlaybackService
  app/src/main/cpp/usb/             USB 独占 C 引擎（UAC 解析、等时 URB、环形缓冲、生产者线程）
  app/src/main/jniLibs/arm64-v8a/   Android 版 BASS 与解码插件
windows/runner/                     Win32 窗口宿主页、单实例唤醒与编码工具
installer/                          Windows Inno Setup 打包脚本
scripts/                            Android 当前用户安装脚本
test/                               57 项单元与组件测试
.github/workflows/                  自动测试与双端 Release 工作流
```

**用户数据存储位置**：Windows 位于 `文档\coriander_player\`，Android 位于应用私有目录，包含 `index.json`、`playlists.json`、`lyric_source.json`、`settings.json`、`app_preference.json`、`jellyfin.json`、`jellyfin_songs.json`、`hidden_audios.json` 等文件。

---

## 致谢与许可证

感谢以下开源项目与贡献者：
[Ferry-200/coriander_player](https://github.com/Ferry-200/coriander_player)（原项目） · [SaltUI](https://github.com/Moriafly/SaltUI) · [BASS](https://www.un4seen.com/bass.html) · [Lofty](https://crates.io/crates/lofty) · [flutter_rust_bridge](https://pub.dev/packages/flutter_rust_bridge) · [music_api](https://github.com/yhsj0919/music_api.git) · [desktop_lyric](https://github.com/Ferry-200/desktop_lyric) · [rsgain](https://github.com/complexlogic/rsgain) · [Silicon7921](https://github.com/Silicon7921)

本项目基于 [GPL-3.0](LICENSE) 开源协议发布。
