$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$version = $env:HD_REQUESTED_VERSION
if ($version.Trim() -cne $version) { throw 'version must have no surrounding whitespace' }
if ($version -ne 'latest' -and $version -cnotmatch '^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$') {
    throw 'version must be latest or an exact vX.Y.Z release tag'
}
if ($env:HD_INSTALL_NODE -notin @('true', 'false')) {
    throw 'node must be true or false'
}
$target = switch ("$env:RUNNER_OS/$env:RUNNER_ARCH") {
    'Linux/X64' { 'x86_64-unknown-linux-gnu' }
    'Linux/ARM64' { 'aarch64-unknown-linux-gnu' }
    'macOS/X64' { 'x86_64-apple-darwin' }
    'macOS/ARM64' { 'aarch64-apple-darwin' }
    'Windows/X64' { 'x86_64-pc-windows-msvc' }
    default { throw "No prebuilt hd target for $env:RUNNER_OS/$env:RUNNER_ARCH" }
}
$headers = @{ Accept = 'application/vnd.github+json'; 'User-Agent' = 'setup-hd'; 'X-GitHub-Api-Version' = '2022-11-28' }
if ($env:GH_TOKEN) { $headers.Authorization = "Bearer $env:GH_TOKEN" }
$endpoint = if ($version -eq 'latest') { 'latest' } else { "tags/$version" }
# Cost: one exact release lookup, independent of release history or cache size.
$release = Invoke-RestMethod -Uri "https://api.github.com/repos/HerringtonDarkholme/hd-lang/releases/$endpoint" -Headers $headers -TimeoutSec 30 -MaximumRetryCount 3 -RetryIntervalSec 2
if ($release.draft -or $release.tag_name -cnotmatch '^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$') {
    throw 'The resolved release is not a published vX.Y.Z release'
}
if ($version -ne 'latest' -and $release.tag_name -cne $version) { throw 'Release tag mismatch' }
$version = $release.tag_name
$extension = if ($env:RUNNER_OS -eq 'Windows') { 'zip' } else { 'tar.gz' }
$name = "hd-$target.$extension"
$archive = @($release.assets | Where-Object name -CEQ $name)
$sums = @($release.assets | Where-Object name -CEQ 'SHA256SUMS')
if ($archive.Count -ne 1 -or $sums.Count -ne 1) { throw "Release $version needs $name and SHA256SUMS" }
$cache = Join-Path $env:RUNNER_TOOL_CACHE "hd-archives/$version/$target"
$install = Join-Path $env:RUNNER_TEMP "setup-hd/$version/$target"
@(
    "hd-version=$version"
    "target=$target"
    "archive-name=$name"
    "archive-url=$($archive[0].browser_download_url)"
    "checksums-url=$($sums[0].browser_download_url)"
    "cache-path=$cache"
    "install-path=$install"
) | Add-Content -LiteralPath $env:GITHUB_OUTPUT -Encoding utf8
Write-Host "Resolved hd $version for $target"
