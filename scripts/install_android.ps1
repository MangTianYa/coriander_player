<#
将 Android APK 仅安装到「当前正在使用的用户」。

Android 多用户（机主 / 工作资料 / 访客 / 隐私空间等）下，不带 --user 的
`adb install` 会把应用安装到所有用户；本脚本通过 `am get-current-user` 获取当前
用户，使用 `adb install --user <当前用户>` 安装，并清理其他用户中已有的同一应用，
确保应用只存在于当前使用的用户中。

用法：
  scripts\install_android.ps1 [-Apk <APK 路径>] [-UserId <用户ID>] [-KeepOthers]
#>
param(
    [string]$Apk = "",
    [string]$UserId = "",
    [switch]$KeepOthers
)

$ErrorActionPreference = "Stop"
$Package = "com.mangtianya.coriander_player"
$Root = Split-Path -Parent $PSScriptRoot

if (-not $Apk) {
    $candidates = @(
        (Join-Path $Root "build\app\outputs\flutter-apk\app-debug.apk"),
        (Join-Path $Root "build\app\outputs\flutter-apk\app-profile.apk"),
        (Join-Path $Root "build\app\outputs\flutter-apk\app-release.apk")
    )
    foreach ($c in $candidates) {
        if (Test-Path $c) { $Apk = $c; break }
    }
}
if (-not $Apk -or -not (Test-Path $Apk)) {
    Write-Error "找不到 APK，请先执行 flutter build apk --debug（或通过 -Apk 指定 APK 路径）"
    exit 1
}

# 定位 adb
if (-not $env:ADB) {
    $adbCmd = Get-Command adb -ErrorAction SilentlyContinue
    if ($adbCmd) {
        $Adb = $adbCmd.Source
    } elseif ($env:ANDROID_HOME -and (Test-Path (Join-Path $env:ANDROID_HOME "platform-tools\adb.exe"))) {
        $Adb = Join-Path $env:ANDROID_HOME "platform-tools\adb.exe"
    } elseif ($env:ANDROID_SDK_ROOT -and (Test-Path (Join-Path $env:ANDROID_SDK_ROOT "platform-tools\adb.exe"))) {
        $Adb = Join-Path $env:ANDROID_SDK_ROOT "platform-tools\adb.exe"
    } elseif (Test-Path (Join-Path $env:LOCALAPPDATA "Android\Sdk\platform-tools\adb.exe")) {
        $Adb = Join-Path $env:LOCALAPPDATA "Android\Sdk\platform-tools\adb.exe"
    } else {
        Write-Error "找不到 adb，请设置 ADB 或 ANDROID_HOME 环境变量"
        exit 1
    }
} else {
    $Adb = $env:ADB
}

$AdbArgs = @()
if ($env:ANDROID_SERIAL) { $AdbArgs += @("-s", $env:ANDROID_SERIAL) }

function Invoke-Adb {
    param([Parameter(ValueFromRemainingArguments = $true)][string[]]$Args)
    & $Adb @AdbArgs @Args
}

# 当前使用的用户
if (-not $UserId) {
    $UserId = (Invoke-Adb shell am get-current-user 2>$null | Out-String).Trim()
}
if ($UserId -notmatch '^\d+$') {
    Write-Host "无法获取当前用户，回退到用户 0（可用 -UserId 指定）"
    $UserId = "0"
}
Write-Host "当前用户: $UserId"

Write-Host "安装 $Apk 到用户 $UserId ..."
Invoke-Adb install -r --user $UserId $Apk
if ($LASTEXITCODE -ne 0) {
    Write-Error "安装失败"
    exit 1
}

$installed = (Invoke-Adb shell pm list packages --user $UserId $Package | Out-String)
if ($installed -notmatch "package:$([regex]::Escape($Package))") {
    Write-Error "安装校验失败：用户 $UserId 中未找到 $Package"
    exit 1
}
Write-Host "已安装到用户 $UserId：$Package"

# 清理其他用户中的同一应用（确保不出现在其他用户中）
$usersOut = (Invoke-Adb shell pm list users | Out-String)
foreach ($m in [regex]::Matches($usersOut, 'UserInfo\{(\d+):')) {
    $uid = $m.Groups[1].Value
    if ($uid -eq $UserId) { continue }
    $otherPkgs = (Invoke-Adb shell pm list packages --user $uid $Package | Out-String)
    if ($otherPkgs -match "package:$([regex]::Escape($Package))") {
        if ($KeepOthers) {
            Write-Host "提示：用户 $uid 中仍存在 $Package（-KeepOthers 已跳过清理）"
        } else {
            Write-Host "清理其他用户 $uid 中的 $Package ..."
            Invoke-Adb shell pm uninstall --user $uid $Package | Out-Null
        }
    }
}
Write-Host "完成。"
