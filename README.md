# Coriander Player

**平台**：Windows 10/11（`x64`） · Linux（`x86_64`） · Android 5.0+（`arm64-v8a`） ｜ **框架**：Flutter 3.27.4 + Rust + BASS ｜ **设计语言**：Mochi Material 3 Expressive ｜ **许可证**：[GPL-3.0](LICENSE)

一套代码同时运行在 Windows 与 Android 上的跨平台本地 / Jellyfin 高解析度音乐播放器：Flutter 负责双端统一的 **Mochi Material 3 Expressive** 界面与 120Hz 交互，Rust 负责音频标签读取与系统集成，Un4seen BASS 负责全格式解码，并为双端提供完整的**实时信号路径可视化**与**位完美独占输出**——Windows 走 **WASAPI 独占**，Android 走 **Direct PCM（含 32-bit 浮点）** 与自研 **USB Audio Host（usbfs 等时 URB，支持 PCM 与 Native DSD / DoP / dCS）直通 USB DAC**。

> [!NOTE]
> 本项目是 [Ferry-200/coriander_player](https://github.com/Ferry-200/coriander_player) 的 Fork，在原版桌面播放器的基础上全面重构了双端 Mochi Material 3 Expressive 界面，并持续扩展了完整 Android 端适配、USB 独占（PCM / DSD）驱动、Direct 32-bit 浮点输出、实时信号路径、APP 数字 / DAC 硬件双音量管线、Jellyfin 串流与响度平衡等能力。

> [!IMPORTANT]
> 本 Fork 的改动主要由 AI 完成。仓库维护者负责提出需求、测试反馈与方向把控；设计取舍与潜在缺陷由 AI 承担，与原项目作者无关。

---

## 核心特性一览

| 维度 | 说明 |
| :--- | :--- |
| **运行平台** | Windows 10/11（`x64`）、Android 5.0+（`arm64-v8a`，适配 Android 15+ 16 KB 页对齐） |
| **设计语言** | Mochi Material 3 Expressive（参考 `feice11/mochi-compose`）：G2 连续曲率圆角、莫奈动态取色、OLED 纯黑画布、内置 Google Sans 粗体 |
| **音频解码** | Un4seen BASS + 全套插件（FLAC / APE / DSD / WavPack / Opus / AAC / MP3 / MIDI 等） |
| **位完美独占** | Windows：WASAPI 独占；Android：自研 C 驱动 `libcoriander_usb.so`（UAC 1.0/2.0，usbfs 等时直通，支持 PCM / Native DSD / DoP / dCS） |
| **直出与共享** | Windows：WASAPI 共享；Android：AAudio / OpenSL ES / Direct（原生采样率与 32-bit Float 直出）/ AudioTrack 即时切换 |
| **实时信号路径** | 6 级音频信号链路可视化（音源 → 解码 → 响度/DSP → 重采样/混音 → 音频后端 → 输出设备），实时标注位完美与实际输出参数 |
| **音量管线** | 独占模式支持高精度 APP 数字音量（`-54 dB` 对数曲线）与 DAC 硬件音量（Feature Unit）自由切换 |
| **响度平衡** | 优先读取 ReplayGain / EBU R128 标签；Windows 支持后台响度分析与内置 `rsgain` 自动写入标签 |
| **曲库与流媒体** | 多文件夹递归扫描与增量去重索引、按文件大小等多维度排序、歌单管理、Jellyfin 原文件直连串流、本地/在线歌词匹配 |
| **性能与流畅度** | Android 端 `StatefulShellRoute` 懒加载图层缓存 + 硬件裁剪 + 固定高度列表，切页稳定 120Hz 高刷表现 |
| **自动发布** | 推送 `main` 后经 GitHub Actions 自动运行全部单元测试、递增版本、构建双端产物并发布 Release |

---

## 界面设计与交互体验

### Mochi Material 3 Expressive 双端统一设计
- **形态与层次**：采用 G2 连续曲率圆角（分组卡片 `26dp`、Hero 卡片 `28dp`、底部面板 `32dp`）、零装饰描边、Material 2025 Tonal 色阶与柔和浮层阴影；开启「深色纯黑画布（OLED）」后暗色底布切换为 `#000000`。
- **莫奈动态取色**：支持 Android 12+ 系统壁纸 Monet 调色板、Windows 系统强调色、专辑封面动态取色以及自定义种子色，色板切换平滑过渡（420 ms）。
- **内置 Google Sans 粗体**：双端默认统一使用内置 `GoogleSans-Bold.ttf`，英文与数字呈现原生 Google Sans 粗体字形，中/日文自动按平台回退至对应系统粗体（Windows `Microsoft YaHei UI` / Android `Noto Sans CJK SC`）。
- **自定义壁纸与通透度联动**：支持双端自定义背景图片（Windows 端使用原生 Win32 STA 文件选择器）、背景不透明度、界面不透明度与全局高斯模糊强度；卡片、浮动播放条与底栏同步跟随「界面不透明度」变化。
- **统一的详情页体系**：歌曲「详细信息」页、艺术家详情页与专辑详情页统一采用 Mochi Hero 卡片 + 规格胶囊（格式 / 采样率 / 码率 / 时长 / 文件大小）+ 分组信息卡片，从列表或播放页进入均保持视觉与背景衔接一致。

### Windows 桌面端体验
- **极简一体顶栏**：保留品牌面包屑、快捷搜索胶囊（`搜索曲库…`）、实时音质/信号路径状态胶囊与窗口控制按钮，顶栏支持原生拖动。
- **页内无缝搜索**：点击顶栏搜索胶囊直接在「歌曲」页展开内联搜索并实时过滤，无需跳转独立搜索页。
- **高效操作栏与侧栏**：歌曲页操作栏按「随机播放 → 排序方式 → 刷新 → 升序/降序 → 视图切换」排布，支持列表/网格切换、多选批量加入歌单与右键快捷菜单。

### Android 移动端体验
- **120Hz 满帧架构**：四大主标签通过 `StatefulShellRoute` 懒加载并由 `RepaintBoundary` 缓存 GPU 图层，切换底栏时执行 210 ms 同向轻滑淡切；歌曲列表采用 `SliverFixedExtentList` 与硬件 `ClipRRect`，真机 120Hz 切页 P50/P90/P95 稳定 8.33 ms。
- **圆角矩形浮栏**：底部悬浮迷你播放条与四槽位导航栏采用统一 `20dp` G2 圆角矩形与同心 `15dp` GPU 位移指示器，无多余模糊开销。
- **沉浸式播放页**：支持迷你播放条上滑跟手展开、播放页下拉跟手关闭、预测性返回手势、顶部「队列 / 封面 / 歌词」分段切换、M3 Expressive 几何变形播放按钮、波浪进度条、横屏居中控制布局与睡眠定时。

---

## 音频引擎、信号路径与独占输出

### 实时信号路径（Signal Path）

点击设置页顶部卡片、桌面顶栏音质胶囊或播放页格式徽章即可查看当前播放曲目的完整 6 级信号链路：

```text
音频源（格式 / 位深 / 采样率 / 声道）
  → 解码器（BASS / 插件解码位深与采样率）
  → 响度与 DSP（ReplayGain 音量平衡 / 数字音量增益状态）
  → 混音与重采样（原生直通或目标重采样频率）
  → 音频后端（WASAPI 独占/共享 · AAudio · Direct PCM · USB 独占 PCM/DSD）
  → 输出设备（DAC / 扬声器 / 耳机实际格式）
```

自动区分 **位完美直通**、**无损增强（启用 DSP）** 与 **系统混音/重采样** 状态，真实反映当前播放引擎与原生驱动的协商结果。

### Android：USB 独占输出（位完美 PCM & DSD）

在设置页进入「USB 独占输出（位完美）」即可开启，状态自动保存并在下次启动时静默恢复。

**底层工作链路**：
1. **设备接管**：通过 Android `UsbManager` 申请权限后，以 `claimInterface(force = true)` 从内核 `snd-usb-audio` 解绑并接管音频控制/流接口。
2. **UAC 1.0 / 2.0 协商**：原生库 `libcoriander_usb.so` 动态解析配置描述符（支持多配置与最大 16 KB 描述符），按源曲目采样率、声道数、位深与端点带宽（含高速 `bInterval` 周期）协商最佳 alt setting。
3. **DSD 独占输出**：支持 `Native DSD`、`DoP（DSD over PCM）`、`dCS` 与 `DSD → PCM` 四种输出策略，结合 DAC 能力与采样率上限自动协商（例如 Native DSD 超出上限时优先降级 DoP，再回退高质量 PCM）。
4. **等时直通传输**：独立高优先级 I/O 线程与生产者线程经环形缓冲解耦，队列维持 64 个等时 URB；对具备显式 Feedback 端点的异步 DAC 自动跟踪时钟反馈。
5. **防爆音与热插拔保护**：
   - 起播、暂停、恢复均执行 15 ms 线性淡入/淡出，暂停期间保持 DAC 时钟锁定并输出静音；
   - 切歌触发采样率/格式变更时保留当前 DAC 硬件音量并预应用目标策略，避免爆音或吞头；
   - 拔出当前 DAC 自动无缝切回共享输出续播，拔出其它无关 USB 外设不会中断播放。

**音量与音量平衡策略**：
- **APP 数字音量（默认）**：原生侧 ppm 精度 10 ms 线性防爆音斜坡 + `-54 dB` 感知对数曲线（100% 严格走 1.0 单位增益），与手机物理音量键双向同步，支持叠加「音量平衡」。
- **DAC 硬件音量**：关闭「独占模式数字音量」后启用，自动探测 Master 或 L/R 分声道 Feature Unit，将有效调节夹紧在顶部 60 dB 感知窗口并在 0% 触发硬件静音；软件增益恒 1.0（自动旁路音量平衡保持位完美），锁屏通过远程 `VolumeProvider` 响应音量键。
- **音频焦点 Ducking**：导航播报或通知触发短暂可压低焦点时自动衰减音量并在结束后恢复。

### Android：共享与 Direct 输出后端

关闭 USB 独占时，可在设置页即时切换以下四个系统输出后端：

| 后端 | 实现 | 说明 |
| :--- | :--- | :--- |
| **AAudio** | AAudio | 默认选项，低延迟且功耗均衡 |
| **OpenSL ES** | OpenSL ES | 面向旧机型或特殊 ROM 的高兼容方案 |
| **Direct** | Android Direct PCM（支持 32-bit Float / 24-bit / 16-bit） | 按源曲目采样率与高解析度格式直连系统 Direct 输出（支持外接 USB DAC 原生采样率直出），设备不支持时自动回退系统混音 |
| **AudioTrack** | Java AudioTrack | 走系统标准音频轨道 |

### Windows：WASAPI 独占与桌面特性

- 播放页底部支持一键切换 **WASAPI 共享 / 独占**，绕过系统混音器并支持 `BASS_WASAPI_AUTOFORMAT` 自动格式协商。
- 设备不支持源采样率时通过 BASSMIX 重采样至设备支持的采样率（候选顺序：`48k / 44.1k / 96k / 88.2k / 192k / 176.4k / 32k`），独占失败自动回退共享模式。
- 解码端独立音量控制（`BASS_ATTRIB_VOLDSP`），底栏与播放页滑块实时同步并持久化。
- 系统媒体控制（SMTC）兼容本地与远程曲目，精简系统无 Media Feature Pack 时可自动降级运行。
- 内置 [rsgain](https://github.com/complexlogic/rsgain)（仅 Windows），后台自动为缺少 ReplayGain 标签的本地音频写入响度标签（可在设置中关闭）。
- 独立桌面歌词组件（[desktop_lyric](https://github.com/Ferry-200/desktop_lyric)）支持锁定、深浅色与莫奈主题色联动。

---

## 曲库、歌词与播放功能

### 音乐库、排序与队列
- 由 Rust 侧 [Lofty](https://crates.io/crates/lofty) 读取音频元数据、文件大小与内嵌封面，支持多文件夹递归扫描与增量去重索引，内置媒体扫描过滤，兼容 Android FUSE 存储与外部标签编辑。
- 支持按 **标题、艺术家、专辑、创建时间、修改时间、文件大小** 排序与升降序切换；歌曲列表直观展示音频格式与文件体积。
- 完整的播放队列与循环模式（顺序播放 / 列表循环 / 单曲循环 / 随机播放），支持「下一首播放」、多选加入歌单、隐藏歌曲、永久删除与记忆上次播放曲目/进度/队列。
- 支持 **Jellyfin** 媒体服务器：登录认证、曲库本地缓存、`/Audio/{id}/stream?static=true` 原文件直连串流、封面与歌词加载，并融入歌单与播放恢复。

### 歌词系统
- 支持内嵌歌词、同目录 `.lrc` 外挂歌词（UTF-8 / UTF-16）、逐字增强 LRC、KRC、QRC 以及在线三源（QQ / 酷狗 / 网易云）并发独立容错匹配。
- 支持为单曲指定默认歌词源（兼容本地文件与 `jellyfin://` 远程曲目）。
- 自动识别 > 5 秒的空行/词间间奏段落并展示间奏过渡动画。

### 支持格式

- **播放格式**：`mp3` `mp2` `mp1` `ogg` `wav` `wave` `aif` `aiff` `aifc` `asf` `wma` `aac` `adts` `m4a` `ac3` `amr` `3ga` `flac` `mpc` `mid` `wv` `wvc` `opus` `dsf` `dff` `ape`
- **内嵌歌词**：`aac` `aiff` `flac` `m4a` `mp3` `ogg` `opus` `wav`（WAV 标签需 UTF-8 编码）；其余格式支持外挂 `.lrc` 或在线歌词

### Windows 快捷键

输入框聚焦时自动暂停全局快捷键，失焦或退出搜索后自动恢复：

| 按键 | 功能 |
| :--- | :--- |
| `Esc` | 退出内联搜索 / 返回上一级 |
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
- 应用内「检查更新」会对比 Releases 最新版本：Windows 自动下载并静默覆盖重启；Android 通过系统浏览器打开 APK 下载直链（不申请 `REQUEST_INSTALL_PACKAGES`）。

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
  - USB 独占原生 C 引擎位于 `android/app/src/main/cpp/usb/`，Gradle `preBuild` 阶段自动调用 NDK clang 编译为支持 16 KB 页对齐的 `libcoriander_usb.so`

### 构建 Windows
```sh
flutter pub get
flutter build windows --release
# 将 64 位 BASS DLL 复制到 build\windows\x64\runner\Release\BASS\
# 如需桌面歌词，将 desktop_lyric.exe 放入同级 desktop_lyric\ 目录
ISCC.exe installer\coriander_player.iss
```

### 构建 Linux
```sh
# Debian / Ubuntu 安装构建依赖
sudo apt-get install -y clang cmake ninja-build pkg-config \
  libgtk-3-dev liblzma-dev libasound2-dev

# 将 64 位 Linux BASS .so（libbass.so、libbassflac.so、libbassape.so、
# libbassdsd.so、libbassmidi.so、libbassmix.so、libbassopus.so、libbasswv.so）
# 放入 linux/libs/x64/ 目录，随后编译打包：
flutter pub get
flutter build linux --release
./scripts/package_linux.sh
./scripts/package_linux_deb.sh
# Wayland 环境下如需回退系统原生标题栏，可设置 CORIANDER_NATIVE_TITLEBAR=1 启动
```

### 构建 Android
```sh
flutter pub get
flutter build apk --release --target-platform android-arm64
flutter build apk --debug --target-platform android-arm64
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
`.github/workflows/release.yml` 在推送 `main` 后自动执行全部测试、递增 patch 版本号并发布 Windows + Android 双端产物。Android 正式签名需配置以下仓库 Secrets：`ANDROID_KEYSTORE_BASE64`、`ANDROID_KEYSTORE_PASSWORD`、`ANDROID_KEY_ALIAS`、`ANDROID_KEY_PASSWORD`。

</details>

### 运行单元测试

```sh
flutter test --concurrency=1
```

当前共包含 **15 个测试文件、88 项用例**：

| 测试文件 | 用例数 | 覆盖范围 |
| :--- | :---: | :--- |
| `test/usb_exclusive_format_test.dart` | 16 | USB 独占错误码、硬件音量 60 dB 窗口、数字音量对数曲线、DSD（Native / DoP / dCS / PCM）协商与状态模型 |
| `test/enhanced_lrc_test.dart` | 12 | 增强逐字 LRC（CRLF / BOM / offset / 译文 / 间奏）解析 |
| `test/signal_path_test.dart` | 9 | 双端 6 级信号路径快照（Direct 32-bit Float / USB Native DSD / WASAPI 独占与共享 / DSP 标记） |
| `test/check_update_test.dart` | 6 | 版本号解析比较、双端产物筛选与静默安装参数 |
| `test/direct_output_test.dart` | 6 | Android Direct PCM 采样率协商与状态文案 |
| `test/media_scan_filter_test.dart` | 6 | 音频目录与媒体扫描过滤规则 |
| `test/play_queue_logic_test.dart` | 6 | 顺序 / 列表循环 / 单曲循环 / 随机播放队列切换逻辑 |
| `test/playback_preference_test.dart` | 5 | 播放状态与队列持久化、旧版兼容、USB 独占与 Direct 偏好 |
| `test/exclusive_format_test.dart` | 4 | WASAPI 独占格式候选协商 |
| `test/uni_page_search_test.dart` | 4 | 内联搜索过滤、空状态、热键暂停/恢复与过滤态全选 |
| `test/volume_balance_test.dart` | 4 | ReplayGain / EBU R128 响度增益与 `-1 dBFS` 峰值限幅 |
| `test/auto_tag_test.dart` | 3 | `rsgain` 候选文件筛选与分批规划 |
| `test/lyric_parser_test.dart` | 3 | KRC / QRC 畸形译文与括号容错、双语分块 LRC 排序 |
| `test/predictive_back_test.dart` | 3 | Android 预测性返回转场组件 |
| `test/replaygain_display_test.dart` | 1 | 响度标签展示格式 |

---

## 项目结构

```text
assets/
  fonts/GoogleSans-Bold.ttf         双端内置 Google Sans 粗体字库
lib/
  main.dart / entry.dart            启动初始化、StatefulShellRoute 120Hz 路由栈与主题配置
  mochi_ui.dart                     Mochi Material 3 Expressive 设计令牌、主题与通用组件
  theme_provider.dart               双端莫奈取色、深浅色、OLED 纯黑画布状态管理
  background_provider.dart          自定义壁纸、表面不透明度与全局高斯模糊状态管理
  app_settings.dart / app_preference.dart  应用配置与偏好持久化
  app_lifecycle.dart / app_exit.dart 后台/退出状态与数据落盘
  page/                             歌曲、艺术家、专辑、文件夹、歌单、Jellyfin、详情页、设置页
  page/now_playing_page/            正在播放页（桌面 / Android 双布局及队列/歌词组件）
  component/                        列表项、迷你播放条、信号路径面板、顶栏/侧栏/底栏、手势转场
  library/                          本地曲库、媒体过滤、歌单、Jellyfin 数据层与凭据存储
  lyric/                            LRC / 增强 LRC / KRC / QRC 解析与歌词源持久化
  play_service/                     播放队列、信号路径、歌词、桌面歌词、响度、睡眠定时、USB 独占桥接
  src/bass/                         BASS / BASSWASAPI / libcoriander_usb FFI 绑定与 BassPlayer
  src/rust/                         flutter_rust_bridge 生成胶水代码
rust/src/api/                       Rust 侧：音频标签与增量索引、SMTC、系统主题、日志
android/
  app/src/main/kotlin/...           MainActivity 平台桥、Direct PCM、UsbExclusiveBridge、MediaPlaybackService
  app/src/main/cpp/usb/             USB 独占 C 引擎（UAC 解析、PCM / DSD 等时 URB、环形缓冲、生产者线程）
  app/src/main/jniLibs/arm64-v8a/   Android 版 BASS 与解码插件
windows/runner/                     Win32 窗口宿主、原生 STA 文件对话框、单实例唤醒
installer/                          Windows Inno Setup 打包脚本
scripts/                            Android 当前用户安装脚本
test/                               15 个测试文件、88 项单元与组件测试
.github/workflows/                  自动测试与双端 Release 工作流
```

**用户数据存储位置**：Windows 位于 `文档\coriander_player\`，Android 位于应用私有目录，包含 `index.json`、`playlists.json`、`lyric_source.json`、`settings.json`、`app_preference.json`、`jellyfin.json`、`jellyfin_songs.json`、`hidden_audios.json` 等文件。

---

## 致谢与许可证

感谢以下开源项目与贡献者：
[Ferry-200/coriander_player](https://github.com/Ferry-200/coriander_player)（原项目） · [feice11/mochi-compose](https://github.com/feice11/mochi-compose)（Mochi Material 3 Expressive 设计参考，Apache-2.0） · [BASS](https://www.un4seen.com/bass.html) · [Lofty](https://crates.io/crates/lofty) · [flutter_rust_bridge](https://pub.dev/packages/flutter_rust_bridge) · [music_api](https://github.com/yhsj0919/music_api.git) · [desktop_lyric](https://github.com/Ferry-200/desktop_lyric) · [rsgain](https://github.com/complexlogic/rsgain) · [Silicon7921](https://github.com/Silicon7921)

本项目基于 [GPL-3.0](LICENSE) 开源协议发布。
