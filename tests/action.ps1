$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$root = Split-Path $PSScriptRoot -Parent
$work = Join-Path ([IO.Path]::GetTempPath()) "setup-hd-test-$([guid]::NewGuid())"
New-Item -ItemType Directory -Path $work | Out-Null
function Assert-True([bool] $Value, [string] $Message) { if (-not $Value) { throw $Message } }
function Assert-Fails([scriptblock] $Body, [string] $Message) {
    $failed = $false
    try { & $Body } catch { $failed = $true }
    Assert-True $failed $Message
}
function Read-Output([string] $Path) {
    $values = @{}
    foreach ($line in Get-Content -LiteralPath $Path) {
        $parts = $line.Split('=', 2)
        if ($parts.Count -eq 2) { $values[$parts[0]] = $parts[1] }
    }
    return $values
}
# Mock transport only: the production resolver, downloader and installer run.
$global:SetupHdTestRelease = [pscustomobject]@{ draft = $false; tag_name = 'v0.0.4'; assets = @() }
$targets = @('x86_64-unknown-linux-gnu', 'aarch64-unknown-linux-gnu', 'x86_64-apple-darwin', 'aarch64-apple-darwin', 'x86_64-pc-windows-msvc')
foreach ($target in $targets) {
    $extension = if ($target -like '*windows*') { 'zip' } else { 'tar.gz' }
    $name = "hd-$target.$extension"
    $global:SetupHdTestRelease.assets += [pscustomobject]@{ name = $name; browser_download_url = "https://example.invalid/$name" }
}
$global:SetupHdTestRelease.assets += [pscustomobject]@{ name = 'SHA256SUMS'; browser_download_url = 'https://example.invalid/SHA256SUMS' }
function Invoke-RestMethod {
    param($Uri, $Headers, $TimeoutSec, $MaximumRetryCount, $RetryIntervalSec)
    $global:SetupHdTestRequest = $Uri
    Assert-True ($TimeoutSec -eq 30) 'release lookup needs a timeout'
    return $global:SetupHdTestRelease
}
$global:SetupHdTestDownloads = 0
function Invoke-WebRequest {
    param($Uri, $OutFile, $TimeoutSec, $MaximumRetryCount, $RetryIntervalSec)
    Assert-True ($TimeoutSec -gt 0) 'asset request needs a timeout'
    $global:SetupHdTestDownloads += 1
    Set-Content -LiteralPath $OutFile -Value $Uri -Encoding utf8
}
try {
    $literal = Join-Path $work 'windows-output'
    Set-Content -LiteralPath $literal -Value 'cache-path=C:\Users\runneradmin\Tool Cache\hd'
    $parsed = Read-Output $literal
    Assert-True ($parsed['cache-path'] -ceq 'C:\Users\runneradmin\Tool Cache\hd') 'output parser changed literal Windows backslashes'
    $env:GITHUB_OUTPUT = Join-Path $work 'output'
    $env:GITHUB_PATH = Join-Path $work 'path'
    $env:RUNNER_TEMP = $work
    $env:RUNNER_TOOL_CACHE = Join-Path $work 'tools'
    $env:HD_INSTALL_NODE = 'false'
    $cases = @(
        @('Linux', 'X64', $targets[0]), @('Linux', 'ARM64', $targets[1]),
        @('macOS', 'X64', $targets[2]), @('macOS', 'ARM64', $targets[3]),
        @('Windows', 'X64', $targets[4])
    )
    foreach ($case in $cases) {
        $env:RUNNER_OS = $case[0]; $env:RUNNER_ARCH = $case[1]
        $env:HD_REQUESTED_VERSION = 'latest'
        Set-Content -LiteralPath $env:GITHUB_OUTPUT -Value ''
        & "$root/scripts/resolve.ps1"
        $output = Read-Output $env:GITHUB_OUTPUT
        Assert-True ($output['target'] -ceq $case[2]) 'wrong native target'
        Assert-True ($output['hd-version'] -ceq 'v0.0.4') 'latest was not resolved to an exact version'
        Assert-True ($global:SetupHdTestRequest -like '*/releases/latest') 'latest lookup listed history'
    }
    $env:HD_REQUESTED_VERSION = 'v0.0.4'
    & "$root/scripts/resolve.ps1"
    Assert-True ($global:SetupHdTestRequest -like '*/releases/tags/v0.0.4') 'exact version lookup changed'
    foreach ($bad in @('nightly', 'v1.2', 'V0.0.4', 'v00.0.4', "v0.0.4`n", 'v1.2.3; exit 1')) {
        $env:HD_REQUESTED_VERSION = $bad
        Assert-Fails { & "$root/scripts/resolve.ps1" } "accepted invalid version $bad"
    }
    $env:HD_REQUESTED_VERSION = 'latest'; $env:HD_INSTALL_NODE = 'maybe'
    Assert-Fails { & "$root/scripts/resolve.ps1" } 'accepted invalid node input'
    $env:HD_INSTALL_NODE = 'false'
    $global:SetupHdTestRelease.draft = $true
    Assert-Fails { & "$root/scripts/resolve.ps1" } 'accepted a draft release'
    $global:SetupHdTestRelease.draft = $false
    $env:RUNNER_OS = 'Windows'; $env:RUNNER_ARCH = 'ARM64'
    Assert-Fails { & "$root/scripts/resolve.ps1" } 'invented an unbuilt target'
    $env:HD_CACHE_PATH = Join-Path $work 'cache'
    $env:HD_ARCHIVE_NAME = 'hd-test.tar.gz'
    $env:HD_ARCHIVE_URL = 'https://example.invalid/archive'
    $env:HD_CHECKSUMS_URL = 'https://example.invalid/sums'
    & "$root/scripts/download.ps1"
    Assert-True ($global:SetupHdTestDownloads -eq 2) 'download should request two assets'
    if (-not $IsWindows) {
        $bundle = Join-Path $work 'bundle'; New-Item -ItemType Directory -Path $bundle | Out-Null
        $binary = Join-Path $bundle 'hd'
        [IO.File]::WriteAllText($binary, "#!/bin/sh`nprintf 'hd 0.0.4\n'`n")
        $mode = [IO.UnixFileMode]::UserRead -bor [IO.UnixFileMode]::UserWrite -bor [IO.UnixFileMode]::UserExecute -bor [IO.UnixFileMode]::GroupRead -bor [IO.UnixFileMode]::OtherRead
        [IO.File]::SetUnixFileMode($binary, $mode)
        Set-Content -LiteralPath (Join-Path $bundle '.node-version') -Value '26.13.1'
        $archive = Join-Path $env:HD_CACHE_PATH $env:HD_ARCHIVE_NAME
        & tar -czf $archive -C $bundle hd .node-version
        Assert-True ($LASTEXITCODE -eq 0) 'test archive creation failed'
        $hash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
        $sums = Join-Path $env:HD_CACHE_PATH 'SHA256SUMS'
        Set-Content -LiteralPath $sums -Value "$hash  $env:HD_ARCHIVE_NAME"
        $env:RUNNER_OS = if ($IsMacOS) { 'macOS' } else { 'Linux' }
        $env:HD_VERSION = 'v0.0.4'
        $env:HD_INSTALL_PATH = Join-Path $work 'install'
        & "$root/scripts/install.ps1"
        Assert-True (Test-Path -LiteralPath (Join-Path $env:HD_INSTALL_PATH 'hd')) 'missing installed binary'
        $installed = Read-Output $env:GITHUB_OUTPUT
        Assert-True ($installed['node-version'] -ceq '26.13.1') 'Node version must come from verified archive metadata'
        # Re-extraction on a cache hit repairs an old extracted executable.
        Set-Content -LiteralPath (Join-Path $env:HD_INSTALL_PATH 'hd') -Value 'stale'
        & "$root/scripts/install.ps1"
        Set-Content -LiteralPath $sums -Value @("$hash  $env:HD_ARCHIVE_NAME", "$hash  $env:HD_ARCHIVE_NAME")
        Assert-Fails { & "$root/scripts/install.ps1" } 'accepted duplicate checksum entries'
        Set-Content -LiteralPath $sums -Value "$hash  $env:HD_ARCHIVE_NAME"
        Add-Content -LiteralPath $archive -Value 'tampered'
        Assert-Fails { & "$root/scripts/install.ps1" } 'accepted an archive with the wrong hash'
    } else {
        # Exercise extraction with Git Bash's GNU tar ahead of System32 on
        # PATH. The marker is deliberately not executable: version checks
        # are covered by the real release acceptance, not a fake Windows hd.
        $bundle = Join-Path $work 'bundle'; New-Item -ItemType Directory -Path $bundle | Out-Null
        Set-Content -LiteralPath (Join-Path $bundle 'hd.exe') -Value 'archive extraction marker'
        Set-Content -LiteralPath (Join-Path $bundle '.node-version') -Value '26.13.1'
        $env:HD_ARCHIVE_NAME = 'hd-test.zip'
        $archive = Join-Path $env:HD_CACHE_PATH $env:HD_ARCHIVE_NAME
        & (Join-Path $env:SystemRoot 'System32/tar.exe') -a -cf $archive -C $bundle hd.exe .node-version
        Assert-True ($LASTEXITCODE -eq 0) 'test ZIP creation failed'
        $hash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
        Set-Content -LiteralPath (Join-Path $env:HD_CACHE_PATH 'SHA256SUMS') -Value "$hash  $env:HD_ARCHIVE_NAME"
        $env:RUNNER_OS = 'Windows'; $env:HD_VERSION = 'v0.0.4'
        $env:HD_INSTALL_PATH = Join-Path $work 'install'
        $savedPath = $env:PATH
        try {
            $gitTar = Join-Path $env:ProgramFiles 'Git/usr/bin'
            Assert-True (Test-Path -LiteralPath (Join-Path $gitTar 'tar.exe')) 'Git Bash tar is needed for the PATH regression'
            $env:PATH = "$gitTar;$savedPath"
            Assert-Fails { & "$root/scripts/install.ps1" } 'the extraction marker must not pass as an executable'
            Assert-True ((Get-Content -LiteralPath (Join-Path $env:HD_INSTALL_PATH 'hd.exe') -Raw).Trim() -eq 'archive extraction marker') 'native tar did not extract the Windows ZIP'
            Assert-True (Test-Path -LiteralPath (Join-Path $env:HD_INSTALL_PATH '.node-version')) 'native tar omitted release metadata'
        } finally { $env:PATH = $savedPath }
    }
    Write-Host 'setup-hd resolver, download and verification tests passed'
} finally { Remove-Item -LiteralPath $work -Recurse -Force }
