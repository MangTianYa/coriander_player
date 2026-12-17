# Coriander Player

一款 **Material You** 风格的本地音乐播放器，使用 **Flutter (Dart) + Rust + BASS** 构建，支持 Windows 与 Android。

![音乐页](软件截图/音乐页.png)

> 本仓库是 [Ferry-200/coriander_player](https://github.com/Ferry-200/coriander_player) 的 Fork 版本，在原版基础上加入了 Jellyfin 媒体服务器支持、歌曲搜索、记忆上次播放、正在播放高亮、安装包打包与 GitHub Actions 自动发布等改进。

## 功能特性

### 音乐库与播放
- 扫描本地文件夹构建音乐库，使用 [Lofty](https://crates.io/crates/lofty) 读取标签与内嵌封面
- 按艺术家、专辑、文件夹、歌单等维度浏览；支持排序、列表/网格视图切换、多选批量操作
- 基于 **BASS** 的音频引擎（通过 `dart:ffi` 直接调用 `bass.dll`），支持常见有损与无损格式（FLAC、APE、WAV、AIFF、WavPack、DSD 等）
- 播放模式：顺序播放 / 列表循环 / 单曲循环 / 随机播放；支持「下一首播放」
- **WASAPI 独占模式**：正在播放页底部的 `Shrd / Excl` 按钮可切换，通过 BASSWASAPI 独占输出设备，绕过系统混音器；支持自动格式协商（`BASS_WASAPI_AUTOFORMAT`），当设备不支持歌曲原始采样率时通过 BASSMIX 重采样到设备支持的采样率（如 44.1kHz → 48kHz），仍无法初始化时自动回退到共享模式并提示
- 解码音量（`BASS_ATTRIB_VOLDSP`）独立调节，不影响系统音量
- 接入 Windows 系统媒体控制（SMTC），支持媒体键与系统媒体浮层
- 全局快捷键与多窗口尺寸响应式布局
- 跟随系统主题色 / 亮暗模式，或根据专辑封面提取主题色

### 歌词与桌面歌词
- 支持 LRC 歌词（含间奏识别）、逐字歌词、内嵌歌词与在线歌词匹配
- 可为单曲指定歌词来源（本地歌词或在线匹配结果）
- 独立桌面歌词组件（[desktop_lyric](https://github.com/Ferry-200/desktop_lyric)），支持锁定、个性化设置、主题跟随与夜间模式

### Jellyfin 媒体服务器
- 登录 Jellyfin 服务器，同步并缓存歌曲列表，无需每次启动都联网同步
- 通过 `/Audio/{id}/stream?static=true` 直接串流原始文件（不经过服务器转码）
- 支持远程歌曲的封面、歌词获取与缓存
- 远程歌曲同样支持播放列表、搜索与上次播放恢复

### 本 Fork 的改进
- **「音乐」页搜索歌曲**：按标题、艺术家、专辑实时过滤；搜索状态下多选「全选」只作用于过滤结果；支持 Esc 退出与清除按钮；搜索框聚焦时自动暂停全局快捷键，退出后恢复
- **记忆上次播放**：关闭应用时保存当前播放的歌曲、进度以及完整播放列表（含顺序与随机播放状态）；重启后自动恢复为暂停状态，可继续播放；兼容旧版偏好文件，曲目缺失时回退到完整曲库列表
- **正在播放高亮**：在音乐、专辑、艺术家、文件夹、歌单、Jellyfin、搜索结果等歌曲列表中，当前播放（含暂停）的歌曲整行高亮（主题色背景 + 主色文字 + 均衡器图标）
- **退出流程优化**：退出时先隐藏窗口并并行保存数据，再释放音频资源，最后走系统正常关闭流程，解决退出卡顿与偶发崩溃
- **音量平衡（响度归一化）**：优先读取 ReplayGain / R128 标签；无标签的本地曲目用 BASS 解码 + EBU R128 在后台分析并缓存，目标 -14 LUFS、峰值上限 -1 dBFS，避免削波
- **自动写入响度标签**：内置 [rsgain](https://github.com/complexlogic/rsgain)，检测到本地音乐缺少 ReplayGain 标签时自动写入（可在设置页关闭）；正在播放页与详细信息页会展示读取到的曲目/专辑增益与峰值，并提供音量平衡开关
- **检查更新与一键覆盖安装**：指向本仓库 Releases，按版本号逐段比较并展示更新说明；点击「获取更新」直接下载最新安装包，静默覆盖安装后自动重启应用（安装到 Program Files 时会请求管理员权限）
- **安装包与自动发布**：提供 Inno Setup 安装程序与便携版 zip；推送到 `main` 后 GitHub Actions 自动运行测试、递增版本号、构建并发布到 Releases（含详细更新日志与文件校验值）；Android 任务同时构建 **release** 与 **debug** 两个 APK（分别使用正式签名与调试签名并校验），上传 Actions 产物并附加到同一个 Release
- **Android 版本**：原生前台播放服务与媒体通知（锁屏/通知栏控制、音频焦点、后台播放）、Android 15+ 120Hz 高刷新率适配、系统文件选择器导入自定义背景、SAF 文件夹授权、多用户安装脚本、应用内检查更新与 APK 安装
- 新增单元与组件测试（`test/`），覆盖偏好序列化、搜索交互、音量平衡增益计算、响度标签显示、自动打标签筛选与版本号/安装包参数

## 安装

1. 在 [Releases](https://github.com/MangTianYa/coriander_player/releases/latest) 下载安装包：
   - Windows：
     - `coriander_player-<版本号>-setup.exe`：安装程序，按向导安装即可（支持覆盖升级）
     - `coriander_player-<版本号>-portable.zip`：便携版，解压后运行 `coriander_player.exe`
   - Android（仅 arm64-v8a，要求 Android 5.0+）：
     - `coriander_player-<版本号>-android-release.apk`：正式版，使用 **release 签名**，开启混淆与资源压缩，体积小、性能更好，推荐日常使用
     - `coriander_player-<版本号>-android-debug.apk`：调试版，使用 **debug 签名**，包含调试信息与日志，便于排查问题
     > release 与 debug 包签名不同，**不能相互覆盖安装**；切换版本前请先卸载旧包（会清除应用数据）。
2. 也可以使用 scoop 安装（bucket 由社区维护）：
   ```sh
   scoop bucket add jin https://github.com/jinzhongjia/scoop-bucket
   scoop install jin/coriander_player
   ```

> 发行版已附带桌面歌词组件；若自行构建，请将 `desktop_lyric.exe` 放到软件目录的 `desktop_lyric/` 下。

## 软件内快捷键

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

## 支持内嵌歌词的音乐格式

- aac
- aiff
- flac
- m4a
- mp3
- ogg
- opus
- wav（标签必须用 UTF-8 编码）

其他格式仅支持同目录的 `.lrc` 文件或网络歌词。

## 外挂 LRC 支持编码

- utf-8
- utf-16

## 选择默认歌词

默认情况下，软件会先读取本地歌词，如果没有则匹配在线歌词。你可以在正在播放界面的歌词切换按钮展开的菜单中进入选择默认歌词的页面。

![选择默认歌词](软件截图/选择默认歌词.png)

在该界面中，你可以在本地歌词（如果有）和几个匹配程度较高的在线歌词中选择一个作为默认歌词。之后再播放这首音乐时，软件会加载你指定的歌词。

## 歌词特性说明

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
   [23037,5254]<0,255,0>書<255,280,0>架<535,312,0>の<847,592,0>隙<1439,312,0>間<1751,223,0>に<1974,160,0>住<2134,144,0>ま<2278,352,0>う<2630,640,0>一<3270,640,0>輪<3910,190,0>の<4100,680,0>花<4780,474,0>は
   ```

   第一行开始于 5905ms、持续 5466ms，第二行开始于 23037ms，两者相差超过 5000ms，因此中间会插入表示间奏的空白行。

## 从源码构建

### 环境要求

- **Flutter 3.27.4**（Dart 3.6.x，stable）
- **Rust** 工具链（`cargo` / `rustc`，由 cargokit 在构建时编译 Rust 部分）
- **Visual Studio Build Tools**（安装「使用 C++ 的桌面开发」工作负载）
- **Inno Setup 6**（仅打包安装程序时需要）
- 64 位 **BASS** 运行库（从 [un4seen](https://www.un4seen.com/bass.html) 下载）：
  `bass.dll`、`bassape.dll`、`bassdsd.dll`、`bassflac.dll`、`bassmidi.dll`、`bassmix.dll`、`bassopus.dll`、`basswv.dll`、`basswasapi.dll`

### 构建步骤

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

注意事项：

- `lib/page/settings_page/cpfeedback_key.dart` 被 `.gitignore` 排除，首次编译前需要创建：
  ```dart
  // ignore_for_file: constant_identifier_names
  const String CPFEEDBACK_KEY = "";
  ```
  空值仅影响「反馈」功能，不影响其他功能；CI 会在构建前自动生成该空桩。
- 桌面歌词为独立子进程，需要另行编译 [desktop_lyric](https://github.com/Ferry-200/desktop_lyric) 并将产物放到软件目录的 `desktop_lyric/` 下。
- 发布流程见 `.github/workflows/release.yml`：推送到 `main` 后自动运行测试、递增版本号（patch）、构建并发布 Windows 安装包与便携版到 Releases，并生成详细更新日志与 SHA-256 校验值；随后 `android` 任务分别构建 Android release / debug APK，校验两者签名（release 必须与正式 keystore 一致，debug 必须为独立的调试签名），上传 Actions 产物（`coriander_player-<版本号>-android`）并附加到同一个 GitHub Release。也可在 Actions 页面手动触发并选择递增类型（patch / minor / major）或预发布。版本号解析与写入脚本位于 `.github/scripts/`。
- Android CI 需要在仓库 `Settings → Secrets and variables → Actions` 配置以下 secrets（缺少任一时 `android` 任务会直接失败，避免 release 包误用调试签名）：

  | Secret | 说明 |
  | --- | --- |
  | `ANDROID_KEYSTORE_BASE64` | `coriander-release.jks` 的 Base64 编码（Linux：`base64 -w0 android/app/coriander-release.jks`；PowerShell：`[Convert]::ToBase64String([IO.File]::ReadAllBytes("android/app/coriander-release.jks"))`） |
  | `ANDROID_KEYSTORE_PASSWORD` | keystore 密码 |
  | `ANDROID_KEY_ALIAS` | 密钥别名（如 `coriander`） |
  | `ANDROID_KEY_PASSWORD` | 密钥密码 |

### 安卓构建（release / debug 双版本）

环境要求：

- **Flutter 3.27.4**（Dart 3.6.x，stable）
- **JDK 17**（Android Gradle 插件要求）
- **Android SDK**（platform 35 / build-tools，需接受许可）
- **Rust** 工具链 + Android 目标：`rustup target add aarch64-linux-android`
- 仅支持 `arm64-v8a`（`android/app/build.gradle` 的 `abiFilters` 已限定），最低 Android 5.0（API 21），targetSdk 35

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

构建命令：

```sh
flutter pub get
flutter build apk --release   # 产物：build/app/outputs/flutter-apk/app-release.apk（release 签名）
flutter build apk --debug     # 产物：build/app/outputs/flutter-apk/app-debug.apk（debug 签名）
```

安装到设备请使用下方「安卓安装」脚本（多用户系统仅安装到当前用户）。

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

## 运行测试

```sh
flutter test
```

包含：

- `test/playback_preference_test.dart`：上次播放记录与播放列表的序列化、旧版配置兼容
- `test/uni_page_search_test.dart`：搜索过滤与空状态、搜索框聚焦时暂停热键并在退出/销毁后恢复、搜索状态全选仅选中可见项

## 项目结构

```
lib/
  main.dart / entry.dart          应用入口、路由
  page/                           各页面（音乐、艺术家、专辑、文件夹、歌单、Jellyfin、搜索、设置等）
  page/now_playing_page/          正在播放页（歌词 / 播放列表视图）
  component/                      通用组件（AudioTile、标题栏、迷你播放条等）
  library/                        音乐库、歌单、Jellyfin 数据源
  lyric/                          歌词解析与歌词来源
  play_service/                   播放服务（PlaybackService / LyricService / DesktopLyricService）
  src/bass/                       BASS / BASSWASAPI 的 dart:ffi 绑定与 BassPlayer 封装
  src/rust/                       flutter_rust_bridge 生成代码
rust/src/api/                     Rust 原生能力（标签读取、SMTC、系统主题、字体、日志等）
android/                          Android 工程（Kotlin 原生桥 MainActivity、前台播放服务 MediaPlaybackService、BASS jniLibs 等）
installer/                        Inno Setup 安装脚本
scripts/                          安卓安装脚本（多用户系统仅安装到当前用户）
test/                             Dart 单元与组件测试
.github/workflows/                GitHub Actions 发布流程（Windows 与 Android release/debug 构建）
```

用户数据保存在 `文档\coriander_player\` 目录下（`index.json`、`playlists.json`、`lyric_source.json`、`settings.json`、`app_preference.json`、`jellyfin.json`、`jellyfin_songs.json`）。

## 技术栈

- **UI**：Flutter（Material 3 / Material You）、`go_router`、`provider`
- **音频播放**：Un4seen BASS（`bass.dll`）、BASSWASAPI（`basswasapi.dll`）与 BASSMIX（`bassmix.dll`），通过 `dart:ffi` 调用
- **原生能力**：Rust + `flutter_rust_bridge`，使用 `lofty` 读取音频标签、`windows-rs` 接入 SMTC / 系统主题
- **Android 原生**：Kotlin（`MainActivity` 平台桥、`MediaPlaybackService` 前台播放服务与 MediaSession、BASS `jniLibs`）
- **平台集成**：`window_manager`、`hotkey_manager`、`tray_manager` 等

## 致谢

- 原项目：[Ferry-200/coriander_player](https://github.com/Ferry-200/coriander_player)
- [music_api](https://github.com/yhsj0919/music_api.git)：实现歌曲的匹配和歌词的获取
- [Lofty](https://crates.io/crates/lofty)：歌曲标签获取
- [BASS](https://www.un4seen.com/bass.html)：播放乐曲
- [flutter_rust_bridge](https://pub.dev/packages/flutter_rust_bridge)：实现许多 Windows 原生交互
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
