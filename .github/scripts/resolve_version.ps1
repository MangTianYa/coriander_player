# 解析下一个发布版本号。
#
# 规则：
#   - 读取 pubspec.yaml 版本号与所有 git 标签（形如 1.6.5 / v1.6.5）中的最大版本号；
#   - Bump = auto（push 触发）：若 pubspec 版本已高于最新标签（手动升过版本），直接使用；
#     否则在 max(pubspec, 最新标签) 基础上递增 patch（例如最新 1.6.5 -> 1.6.6）；
#   - Bump = patch/minor/major（手动触发）：在 max(pubspec, 最新标签) 基础上按类型递增。
#
# 结果写入环境变量 GITHUB_OUTPUT（若存在），输出项：version / tag / previous_tag / previous_version。

param(
    [ValidateSet('auto', 'patch', 'minor', 'major')]
    [string]$Bump = 'auto',
    [string]$RepoRoot = '.'
)

$ErrorActionPreference = 'Stop'

function Parse-SemVer([string]$text) {
    if ([string]::IsNullOrWhiteSpace($text)) { return $null }
    $m = [regex]::Match($text.Trim(), '^[vV]?(\d+)\.(\d+)\.(\d+)')
    if (-not $m.Success) { return $null }
    return @([int]$m.Groups[1].Value, [int]$m.Groups[2].Value, [int]$m.Groups[3].Value)
}

function Compare-SemVer($a, $b) {
    for ($i = 0; $i -lt 3; $i++) {
        if ($a[$i] -ne $b[$i]) { return $a[$i] - $b[$i] }
    }
    return 0
}

function Format-SemVer($v) {
    return "$($v[0]).$($v[1]).$($v[2])"
}

function Increment-SemVer($v, [string]$kind) {
    $major = $v[0]
    $minor = $v[1]
    $patch = $v[2]
    switch ($kind) {
        'major' { $major++; $minor = 0; $patch = 0 }
        'minor' { $minor++; $patch = 0 }
        default { $patch++ }
    }
    return @($major, $minor, $patch)
}

# 1. 读取 pubspec.yaml 版本号
$pubspecPath = Join-Path $RepoRoot 'pubspec.yaml'
$pubspecContent = Get-Content -Path $pubspecPath -Raw -Encoding UTF8
$pm = [regex]::Match($pubspecContent, '(?m)^version:\s*([^\s\+]+)')
if (-not $pm.Success) { throw "pubspec.yaml 中未找到 version 字段" }
$pubspecVer = Parse-SemVer $pm.Groups[1].Value
if ($null -eq $pubspecVer) { throw "pubspec.yaml 版本号格式无效：$($pm.Groups[1].Value)" }

# 2. 收集并比较 git 标签
$tags = @()
Push-Location $RepoRoot
try {
    $rawTags = & git tag --list 2>$null
    foreach ($t in $rawTags) {
        if ([string]::IsNullOrWhiteSpace($t)) { continue }
        $tv = Parse-SemVer $t
        if ($null -ne $tv) {
            $tags += [pscustomobject]@{ Name = $t.Trim(); Version = $tv }
        }
    }
} finally {
    Pop-Location
}

$latestTag = $null
foreach ($t in $tags) {
    if ($null -eq $latestTag) {
        $latestTag = $t
        continue
    }
    $cmp = Compare-SemVer $t.Version $latestTag.Version
    # 同一版本号同时存在 1.6.6 与 v1.6.6 时优先使用 v 前缀标签
    if ($cmp -gt 0 -or ($cmp -eq 0 -and $t.Name.StartsWith('v'))) {
        $latestTag = $t
    }
}

$latestTagVer = if ($null -ne $latestTag) { $latestTag.Version } else { @(0, 0, 0) }
$maxVer = $pubspecVer
if ((Compare-SemVer $latestTagVer $maxVer) -gt 0) { $maxVer = $latestTagVer }

$newVer = $null
if ($Bump -eq 'auto') {
    if ((Compare-SemVer $pubspecVer $latestTagVer) -gt 0) {
        # 仓库中已手动提升版本号，直接使用
        $newVer = $pubspecVer
    } else {
        $newVer = Increment-SemVer $maxVer 'patch'
    }
} else {
    $newVer = Increment-SemVer $maxVer $Bump
}

$newVersion = Format-SemVer $newVer
$prevTag = if ($null -ne $latestTag) { $latestTag.Name } else { '' }
$prevVersion = Format-SemVer $latestTagVer

Write-Host "pubspec=$($pubspecVer -join '.') latestTag=$prevTag max=$(Format-SemVer $maxVer) bump=$Bump new=$newVersion"

if ($env:GITHUB_OUTPUT) {
    "version=$newVersion" | Out-File -FilePath $env:GITHUB_OUTPUT -Append -Encoding utf8
    "tag=v$newVersion" | Out-File -FilePath $env:GITHUB_OUTPUT -Append -Encoding utf8
    "previous_tag=$prevTag" | Out-File -FilePath $env:GITHUB_OUTPUT -Append -Encoding utf8
    "previous_version=$prevVersion" | Out-File -FilePath $env:GITHUB_OUTPUT -Append -Encoding utf8
}
