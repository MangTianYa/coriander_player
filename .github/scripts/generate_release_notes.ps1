# 生成详细的 GitHub Release 更新日志（Markdown）。
#
# 根据上一个发布标签到当前 HEAD 的提交记录，按 Conventional Commits 类型分组，
# 并附带下载安装说明、文件大小与 SHA-256 校验值、完整对比链接。

param(
    [Parameter(Mandatory = $true)]
    [string]$Version,
    [string]$PreviousTag = '',
    [string]$Repo = 'MangTianYa/coriander_player',
    [string]$ArtifactsDir = 'dist',
    [string]$OutputPath = 'build\release_notes.md',
    [string]$RepoRoot = '.'
)

$ErrorActionPreference = 'Stop'

# 确保读取 git 输出时按 UTF-8 解码（兼容 Windows PowerShell 5.1）
$oldEncoding = [Console]::OutputEncoding
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch {}
$env:GIT_PAGER = 'cat'

function Get-GitOutput {
    param([string[]]$Arguments)
    Push-Location $RepoRoot
    try {
        $out = & git @Arguments 2>$null
        if ($null -eq $out) { return '' }
        return ($out -join "`n")
    } finally {
        Pop-Location
    }
}

function Escape-Md([string]$text) {
    # 仅转义行首可能被 Markdown 误解析的字符
    if ($null -eq $text) { return '' }
    return $text.Trim()
}

$range = if ([string]::IsNullOrWhiteSpace($PreviousTag)) { 'HEAD' } else { "$PreviousTag..HEAD" }
$logArgs = @('log', $range, '--no-merges', '--pretty=format:%H%x1f%s%x1f%b%x1e')
if ([string]::IsNullOrWhiteSpace($PreviousTag)) {
    $logArgs = @('log', '-30', '--no-merges', '--pretty=format:%H%x1f%s%x1f%b%x1e')
}
$raw = Get-GitOutput -Arguments $logArgs
$headSha = (Get-GitOutput -Arguments @('rev-parse', '--short', 'HEAD')).Trim()

$sections = [ordered]@{
    'feat'     = '✨ 新功能'
    'fix'      = '🐛 问题修复'
    'perf'     = '⚡ 性能优化'
    'refactor' = '♻️ 重构'
    'docs'     = '📝 文档'
    'test'     = '🧪 测试'
    'ci'       = '🔧 构建与 CI'
    'chore'    = '🧹 其他维护'
    'other'    = '📦 其他改动'
}
$typeToSection = @{
    'feat'     = 'feat'
    'fix'      = 'fix'
    'perf'     = 'perf'
    'refactor' = 'refactor'
    'docs'     = 'docs'
    'test'     = 'test'
    'ci'       = 'ci'
    'build'    = 'ci'
    'chore'    = 'chore'
}

$items = @{}
foreach ($key in $sections.Keys) { $items[$key] = New-Object System.Collections.Generic.List[string] }

$commitCount = 0
if (-not [string]::IsNullOrWhiteSpace($raw)) {
    $records = $raw -split [char]0x1e
    foreach ($record in $records) {
        $rec = $record.Trim("`r", "`n")
        if ([string]::IsNullOrWhiteSpace($rec)) { continue }
        $parts = $rec -split [char]0x1f
        if ($parts.Count -lt 2) { continue }
        $hash = $parts[0].Trim()
        $subject = $parts[1].Trim()
        $body = if ($parts.Count -ge 3) { $parts[2] } else { '' }
        if ([string]::IsNullOrWhiteSpace($subject)) { continue }
        # 跳过自动版本号提交与显式跳过 CI 的提交
        if ($subject -match '^chore\(release\):' -or $subject -match '\[skip ci\]') { continue }

        $type = 'other'
        $scope = ''
        $title = $subject
        $m = [regex]::Match($subject, '^(?<type>[A-Za-z]+)(?:\((?<scope>[^)]+)\))?!?:\s*(?<title>.+)$')
        if ($m.Success) {
            $type = $m.Groups['type'].Value.ToLower()
            $scope = $m.Groups['scope'].Value
            $title = $m.Groups['title'].Value.Trim()
        }
        $sectionKey = if ($typeToSection.ContainsKey($type)) { $typeToSection[$type] } else { 'other' }

        $shortHash = if ($hash.Length -gt 7) { $hash.Substring(0, 7) } else { $hash }
        $line = "- "
        if ($scope) {
            $line += "**[${scope}]** ${title}（``$shortHash``）"
        } else {
            $line += "${title}（``$shortHash``）"
        }
        $lines = New-Object System.Collections.Generic.List[string]
        $lines.Add($line)

        if (-not [string]::IsNullOrWhiteSpace($body)) {
            foreach ($bodyLine in ($body -split "`r?`n")) {
                $bl = $bodyLine.Trim()
                if ([string]::IsNullOrWhiteSpace($bl)) { continue }
                if ($bl -match '^(Co-authored-by|Signed-off-by|Reviewed-by|Change-Id):') { continue }
                if ($bl -match '^Full Changelog:') { continue }
                if ($bl.StartsWith('- ') -or $bl.StartsWith('* ')) {
                    $lines.Add("  $bl")
                } else {
                    $lines.Add("  - $bl")
                }
            }
        }
        $items[$sectionKey].Add(($lines -join "`n"))
        $commitCount++
    }
}

$now = [DateTime]::UtcNow
try {
    $cst = [TimeZoneInfo]::FindSystemTimeZoneById('China Standard Time')
    $now = [TimeZoneInfo]::ConvertTimeFromUtc($now, $cst)
    $tzLabel = 'UTC+8'
} catch {
    $tzLabel = 'UTC'
}

$sb = New-Object System.Text.StringBuilder
[void]$sb.AppendLine("# Coriander Player v$Version")
[void]$sb.AppendLine()
[void]$sb.AppendLine("> 构建时间：$($now.ToString('yyyy-MM-dd HH:mm'))（$tzLabel） · 提交：``$headSha`` · 分支：``main``")
[void]$sb.AppendLine()
[void]$sb.AppendLine('## 📋 更新内容')
[void]$sb.AppendLine()
if ($commitCount -eq 0) {
    [void]$sb.AppendLine('- 常规维护与依赖更新。')
    [void]$sb.AppendLine()
} else {
    [void]$sb.AppendLine("本次发布共包含 **$commitCount** 个提交：")
    [void]$sb.AppendLine()
    foreach ($key in $sections.Keys) {
        if ($items[$key].Count -eq 0) { continue }
        [void]$sb.AppendLine("### $($sections[$key])")
        [void]$sb.AppendLine()
        foreach ($item in $items[$key]) {
            [void]$sb.AppendLine($item)
        }
        [void]$sb.AppendLine()
    }
}

[void]$sb.AppendLine('## 📦 下载与安装')
[void]$sb.AppendLine()
[void]$sb.AppendLine("| 文件 | 说明 |")
[void]$sb.AppendLine('| --- | --- |')
[void]$sb.AppendLine("| ``coriander_player-$Version-setup.exe`` | Windows 安装程序，按向导安装；支持覆盖升级，保留个人设置、歌单与播放记录 |")
[void]$sb.AppendLine("| ``coriander_player-$Version-portable.zip`` | Windows 便携版，解压后直接运行 ``coriander_player.exe`` |")
[void]$sb.AppendLine("| ``coriander_player-$Version-linux-x86_64.AppImage`` | Linux 全发行版通用单文件（赋予可执行权限即可运行） |")
[void]$sb.AppendLine("| ``coriander_player-$Version-linux-amd64.deb`` | Debian / Ubuntu / Mint / Pop!_OS / Deepin 安装包（``sudo apt install``） |")
[void]$sb.AppendLine("| ``coriander_player-$Version-linux-x86_64.rpm`` | Fedora / RHEL / Rocky / AlmaLinux / openSUSE 安装包（``sudo dnf install`` / ``sudo zypper install``） |")
[void]$sb.AppendLine("| ``coriander_player-$Version-linux-x86_64.pkg.tar.zst`` | Arch Linux / Manjaro / EndeavourOS 安装包（``sudo pacman -U``） |")
[void]$sb.AppendLine("| ``coriander_player-$Version-linux-x64.tar.gz`` | Linux 通用便携压缩包（解压即用，内置用户态 ``install.sh``） |")
[void]$sb.AppendLine("| ``coriander_player-$Version-android-release.apk`` | Android 正式版（arm64-v8a，release 正式签名），由 Android 构建任务附加到本 Release |")
[void]$sb.AppendLine("| ``coriander_player-$Version-android-debug.apk`` | Android 调试版（arm64-v8a，debug 调试签名），由 Android 构建任务附加到本 Release |")
[void]$sb.AppendLine()
[void]$sb.AppendLine('- 系统要求：Windows 10 / 11 x64；Linux x86_64（GTK3 / PipeWire / PulseAudio / ALSA）；Android 5.0+（arm64-v8a）')
[void]$sb.AppendLine('- 安装完成后可在应用内「设置 → 检查更新」确认当前版本与最新版本')
[void]$sb.AppendLine('- Android 的 release 与 debug 包使用不同签名，不能相互覆盖安装；切换版本前请先卸载旧包（会清除应用数据）')
[void]$sb.AppendLine()

$hashRows = New-Object System.Collections.Generic.List[string]
foreach ($name in @(
    "coriander_player-$Version-setup.exe",
    "coriander_player-$Version-portable.zip",
    "coriander_player-$Version-android-release.apk",
    "coriander_player-$Version-android-debug.apk"
)) {
    $p = Join-Path $ArtifactsDir $name
    if (Test-Path $p) {
        $hash = (Get-FileHash -Path $p -Algorithm SHA256).Hash.ToLower()
        $sizeMb = [math]::Round((Get-Item $p).Length / 1MB, 2)
        $hashRows.Add("| ``$name`` | $sizeMb MB | ``$hash`` |")
    }
}
if ($hashRows.Count -gt 0) {
    [void]$sb.AppendLine('## 🔐 文件校验（SHA-256）')
    [void]$sb.AppendLine()
    [void]$sb.AppendLine('| 文件 | 大小 | SHA-256 |')
    [void]$sb.AppendLine('| --- | --- | --- |')
    foreach ($row in $hashRows) { [void]$sb.AppendLine($row) }
    [void]$sb.AppendLine()
}

[void]$sb.AppendLine('## 🔗 相关链接')
[void]$sb.AppendLine()
if (-not [string]::IsNullOrWhiteSpace($PreviousTag)) {
    [void]$sb.AppendLine("- 完整变更对比：https://github.com/$Repo/compare/$PreviousTag...v$Version")
} else {
    [void]$sb.AppendLine("- 提交记录：https://github.com/$Repo/commits/main")
}
[void]$sb.AppendLine("- 项目主页：https://github.com/$Repo")
[void]$sb.AppendLine("- 问题反馈：https://github.com/$Repo/issues")
[void]$sb.AppendLine()
[void]$sb.AppendLine('---')
[void]$sb.AppendLine()
[void]$sb.AppendLine('_本版本由 GitHub Actions 在推送到 `main` 后自动构建、自动递增版本号并发布。_')

$dir = Split-Path -Parent $OutputPath
if (-not [string]::IsNullOrWhiteSpace($dir)) {
    New-Item -ItemType Directory -Force -Path $dir | Out-Null
}
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($OutputPath, $sb.ToString(), $utf8NoBom)
Write-Host "Release notes written to $OutputPath ($commitCount commits)"

try { [Console]::OutputEncoding = $oldEncoding } catch {}
