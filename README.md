# Coriander Player

![platform](https://img.shields.io/badge/platform-Windows%20%7C%20Android-2f6fed)
![Flutter](https://img.shields.io/badge/Flutter-3.27.4-02569B?logo=flutter&logoColor=white)
![License](https://img.shields.io/badge/license-GPL--3.0-green)


Flutter 写界面，Rust 做标签与系统集成，BASS 负责解码输出；一套代码同时运行在 Windows 和 Android 上，并为两端分别做了真正意义上的「独占输出」——Windows 走 WASAPI 独占，Android 走自研 USB Audio Host 直通 USB DAC。

![音乐页](软件截图/音乐页.png)

> [!NOTE]
> 本项目是 [Ferry-200/coriander_player](https://github.com/Ferry-200/coriander_player) 的 Fork，在原版之上持续加入了大量新能力，详见 [这个 Fork 做了什么](#这个-fork-做了什么)。

> [!IMPORTANT]
> 本 Fork 的全部改动由 AI 完成。作者只提需求、点按钮、反馈问题；设计取舍与任何 Bug 均由 AI 负责，与原项目作者无关。

---

## 快速了解

| 能力 | 说明 |
| --- | --- |
| 平台 | Windows 10/11（x64）、Android 5.0+（`arm64-v8a`） |
| 音频内核 | Un4seen BASS + 解码插件（FLAC / APE / DSD / WavPack / Opus / MIDI 等） |
| 位完美输出 | Windows：WASAPI 独占；Android：USB 独占（UAC 1.0/2.0，usbfs 等时 URB） |
| 共享输出 | Windows：WASAPI 共享；Android：AAudio / OpenSL ES / Direct / AudioTrack 可切换 |
| 媒体库 | 本地文件夹、歌单、Jellyfin 服务器、在线歌词匹配 |
| 界面 | SaltUI / Material You、莫奈取色、亮暗主题、响应式布局 |
| 自动化 | 推送 `main` 自动测试 → 升版本 → 构建 Windows + Android → 发布 Release |

---

## 这个 Fork 做了什么

原版已经是一个完成度很高的桌面播放器，本 Fork 在此基础上主要做了这些事：

- **Android 端完整落地**：从权限、存储访问、前台播放服务、MediaSession 通知栏 / 锁屏 / 蓝牙控制，到音频焦点、唤醒锁、后台保活、返回键切后台、预测性返回手势，全部按移动端习惯重做。
- **Android USB 独占输出（位完美）**：不经过 AudioFlinger，也不经过系统的 USB Audio HAL，直接通过 usbfs 等时 URB 把 PCM 送给 USB DAC。
- **Android 共享输出后端可切换**：AAudio（默认）、OpenSL ES、Direct（按源采样率请求系统 direct 输出，实验性）、AudioTrack。
- **数字音量**：独占模式下支持解码端 10 ms 线性增益，与系统媒体音量双向同步；也可切到 DAC 硬件音量保持软件增益恒 1。
- **Salt Player 风格移动端界面**：重绘播放页、高斯模糊侧边抽屉、悬浮迷你播放条、全屏歌曲操作页、睡眠定时。
- **实用性功能**：歌曲搜索、记忆上次播放、正在播放高亮、音量平衡（ReplayGain / R128 + 后台分析）、自动写入响度标签（Windows）、应用内检查更新（Windows 静默覆盖安装，Android 交给系统浏览器下载安装）。
- **Jellyfin**：登录、缓存曲库、原文件直连串流、封面与歌词缓存。
- **发布链路**：Windows 安装包 / 便携版与 Android release / debug 双包，由 GitHub Actions 全自动构建与发布。

---

## 功能详解

### 音乐库

- 选择一个或多个本地文件夹即可建立曲库，标签与内嵌封面由 Rust 侧的 [Lofty](https://crates.io/crates/lofty) 读取。
- 支持按歌曲、艺术家、专辑、文件夹、歌单浏览，列表与网格视图可切换，支持排序、多选与批量操作。
- 支持单曲「下一首播放」。
- 支持接入 Jellyfin：同步并缓存曲目，播放时通过 `/Audio/{id}/stream?static=true` 直接拉取原始文件，不经过服务器转码；远程曲目同样支持封面、歌词、歌单、搜索和上次播放恢复。

### 播放与音质

- 播放模式：顺序、列表循环、单曲循环、随机。
- 音量：Windows 使用独立于系统音量的解码音量（`BASS_ATTRIB_VOLDSP`）；Android 共享输出与 USB 独占数字音量模式下，应用音量直接对应系统媒体音量，滑块与手机音量键双向同步，解码端只叠加音量平衡增益，避免「应用音量 × 系统音量」双重衰减（退出 USB 独占切回共享输出后音量不会明显变小）。
- **音量平衡**：优先读取 ReplayGain / R128 标签；没有标签的本地曲目会在后台用 BASS 解码并按 EBU R128 分析（目标 -14 LUFS，峰值上限 -1 dBFS），结果缓存复用；播放页与详情页会显示增益和峰值，并提供开关。
- Windows 端内置 [rsgain](https://github.com/complexlogic/rsgain)，发现本地曲目缺少 ReplayGain 标签时可自动写入，可在设置中关闭。

### 歌词

- 支持 `.lrc` 外挂歌词（UTF-8 / UTF-16）、内嵌歌词、逐字歌词、在线歌词匹配。
- 支持为单曲指定默认歌词来源；Android 歌词页左下角会标出当前来源（`词 EMBEDDED` / `ONLINE`）。
- 支持 LRC 与逐字歌词的间奏识别（详见 [歌词特性](#歌词特性)）。
- Windows 提供独立桌面歌词组件（[desktop_lyric](https://github.com/Ferry-200/desktop_lyric)），可锁定、调样式、跟随主题与夜间模式。

### 界面

- 自建 **SaltUI** 设计令牌（`lib/salt_ui.dart`），圆角等参数按平台区分：Android 8 / 16 / 24，桌面 4 / 6 / 10。
- 主题支持跟随系统、手动亮暗、从封面取色；Android 支持系统动态取色（Monet），未使用自定义背景时背景、卡片、弹窗会完整跟随壁纸配色。
- Android 播放页采用 Salt Player 风格：大圆角封面、两行歌词预览、细进度条、实心大号播放控制、底部功能行；侧边菜单为独立高斯模糊抽屉；底部有悬浮迷你播放条。
- 自定义背景在亮 / 暗模式下都做了柔光遮罩处理，不会压住文字。
- Windows 保持桌面布局，支持窗口响应式调整与全局快捷键。

### 稳定性与细节

- 退出时先隐藏窗口并并行保存数据，再释放音频资源，最后正常关闭。
- 启动时恢复上次播放的曲目、进度与播放列表（顺序 / 随机状态），恢复后为暂停状态；偏好兼容旧版本，曲目缺失时回退到完整曲库。
- 列表中当前播放（含暂停）的歌曲整行高亮，覆盖音乐、专辑、艺术家、文件夹、歌单、Jellyfin 和搜索结果。
- 「音乐」页支持按标题、艺术家、专辑实时搜索；搜索状态下「全选」只选中过滤结果；搜索框聚焦时暂停全局快捷键，退出后恢复。

---

## 独占输出与音频后端

### Windows：WASAPI 独占

- 在正在播放页底部用 `Shrd / Excl` 按钮切换。
- 通过 BASSWASAPI 独占输出绕过系统混音器，支持 `BASS_WASAPI_AUTOFORMAT` 自动格式协商。
- 设备不支持源采样率时，用 BASSMIX 重采样到设备支持的采样率（候选顺序：48k / 44.1k / 96k / 88.2k / 192k / 176.4k / 32k）。
- 独占失败会自动回到共享模式并给出提示。

### Android：USB 独占 · 位完美

在设置页打开「USB 独占输出（位完美）」，或使用播放页的独占按钮。首次开启会有确认说明；偏好会保存，下次启动静默恢复。

工作方式：

1. 申请 USB 权限后，以 `claimInterface(force = true)` 从内核 `snd-usb-audio` 手中接管 DAC 的音频接口。
2. 自研原生库 `libcoriander_usb.so` 解析 UAC 1.0 / 2.0 描述符，按歌曲的采样率、声道数、位深协商 alt setting。
3. 通过 usbfs 提交 64 个等时 URB 持续传输，异步反馈端点负责时钟同步；环形缓冲与生产者线程把解码线程和 USB I/O 解耦。
4. 音频数据不经过 AudioFlinger，也不经过系统 USB Audio HAL，直达到 DAC。

音量与听感：

- **数字音量（默认）**：在解码端做 10 ms 线性增益平滑，所有 DAC 都可用；手机音量键、系统媒体音量与应用音量双向同步。
- **DAC 硬件音量**：关闭「独占模式数字音量」后启用，音量映射到 DAC 的 Feature Unit，软件增益恒为 1.0，保持位完美；如果 DAC 没有硬件音量能力，会自动回退到数字音量。
- 开播、暂停、恢复均使用 15 ms 线性淡出 / 淡入消除爆音；暂停时保持 DAC 占用并输出静音。
- 单曲循环走 BASS 原生 `BASS_SAMPLE_LOOP`，曲末无缝回绕；切歌时按新格式重新协商。
- 拔出 DAC 自动切回共享输出继续播放并提示；开启失败或格式不支持时也会回退共享输出。

### Android：共享模式输出后端

独占关闭时，设置页「安卓音频输出后端」提供四个选项，切换立即生效并保存；独占期间该项置灰。

| 选项 | 底层 | 说明 |
| --- | --- | --- |
| **AAudio** | AAudio | 默认，延迟较低 |
| **OpenSL ES** | OpenSL ES | 兼容性更好 |
| **Direct** | AAudio + `BASS_DEVICE_FREQ` | 实验性：按源采样率重新初始化输出，向系统请求 44.1 / 96 / 192 kHz 等采样率，设置页会实时显示当前请求的采样率；源采样率等于系统混音率、未连接 USB DAC 或设备不支持时回退到系统混音 |
| **AudioTrack** | Java AudioTrack | 走系统默认轨道 |

> **关于 Direct 的真实表现**：能否进入 `direct_pcm`（`AUDIO_OUTPUT_FLAG_DIRECT`）由 ROM 的 AudioPolicy 决定。实测在 Nothing A069（Android 17）接原道 Octave 时，系统为 USB 输出准备了优先级更高的 `hifi_playback` 混音输出（384 kHz MIXER），共享模式下仍会被系统重采样；换用 OpenSL ES 或 AudioTrack 后端结果相同。想真正绕开系统音频栈、拿到位完美，请用上面的 USB 独占。

---

## 安装

前往 [Releases](https://github.com/MangTianYa/coriander_player/releases/latest) 下载：

| 平台 | 文件 | 说明 |
| --- | --- | --- |
| Windows | `coriander_player-<版本>-setup.exe` | 安装程序，支持覆盖升级 |
| Windows | `coriander_player-<版本>-portable.zip` | 便携版，解压即用 |
| Android | `coriander_player-<版本>-android-release.apk` | 正式版，release 签名，开启混淆与资源压缩，推荐 |
| Android | `coriander_player-<版本>-android-debug.apk` | 调试版，debug 签名，带日志，便于排查问题 |

- 两个 Android 包签名不同，**不能互相覆盖安装**；切换前需要先卸载旧包（会清空应用数据）。
- 发行版已包含桌面歌词组件；自行构建 Windows 版时需要把 `desktop_lyric.exe` 放进软件目录的 `desktop_lyric/` 下。
- 也可以使用社区维护的 scoop bucket：

  ```sh
  scoop bucket add jin https://github.com/jinzhongjia/scoop-bucket
  scoop install jin/coriander_player
  ```

- 应用内「检查更新」指向本仓库 Releases，按版本号逐段比较；Windows 下载安装包后静默覆盖并自动重启；Android 只用系统浏览器打开 APK 下载直链，由浏览器下载、用户在通知栏点击安装（应用自身不下载也不安装 APK，不申请 `REQUEST_INSTALL_PACKAGES`）。

---

## 使用参考

### 快捷键（Windows）

输入框聚焦时会自动屏蔽快捷键，点击输入框以外区域即可恢复。

| 按键 | 作用 |
| --- | --- |
| `Esc` | 返回上一级 |
| `空格` | 暂停 / 播放 |
| `Ctrl + ←` | 上一曲 |
| `Ctrl + →` | 下一曲 |

### 支持播放的格式

`mp3` `mp2` `mp1` `ogg` `wav` `wave` `aif` `aiff` `aifc` `asf` `wma` `aac` `adts` `m4a` `ac3` `amr` `3ga` `flac` `mpc` `mid` `wv` `wvc` `opus` `dsf` `dff` `ape`

### 内嵌歌词支持

`aac` `aiff` `flac` `m4a` `mp3` `ogg` `opus` `wav`（wav 标签必须为 UTF-8 编码）

其余格式仅支持同目录 `.lrc` 或在线歌词。

### 选择默认歌词

默认逻辑是「先本地、后在线」。在正在播放页展开歌词切换菜单，可进入选择默认歌词页面，在本地歌词与若干高匹配度在线结果中指定一个，之后播放该曲目时会固定加载它。

![选择默认歌词](软件截图/选择默认歌词.png)

### 歌词特性

**LRC 间奏识别**：有些 LRC 用「只有时间标签、内容为空」的一行表示上一行结束：

```text
[02:32.57]光は やさしく抱きしめた
[02:32.57]那天没能放声大哭的我
[02:39.94]
[02:55.18]照らされた世界 咲き誇る大切な人
[02:55.18]光芒普照整个世界 珍重之人绽放于心
```

如果这个空行的时间戳与下一行时间戳相差超过 5 秒，中间会被当作间奏，显示间奏动画。因此并不是所有 LRC 都有间奏动画。

**逐字歌词间奏识别**：逐字歌词每行自带起始时间与持续时长，判断更直接：

```text
[5905,5466]<0,217,0>世<217,383,0>界<600,495,0>は<1095,272,0>と<1367,328,0>て<1695,343,0>も<2038,616,0>綺<2654,752,0>麗<3406,276,0>だ<3682,276,0>っ<3958,504,0>た<4462,1004,0>な
[23037,5254]<0,255,0>書<255,280,0>架<535,312,0>の<847,592,0>隙<1439,312,0>間<1751,223,0>に<1974,160,0>住<2134,144,0>ま<2278,352,0>う<2630,640,0>一<3270,640,0>輪<3910,190,0>花<4100,680,0>は
```

第一行 5905 ms 开始、持续 5466 ms，第二行 23037 ms 开始，间隔超过 5000 ms，中间会插入空白间奏行。

---

## 从源码构建

### 环境

- Flutter **3.27.4**（Dart 3.6.x stable）
- Rust 工具链（cargokit 在构建时编译 Rust 部分）
- Windows：Visual Studio Build Tools（「使用 C++ 的桌面开发」）、Inno Setup 6（仅打包安装程序需要）
- 64 位 BASS 运行库（[un4seen](https://www.un4seen.com/bass.html)）：`bass.dll`、`bassape.dll`、`bassdsd.dll`、`bassflac.dll`、`bassmidi.dll`、`bassmix.dll`、`bassopus.dll`、`basswv.dll`、`basswasapi.dll`
- Android：JDK 17、Android SDK（platform 35 / build-tools）、NDK `26.1.10909125`、Rust 目标 `aarch64-linux-android`
- 安卓版 `libbass*.so` 已放在 `android/app/src/main/jniLibs/arm64-v8a/`；USB 独占原生代码位于 `android/app/src/main/cpp/usb/`，Gradle `preBuild` 阶段会用 NDK clang 编成 `libcoriander_usb.so` 一并打包

### Windows

```sh
flutter pub get
flutter build windows --release
# 把上面的 64 位 BASS DLL 复制到 build\windows\x64\runner\Release\BASS\
ISCC.exe installer\coriander_player.iss     # 产物：dist\coriander_player-<版本>-setup.exe
# 便携版：将 build\windows\x64\runner\Release\ 整体压缩为 zip
```

### Android

```sh
flutter pub get
flutter build apk --release   # build/app/outputs/flutter-apk/app-release.apk
flutter build apk --debug     # build/app/outputs/flutter-apk/app-debug.apk
```

签名说明：

| 包 | 签名 | 备注 |
| --- | --- | --- |
| release | `android/key.properties` → `signingConfigs.release` | 未配置时本地回退 debug 签名；CI 中强制要求配置 |
| debug | Android Gradle 插件生成的调试签名 | 与 release 相互独立 |

`android/key.properties`（已在 `.gitignore` 中）：

```properties
storeFile=coriander-release.jks
storePassword=<keystore 密码>
keyAlias=<别名>
keyPassword=<key 密码>
```

生成 keystore：

```sh
keytool -genkeypair -v -keystore android/app/coriander-release.jks -alias coriander \
  -keyalg RSA -keysize 2048 -validity 10000 -storepass <密码> -keypass <密码> \
  -dname "CN=Coriander Player"
```

### 多用户设备安装

多用户（工作资料 / 访客 / 隐私空间）下，不带 `--user` 的 `adb install` 会装进所有用户。请用脚本只装到当前用户：

```powershell
scripts\install_android.ps1                      # 自动选最新 APK
scripts\install_android.ps1 -Apk <路径>
```

```sh
scripts/install_android.sh
scripts/install_android.sh <apk路径>
```

脚本会读取 `am get-current-user`，执行 `adb install -r --user <uid>`，并清理其他用户中的同包（`--keep-others` / `-KeepOthers` 可跳过清理）。手动等价写法：

```sh
adb install -r --user "$(adb shell am get-current-user | tr -d '\r')" build/app/outputs/flutter-apk/app-debug.apk
```

### 构建注意事项

- `lib/page/settings_page/cpfeedback_key.dart` 不在仓库里，首次编译前需自行创建；为空只影响「反馈」功能。CI 会自动生成空桩：

  ```dart
  // ignore_for_file: constant_identifier_names
  const String CPFEEDBACK_KEY = "";
  ```

- 桌面歌词是独立进程，需要另编 [desktop_lyric](https://github.com/Ferry-200/desktop_lyric) 并放到 `desktop_lyric/`。
- CI 定义在 `.github/workflows/release.yml`：推送 `main` 后先跑测试，再递增 patch 版本号，构建 Windows 安装包 / 便携版并发布 Release（含更新日志与 SHA-256）；随后 `android` 任务构建 release 与 debug 两个 APK，校验签名后附加到同一 Release。也可以在 Actions 页面手动触发，选择 patch / minor / major 或预发布。版本号处理脚本在 `.github/scripts/`。
- Android 任务依赖以下 Secrets（缺任何一个都会直接失败，避免 release 包误用调试签名）：

  | Secret | 内容 |
  | --- | --- |
  | `ANDROID_KEYSTORE_BASE64` | `coriander-release.jks` 的 Base64（`base64 -w0 android/app/coriander-release.jks`） |
  | `ANDROID_KEYSTORE_PASSWORD` | keystore 密码 |
  | `ANDROID_KEY_ALIAS` | 密钥别名 |
  | `ANDROID_KEY_PASSWORD` | 密钥密码 |

---

## 运行测试

```sh
flutter test
```

当前共 **48 项**，全部通过：

| 文件 | 项数 | 内容 |
| --- | --- | --- |
| `test/playback_preference_test.dart` | 5 | 上次播放 / 播放列表序列化、旧版兼容、USB 独占偏好、`AndroidAudioOutput.direct` 往返 |
| `test/uni_page_search_test.dart` | 4 | 搜索过滤与空状态、热键暂停与恢复、搜索状态全选 |
| `test/exclusive_format_test.dart` | 4 | WASAPI 独占格式候选 |
| `test/usb_exclusive_format_test.dart` | 8 | USB 独占错误码与文案、桥错误映射、音量映射、采样率文案、状态模型 |
| `test/enhanced_lrc_test.dart` | 12 | 增强 LRC（CRLF / BOM / offset / 译文 / 逐字）解析 |
| `test/check_update_test.dart` | 6 | 版本号比较与安装参数 |
| `test/volume_balance_test.dart` | 4 | 音量平衡增益计算 |
| `test/replaygain_display_test.dart` | 1 | 响度标签显示 |
| `test/auto_tag_test.dart` | 3 | 自动写入响度标签的筛选 |
| `test/predictive_back_test.dart` | 1 | Android 预测性返回转场组件 |

---

## 项目结构

```text
lib/
  main.dart / entry.dart            启动初始化、路由、主题
  salt_ui.dart                      SaltUI 设计令牌
  app_preference.dart               偏好模型与持久化
  page/                             音乐 / 艺术家 / 专辑 / 文件夹 / 歌单 / Jellyfin / 搜索 / 设置等页面
  page/audios_page_android.dart     Android 音乐库页面
  page/now_playing_page/            正在播放页（桌面 / Android 两套布局）
  component/                        通用组件（列表项、标题栏、迷你播放条、抽屉、预测性返回等）
  library/                          音乐库、歌单、Jellyfin 数据层
  lyric/                            歌词解析与来源管理
  play_service/                     播放、歌词、桌面歌词、响度、睡眠定时、USB 独占、系统音量、音频输出信息服务
  src/bass/                         BASS / BASSWASAPI 的 FFI 绑定与 BassPlayer（含 Android 后端与 Direct 模式）
  src/rust/                         flutter_rust_bridge 生成代码
rust/src/api/                       Rust 侧：标签读取与索引、SMTC、系统主题、字体、日志
android/
  app/src/main/kotlin/...           MainActivity 平台桥、UsbExclusiveBridge、MediaPlaybackService
  app/src/main/cpp/usb/             USB 独占原生引擎（UAC 解析、等时 URB、环形缓冲、生产者线程）
  app/src/main/jniLibs/arm64-v8a/   Android 版 BASS 与插件
installer/                          Inno Setup 脚本
scripts/                            Android 安装脚本（仅安装到当前用户）
test/                               48 项单元 / 组件测试
.github/workflows/                  Release 工作流
```

用户数据位置：Windows 在 `文档\coriander_player\`，Android 在应用私有目录；包含 `index.json`、`playlists.json`、`lyric_source.json`、`settings.json`、`app_preference.json`、`jellyfin.json`、`jellyfin_songs.json`。

---

## 技术栈

- **界面**：Flutter（Material 3 / Material You）、`go_router`、`provider`、SaltUI 风格令牌
- **音频**：BASS（Windows `bass.dll` / Android `libbass.so` + 插件）；Windows 独占用 BASSWASAPI + BASSMIX；Android 共享输出支持 AAudio / OpenSL ES / Direct / AudioTrack
- **原生**：Rust + `flutter_rust_bridge`（`lofty` 读标签、`windows-rs` 接 SMTC 与系统主题）
- **Android**：Kotlin 平台桥与 `MediaPlaybackService`（MediaSession）、`coriander_player/volume` 与 `coriander_player/audio_output` 通道、自研 C 库 `libcoriander_usb.so`
- **桌面集成**：`window_manager`、`hotkey_manager`、`path_provider`

---

## 致谢

- [Ferry-200/coriander_player](https://github.com/Ferry-200/coriander_player)：原项目
- [SaltUI](https://github.com/Moriafly/SaltUI)：设计令牌与组件风格参考
- [music_api](https://github.com/yhsj0919/music_api.git)：歌曲匹配与歌词获取
- [Lofty](https://crates.io/crates/lofty)：音频标签读取
- [BASS](https://www.un4seen.com/bass.html)：音频播放引擎
- [flutter_rust_bridge](https://pub.dev/packages/flutter_rust_bridge)：Rust 与 Dart 桥接
- [Silicon7921](https://github.com/Silicon7921)：新图标绘制
- [desktop_lyric](https://github.com/Ferry-200/desktop_lyric)：桌面歌词组件

## 许可证

[GPL-3.0](LICENSE)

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
