# 将指定版本号同步写入项目中的版本号定义处：
#   - pubspec.yaml（version 字段，Flutter 构建与 exe 版本资源使用）
#   - installer/coriander_player.iss（MyAppVersion，安装程序文件名与显示版本）
#   - lib/app_settings.dart（AppSettings.version，应用内「当前版本」与检查更新使用）
#
# 使用 UTF-8（无 BOM）写回，保留文件原有换行符。

param(
    [Parameter(Mandatory = $true)]
    [string]$Version,
    [string]$RepoRoot = '.'
)

$ErrorActionPreference = 'Stop'

if ($Version -notmatch '^\d+\.\d+\.\d+$') {
    throw "版本号格式无效（应为 x.y.z）：$Version"
}

function Update-VersionFile {
    param(
        [string]$Path,
        [string]$Pattern,
        [string]$Replacement,
        [string]$Label
    )
    if (-not (Test-Path $Path)) { throw "文件不存在：$Path" }
    $old = [System.IO.File]::ReadAllText($Path, [System.Text.Encoding]::UTF8)
    if (-not [regex]::IsMatch($old, $Pattern)) {
        throw "[$Label] 未找到版本号定义：$Path"
    }
    $new = [regex]::Replace($old, $Pattern, $Replacement)
    if ($old -eq $new) {
        Write-Host "[$Label] 已是目标版本，无需修改：$Path"
        return
    }
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $new, $utf8NoBom)
    Write-Host "[$Label] 已更新为 $Version：$Path"
}

Update-VersionFile `
    -Path (Join-Path $RepoRoot 'pubspec.yaml') `
    -Pattern '(?m)^version:\s*\S+' `
    -Replacement "version: $Version" `
    -Label 'pubspec'

Update-VersionFile `
    -Path (Join-Path $RepoRoot 'installer\coriander_player.iss') `
    -Pattern '(?m)^(#define\s+MyAppVersion\s+")[^"]*(")' `
    -Replacement ('${1}' + $Version + '${2}') `
    -Label 'installer'

Update-VersionFile `
    -Path (Join-Path $RepoRoot 'lib\app_settings.dart') `
    -Pattern '(static const String version = ")[^"]*(";)' `
    -Replacement ('${1}' + $Version + '${2}') `
    -Label 'app_settings'
