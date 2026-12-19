# Coriander Player

一款采用 **SaltUI / Material You** 设计风格的本地音乐播放器，使用 **Flutter (Dart) + Rust + BASS** 构建，同时支持 **Windows** 与 **Android**。

![音乐页](软件截图/音乐页.png)

> 本仓库是 [Ferry-200/coriander_player](https://github.com/Ferry-200/coriander_player) 的 Fork。在原版基础上加入了 Jellyfin 媒体服务器、歌曲搜索、记忆上次播放、正在播放高亮、**Android 完整适配**、**Android USB 独占输出（位完美）**、安卓共享输出后端切换（AAudio / OpenSL ES / Direct / AudioTrack）、SaltUI 界面改版，以及安装包打包与 GitHub Actions 自动发布等改进。

> [!IMPORTANT]
> **声明**：本 Fork 之后的所有修改**完全由 AI 开发完成**；作者本人不懂代码，只负责提需求、点按钮和反馈问题。代码质量、设计取舍与任何 Bug 均由 AI 背锅，与原项目作者无关。

## 目录

- [功能特性](#功能特性)
- [独占模式与输出后端](#独占模式与输出后端)
- [安装](#安装)
- [软件内快捷键（Windows）](#软件内快捷键windows)
- [支持的音乐格式](#支持播放的音乐格式)
- [歌词](#歌词)
- [从源码构建](#从源码构建)
- [运行测试](#运行测试)
- [项目结构](#项目结构)
- [技术栈](#技术栈)
- [致谢](#致谢)
- [许可证](#许可证)
- [软件截图](#软件截图)

## 功能特性

### 音乐库与播放

- 扫描本地文件夹构建音乐库，使用 [Lofty](https://crates.io/crates/lofty) 读取标签与内嵌封面
- 按艺术家、专辑、文件夹、歌单等维度浏览；支持排序、列表 / 网格视图切换、多选批量操作
- 基于 **BASS** 的音频引擎（通过 `dart:ffi` 直接调用 `bass.dll` / `libbass.so`），支持常见有损与无损格式（FLAC、APE、WAV、AIFF、WavPack、DSD 等）
- 播放模式：顺序播放 / 列表循环 / 单曲循环 / 随机播放；支持「下一首播放」
- 解码音量（`BASS_ATTRIB_VOLDSP`）独立调节，不影响系统音量；Android USB 独占的数字音量模式下与系统媒体音量双向同步
- 跟随系统主题色 / 亮暗模式，或根据专辑封面提取主题色；Android 端支持系统动态取色（Monet），未使用自定义背景时背景 / 卡片 / 弹窗完整跟随系统壁纸配色

### 独占模式与输出后端

#### Windows：WASAPI 独占（BASSWASAPI + BASSMIX）

- 正在播放页底部的 `Shrd / Excl` 按钮切换
- 通过独占输出绕过系统混音器，支持 `BASS_WASAPI_AUTOFORMAT` 自动格式协商
- 设备不支持歌曲原始采样率时，通过 BASSMIX 重采样到设备支持的采样率（如 44.1kHz → 48kHz，候选 48k / 44.1k / 96k / 88.2k / 192k / 176.4k / 32k）
- 无法独占时自动回退共享模式并提示

#### Android：USB 独占 · 位完美（自研 UAC Host，经 usbfs 等时 URB 直发）

- 设置页「USB 独占输出（位完美）」或正在播放页独占按钮开启；首次开启有确认提示，偏好自动记忆并在启动时静默恢复
- 接管 USB DAC 音频接口（`claimInterface(force = true)` 解绑内核 `snd-usb-audio`），绕过 AudioFlinger / USB Audio HAL，按源采样率 / 声道 / 位深直通（UAC 1.0 / 2.0，异步反馈端点同步，64 个等时 URB 抗后台抢占）
- 音量方式可切换（设置页「独占模式数字音量」）：
  - **数字音量（默认）**：解码端 10 ms 线性增益平滑，兼容所有 DAC；手机音量键 / 系统媒体音量与应用音量双向同步
  - **DAC 硬件音量**：映射到 Feature Unit，软件增益恒 1.0 保持位完美；DAC 无硬件音量时自动回退数字音量
- 暂停 / 恢复 / 开播采用 15 ms 线性淡出淡入消除爆音；暂停期间保持 DAC 占用并输出静音
- 单曲循环使用 BASS 原生 `BASS_SAMPLE_LOOP`，曲末无缝回绕不断流；切歌按新格式自动重新协商采样率 / alt setting
- 拔出 DAC 自动切回共享输出续播并提示；开启失败 / 格式不支持时自动回退共享输出

#### Android：共享模式输出后端切换

独占模式关闭时，可在设置页「安卓音频输出后端」选择 BASS 的输出方式，切换立即生效并自动保存；独占期间该选项置灰。

| 后端 | 说明 |
| --- | --- |
| **AAudio**（默认） | 使用 Android AAudio 后端，延迟较低 |
| **OpenSL ES** | 使用 OpenSL ES 后端，兼容性更好 |
| **Direct**（实验性） | 按源采样率通过 `BASS_DEVICE_FREQ` 重新初始化输出（底层仍为 AAudio），向系统请求与歌曲一致的采样率（44.1 / 96 / 192 kHz 等），设置页实时显示当前请求采样率；源采样率与系统混音率相同、未连接 USB DAC 或设备不支持时自动回退系统混音 |
| **AudioTrack** | 使用 Java AudioTrack 后端 |

> **Direct 模式的实际效果**：是否进入系统 `direct_pcm` 输出取决于 ROM 的 AudioPolicy。实测部分机型（如 Nothing OS / Android 17 + 原道 Octave）的 USB 输出存在优先级更高的 `hifi_playback` 混音输出，共享模式下仍会被系统重采样。**需要真正的位完美输出请使用 Android USB 独占。**

### 歌词与桌面歌词

- 支持 LRC 歌词（含间奏识别）、逐字歌词、内嵌歌词与在线歌词匹配
- 可为单曲指定歌词来源（本地歌词或在线匹配结果）；安卓歌词页左下角显示歌词来源徽标（`词 EMBEDDED` / `ONLINE`）
- 独立桌面歌词组件（[desktop_lyric](https://github.com/Ferry-200/desktop_lyric)，Windows），支持锁定、个性化设置、主题跟随与夜间模式

### Jellyfin 媒体服务器

- 登录 Jellyfin 服务器，同步并缓存歌曲列表，无需每次启动都联网同步
- 通过 `/Audio/{id}/stream?static=true` 直接串流原始文件（不经过服务器转码）
- 支持远程歌曲的封面、歌词获取与缓存
- 远程歌曲同样支持播放列表、搜索与上次播放恢复

### 界面与交互

- **SaltUI 设计系统**（`lib/salt_ui.dart`）：参考 Moriafly/SaltUI 提取颜色、圆角、排版、开关与滑块令牌，并按平台区分（安卓 8 / 16 / 24，桌面 4 / 6 / 10）
- **Android**：按 Salt Player 风格重绘播放页（大圆角封面、两行歌词预览、细进度条、实心大号上一曲 / 播放 / 下一曲、底部功能行）、独立高斯模糊侧边抽屉、莫奈强调色、睡眠定时、悬浮底栏迷你播放条、歌曲操作菜单改为全屏二级页面、Android 14+ 预测式返回动画（`lib/component/predictive_back_transition.dart`）
- **Windows**：保持桌面端布局，迷你播放栏播放 / 暂停按钮为圆形，播放页主控制圆形按钮紧凑尺寸
- 全局快捷键（Windows）与窗口尺寸响应式布局
- 浅色 / 深色模式下自定义背景均做了可读性处理（背景柔光面纱，不压字）

### 本 Fork 的改进

- **「音乐」页搜索歌曲**：按标题、艺术家、专辑实时过滤；搜索状态下多选「全选」只作用于过滤结果；支持 Esc 退出与清除按钮；搜索框聚焦时自动暂停全局快捷键，退出后恢复
- **记忆上次播放**：关闭应用或退到后台时保存当前播放的歌曲、进度、播放列表（顺序与随机状态）；重启后恢复为暂停状态，可继续播放；兼容旧版偏好，曲目缺失时回退完整曲库
- **正在播放高亮**：在音乐、专辑、艺术家、文件夹、歌单、Jellyfin、搜索结果等列表中，当前播放（含暂停）的歌曲整行高亮
- **退出流程优化**：退出时先隐藏窗口并并行保存数据，再释放音频资源，最后走系统正常关闭流程
- **音量平衡（响度归一化）**：优先读取 ReplayGain / R128 标签；无标签的本地曲目用 BASS 解码 + EBU R128 在后台分析并缓存（目标 -14 LUFS、峰值上限 -1 dBFS）；正在播放页与详细信息页展示增益与峰值，并提供快捷开关
- **自动写入响度标签**：Windows 端内置 [rsgain](https://github.com/complexlogic/rsgain)，检测到本地音乐缺少 ReplayGain 标签时自动写入（可在设置页关闭）
- **检查更新与一键覆盖安装**：指向本仓库 Releases，按版本号逐段比较并展示更新说明；Windows 下载安装包静默覆盖升级并自动重启，Android 下载 APK 后通过 `PackageInstaller` 调起系统安装，失败回退 FileProvider 方式
- **Android 完整适配**：
  - 原生 `MainActivity` 平台桥：权限（`READ_MEDIA_AUDIO` / `POST_NOTIFICATIONS`）、SAF 文件夹与图片选择、应用内 APK 安装、系统动态取色、高刷新率适配（Android 15+ 120Hz）、系统媒体音量通道（`coriander_player/volume`）、音频输出信息通道（`coriander_player/audio_output`，读取系统输出采样率与 USB DAC 支持的采样率）
  - 前台播放服务与 `MediaSession`：通知栏 / 锁屏 / 蓝牙耳机控制、音频焦点状态机、唤醒锁、电池优化引导、后台播放保活
  - 返回键切后台保持播放；划掉任务保持后台播放；Activity 销毁时释放 BASS 资源
  - 移除桌面端专属功能入口（自动响度标签、动态主题、自定义字体、桌面歌词、全局快捷键）
- **Android USB 独占输出（位完美）**：
  - 新增原生库 `libcoriander_usb.so`（`android/app/src/main/cpp/usb/`，构建时由 NDK clang 编译）：UAC 1.0 / 2.0 描述符解析、采样率 / alt setting 协商、usbfs 等时 URB 引擎（64 URB + 反馈端点）、环形缓冲、生产者线程命令队列
  - 新增 Kotlin `UsbExclusiveBridge`（设备枚举、权限申请、强制 claim 接口、fd 交给 Dart/FFI、插拔事件）
  - 新增 Dart `AndroidUsbExclusiveOutput` FFI 封装、`UsbExclusiveBridge` / `SystemVolumeBridge` / `AudioOutputBridge`、设置页 USB 独占与数字音量开关、播放页独占按钮与「USB 独占 · 采样率 · 位深」信息行
- **Android 共享输出后端**：新增 AAudio / OpenSL ES / Direct / AudioTrack 四种后端切换，偏好持久化；Direct 模式按源采样率重建输出并实时显示请求采样率
- **安装包与自动发布**：提供 Windows Inno Setup 安装程序与便携版 zip；推送到 `main` 后 GitHub Actions 自动运行测试、递增版本号、构建并发布到 Releases（含详细更新日志与 SHA-256 校验值）；Android 任务同时构建 **release** 与 **debug** 两个 APK（分别使用正式签名与调试签名并校验），附加到同一个 Release
- **测试**：`test/` 下 48 项单元 / 组件测试，覆盖偏好序列化、搜索交互、独占格式候选与错误文案、USB 独占错误码 / 音量映射 / 格式标签、音量平衡、响度标签显示、歌词解析、自动打标签筛选、更新检查、版本号参数与预测式返回等

## 安装

1. 在 [Releases](https://github.com/MangTianYa/coriander_player/releases/latest) 下载安装包：
   - **Windows**：
     - `coriander_player-<版本号>-setup.exe`：安装程序，按向导安装（支持覆盖升级）
     - `coriander_player-<版本号>-portable.zip`：便携版，解压后运行 `coriander_player.exe`
   - **Android**（仅 `arm64-v8a`，最低 Android 5.0）：
     - `coriander_player-<版本号>-android-release.apk`：正式版，使用 **release 签名**，开启混淆与资源压缩，体积小、性能更好，推荐日常使用
     - `coriander_player-<版本号>-android-debug.apk`：调试版，使用 **debug 签名**，包含调试信息与日志，便于排查问题

     > release 与 debug 包签名不同，**不能相互覆盖安装**；切换版本前请先卸载旧包（会清除应用数据）。

2. 也可以使用 scoop 安装（bucket 由社区维护）：
   ```sh
   scoop bucket add jin https://github.com/jinzhongjia/scoop-bucket
   scoop install jin/coriander_player
   ```

> 发行版已附带桌面歌词组件；若自行构建 Windows 版，请将 `desktop_lyric.exe` 放到软件目录的 `desktop_lyric/` 下。

## 软件内快捷键（Windows）

页面中有文本框且处于输入状态时会自动忽略快捷键操作。如果要使用快捷键，可以点击输入框以外的地方，然后再次使用。

- `Esc`：返回上一级
- `空格`：暂停 / 播放
- `Ctrl + 左方向键`：上一曲
- `Ctrl + 右方向键`：下一曲

## 支持播放的音乐格式

- mp3, mp2, mp1
- ogg
- wav, wave
- aif, aiff, aifc
- asf, wma
- aac, adts
- m4a
- ac3
- amr, 3ga
- flac
- mpc
- mid
- wv, wvc
- opus
- dsf, dff
- ape

## 歌词

### 支持内嵌歌词的音乐格式

- aac
- aiff
- flac
- m4a
- mp3
- ogg
- opus
- wav（标签必须用 UTF-8 编码）

其他格式仅支持同目录的 `.lrc` 文件或网络歌词。

### 外挂 LRC 支持编码

- utf-8
- utf-16

### 选择默认歌词

默认情况下，软件会先读取本地歌词，如果没有则匹配在线歌词。你可以在正在播放界面的歌词切换按钮展开的菜单中进入选择默认歌词的页面。

![选择默认歌词](软件截图/选择默认歌词.png)

在该界面中，你可以在本地歌词（如果有）和几个匹配程度较高的在线歌词中选择一个作为默认歌词。之后再播放这首音乐时，软件会加载你指定的歌词。

### 歌词特性说明

1. **LRC 歌词的间奏识别**

   在一些 LRC 歌词中，会使用只有时间标签而内容为空的一行来表示上一行的结束，例如：

   ```
   [02:32.57]光は やさしく抱きしめた
   [02:32.57]那天没能放声大哭的我
   [02:39.94]
   [02:55.18]照らされた世界 咲き誇る大切な人
   [02:55.18]光芒普照整个世界 珍重之人绽放于心
   ```

   如果这一行（第三行）的时间戳和下一行的时间戳之间大于 5 秒，就把这两行之间的时间作为间奏时长。**所以，不是所有 LRC 歌词在间奏时都能显示间奏动画。**

2. **逐字歌词的间奏识别**

   逐字歌词都会给出每一行的开始时间和持续时间，因此识别间奏更简单：

   ```
   [5905,5466]<0,217,0>世<217,383,0>界<600,495,0>は<1095,272,0>と<1367,328,0>て<1695,343,0>も<2038,616,0>綺<2654,752,0>麗<3406,276,0>だ<3682,276,0>っ<3958,504,0>た<4462,1004,0>な
   [23037,5254]<0,255,0>書<255,280,0>架<535,312,0>の<847,592,0>隙<1439,312,0>間<1751,223,0>に<1974,160,0>住<2134,144,0>ま<2278,352,0>う<2630,640,0>一<3270,640,0>輪<3910,190,0>花<4100,680,0>は
   ```

   第一行开始于 5905ms、持续 5466ms，第二行开始于 23037ms，两者相差超过 5000ms，因此中间会插入表示间奏的空白行。

## 从源码构建

### 环境要求

- **Flutter 3.27.4**（Dart 3.6.x，stable）
- **Rust** 工具链（`cargo` / `rustc`，由 cargokit 在构建时编译 Rust 部分）
- **Visual Studio Build Tools**（安装「使用 C++ 的桌面开发」工作负载，构建 Windows 版）
- **Inno Setup 6**（仅打包 Windows 安装程序时需要）
- 64 位 **BASS** 运行库（从 [un4seen](https://www.un4seen.com/bass.html) 下载）：
  `bass.dll`、`bassape.dll`、`bassdsd.dll`、`bassflac.dll`、`bassmidi.dll`、`bassmix.dll`、`bassopus.dll`、`basswv.dll`、`basswasapi.dll`
- **Android 构建**：JDK 17、Android SDK（platform 35 / build-tools）、NDK `26.1.10909125`、Rust 目标 `aarch64-linux-android`
- 源码中 `android/app/src/main/jniLibs/arm64-v8a/` 已内置安卓版 BASS `libbass*.so`；`android/app/src/main/cpp/usb/` 下的 USB 独占原生代码会在 Gradle `preBuild` 阶段由 NDK clang 编译为 `libcoriander_usb.so`（arm64-v8a）并随 APK 打包

### Windows 构建步骤

```sh
# 1. 获取依赖
flutter pub get

# 2. 编译 Windows Release
flutter build windows --release

# 3. 将 64 位 BASS 运行库复制到输出目录的 BASS 文件夹
#    输出目录：build\windows\x64\runner\Release\
#    （需确保 Release\BASS\ 下包含上述全部 DLL）

# 4. 打包安装程序（需 Inno Setup 6）
ISCC.exe installer\coriander_player.iss
# 产物：dist\coriander_player-<版本号>-setup.exe

# 5. 打包便携版：将 build\windows\x64\runner\Release\ 下的全部内容压缩为 zip
```

### Android 构建

```sh
flutter pub get
flutter build apk --release   # 产物：build/app/outputs/flutter-apk/app-release.apk（release 签名）
flutter build apk --debug     # 产物：build/app/outputs/flutter-apk/app-debug.apk（debug 签名）
```

签名配置（两个版本使用各自独立的签名）：

| 版本 | 签名方式 | 说明 |
| --- | --- | --- |
| `release` | 正式签名（`android/key.properties`） | 配置后使用 `signingConfigs.release`（`android/app/coriander-release.jks`）；未配置时本地回退 debug 签名（仅用于测试，CI 中要求必须配置） |
| `debug` | 调试签名（`signingConfigs.debug`） | Android Gradle 插件自动生成的 `~/.android/debug.keystore`，与 release 签名相互独立 |

`android/key.properties` 格式（已被 `.gitignore` 排除，请勿提交）：

```properties
storeFile=coriander-release.jks
storePassword=<keystore 密码>
keyAlias=<别名>
keyPassword=<key 密码>
```

生成 keystore 示例：

```sh
keytool -genkeypair -v -keystore android/app/coriander-release.jks -alias coriander \
  -keyalg RSA -keysize 2048 -validity 10000 -storepass <密码> -keypass <密码> \
  -dname "CN=Coriander Player"
```

### 安卓安装（多用户系统仅安装到当前用户）

Android 多用户（机主 / 工作资料 / 访客 / 隐私空间等）下，不带 `--user` 的 `adb install` 会把应用安装到所有用户。只安装到当前正在使用的用户请使用脚本：

```powershell
# Windows PowerShell
scripts\install_android.ps1
# 或指定 APK：scripts\install_android.ps1 -Apk build\app\outputs\flutter-apk\app-debug.apk
```

```sh
# Git Bash / macOS / Linux
scripts/install_android.sh
# 或指定 APK：scripts/install_android.sh build/app/outputs/flutter-apk/app-debug.apk
```

脚本通过 `am get-current-user` 获取当前用户，执行 `adb install -r --user <当前用户>`，并清理其他用户中的同一应用（加 `--keep-others` / `-KeepOthers` 可跳过清理）；不指定 APK 时默认使用 `build/app/outputs/flutter-apk/` 下最新的 debug / profile / release 包。等价的手动命令：

```sh
adb install -r --user "$(adb shell am get-current-user | tr -d '\r')" build/app/outputs/flutter-apk/app-debug.apk
```

### 注意事项

- `lib/page/settings_page/cpfeedback_key.dart` 被 `.gitignore` 排除，首次编译前需要创建：
  ```dart
  // ignore_for_file: constant_identifier_names
  const String CPFEEDBACK_KEY = "";
  ```
  空值仅影响「反馈」功能，不影响其他功能；CI 会在构建前自动生成该空桩。
- 桌面歌词为独立子进程，需要另行编译 [desktop_lyric](https://github.com/Ferry-200/desktop_lyric) 并将产物放到软件目录的 `desktop_lyric/` 下。
- 发布流程见 `.github/workflows/release.yml`：推送到 `main` 后自动运行测试、递增版本号（patch）、构建并发布 Windows 安装包与便携版到 Releases，并生成详细更新日志与 SHA-256 校验值；随后 `android` 任务分别构建 Android release / debug APK，校验两者签名（release 必须与正式 keystore 一致，debug 必须为独立的调试签名），上传 Actions 产物并附加到同一个 GitHub Release。也可在 Actions 页面手动触发并选择递增类型（patch / minor / major）或预发布。版本号解析与写入脚本位于 `.github/scripts/`。
- Android CI 需要在仓库 `Settings → Secrets and variables → Actions` 配置以下 secrets（缺少任一时 `android` 任务会直接失败，避免 release 包误用调试签名）：

  | Secret | 说明 |
  | --- | --- |
  | `ANDROID_KEYSTORE_BASE64` | `coriander-release.jks` 的 Base64 编码（Linux：`base64 -w0 android/app/coriander-release.jks`；PowerShell：`[Convert]::ToBase64String([IO.File]::ReadAllBytes("android/app/coriander-release.jks"))`） |
  | `ANDROID_KEYSTORE_PASSWORD` | keystore 密码 |
  | `ANDROID_KEY_ALIAS` | 密钥别名（如 `coriander`） |
  | `ANDROID_KEY_PASSWORD` | 密钥密码 |

## 运行测试

```sh
flutter test
```

`test/` 下共 48 项测试：

| 测试文件 | 项数 | 覆盖内容 |
| --- | --- | --- |
| `playback_preference_test.dart` | 5 | 上次播放记录 / 播放列表序列化、旧版配置兼容、USB 独占偏好字段、`AndroidAudioOutput.direct` 序列化往返 |
| `uni_page_search_test.dart` | 4 | 搜索过滤与空状态、搜索框聚焦时暂停热键并在退出 / 销毁后恢复、搜索状态全选仅选中可见项 |
| `exclusive_format_test.dart` | 4 | WASAPI 独占格式候选 |
| `usb_exclusive_format_test.dart` | 8 | USB 独占错误码与中文文案、Kotlin 桥错误映射、应用音量到 DAC 硬件音量映射、采样率显示文案、状态模型 |
| `enhanced_lrc_test.dart` | 12 | 增强 LRC（CRLF / BOM / offset / 译文 / 逐字）解析 |
| `check_update_test.dart` | 6 | 版本号比较与安装包参数 |
| `volume_balance_test.dart` | 4 | 音量平衡增益计算 |
| `replaygain_display_test.dart` | 1 | 响度标签显示 |
| `auto_tag_test.dart` | 3 | 自动写入响度标签的筛选条件 |
| `predictive_back_test.dart` | 1 | Android 预测式返回转场组件 |

## 项目结构

```
lib/
  main.dart / entry.dart          应用入口、启动初始化、路由与主题
  salt_ui.dart                    SaltUI 设计系统（色板 / 圆角 / 布局 / 组件主题）
  app_preference.dart             应用偏好模型与持久化（含 Android 输出后端等）
  page/                           各页面（音乐、艺术家、专辑、文件夹、歌单、Jellyfin、搜索、设置等）
  page/audios_page_android.dart   安卓 Salt Player 风格音乐库页面
  page/now_playing_page/          正在播放页（PC 桌面布局 / 安卓 Salt 风格 / 歌词 / 播放列表）
  component/                      通用组件（AudioTile、标题栏、迷你播放条、安卓抽屉、预测式返回转场等）
  library/                        音乐库、歌单、Jellyfin 数据源
  lyric/                          歌词解析与歌词来源
  play_service/                   播放 / 歌词 / 桌面歌词 / 响度 / 睡眠定时 / USB 独占 / 系统音量 / 音频输出信息服务
  src/bass/                       BASS / BASSWASAPI 的 dart:ffi 绑定与 BassPlayer 封装（含 Android 输出后端与 Direct 模式）
  src/rust/                       flutter_rust_bridge 生成代码
rust/src/api/                     Rust 原生能力（标签读取与索引、SMTC、系统主题、字体、日志等）
android/                          Android 工程
  app/src/main/kotlin/...         MainActivity 平台桥、UsbExclusiveBridge、MediaPlaybackService 前台播放服务、InstallResultReceiver
  app/src/main/cpp/usb/           USB 独占原生引擎（UAC 描述符解析、usbfs 等时 URB、环形缓冲、生产者线程）
  app/src/main/jniLibs/arm64-v8a/ 安卓版 BASS 与解码插件 .so
installer/                        Inno Setup 安装脚本
scripts/                          安卓安装脚本（多用户系统仅安装到当前用户）
test/                             Dart 单元与组件测试（48 项）
.github/workflows/                GitHub Actions 发布流程（Windows 与 Android release/debug 构建）
```

用户数据保存在 `文档\coriander_player\` 目录下（Windows）或应用私有数据目录（Android），包含 `index.json`、`playlists.json`、`lyric_source.json`、`settings.json`、`app_preference.json`、`jellyfin.json`、`jellyfin_songs.json`。

## 技术栈

- **UI**：Flutter（Material 3 / Material You）、SaltUI 风格设计令牌、`go_router`、`provider`
- **音频播放**：Un4seen BASS（Windows `bass.dll` / Android `libbass.so` 及解码插件），Windows 独占使用 BASSWASAPI + BASSMIX，Android 共享输出支持 AAudio / OpenSL ES / Direct / AudioTrack 后端
- **原生能力**：Rust + `flutter_rust_bridge`，使用 `lofty` 读取音频标签、`windows-rs` 接入 SMTC / 系统主题
- **Android 原生**：Kotlin（`MainActivity` 平台桥、`UsbExclusiveBridge` USB 独占桥、`MediaPlaybackService` 前台播放服务与 MediaSession、`coriander_player/volume` 与 `coriander_player/audio_output` 通道）、BASS `jniLibs`、自研 C 原生库 `libcoriander_usb.so`（usbfs 等时 URB）
- **平台集成**：`window_manager`、`hotkey_manager`、`path_provider` 等

## 致谢

- 原项目：[Ferry-200/coriander_player](https://github.com/Ferry-200/coriander_player)
- [SaltUI](https://github.com/Moriafly/SaltUI)：界面设计令牌与组件风格参考
- [music_api](https://github.com/yhsj0919/music_api.git)：实现歌曲的匹配和歌词的获取
- [Lofty](https://crates.io/crates/lofty)：歌曲标签获取
- [BASS](https://www.un4seen.com/bass.html)：播放乐曲
- [flutter_rust_bridge](https://pub.dev/packages/flutter_rust_bridge)：实现 Windows 原生交互与标签索引
- [Silicon7921](https://github.com/Silicon7921)：绘制了新图标
- [desktop_lyric](https://github.com/Ferry-200/desktop_lyric)：桌面歌词组件

## 许可证

本项目基于 [GPL-3.0](LICENSE) 许可证开源。

## 软件截图

![音乐页](软件截图/音乐页.png)
![艺术家页](软件截图/艺术家页.png)
![艺术家详情页](软件截图/艺术家详情页.png)
![专辑详情页](软件截图/专辑详情页.png)
![主题选择器](软件截图/主题选择器.png)
![夜间模式](软件截图/夜间模式.png)
![正在播放：LRC歌词](软件截图/正在播放（LRC歌词）.png)
![正在播放：逐字歌词](软件截图/正在播放（逐字歌词）.png)
![正在播放：间奏动画](软件截图/正在播放（间奏动画）.png)
![正在播放：居中对齐](软件截图/正在播放（居中对齐）.png)
![桌面歌词](软件截图/桌面歌词.png)
![桌面歌词：操作栏](软件截图/桌面歌词（操作栏）.png)
![桌面歌词：个性化设置](软件截图/桌面歌词（个性化设置）.png)
![桌面歌词：夜间模式](软件截图/桌面歌词（夜间模式）.png)
