$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
$archive = Join-Path $env:HD_CACHE_PATH $env:HD_ARCHIVE_NAME
$sums = Join-Path $env:HD_CACHE_PATH 'SHA256SUMS'
$escaped = [regex]::Escape($env:HD_ARCHIVE_NAME)
$entries = @(Get-Content -LiteralPath $sums | Where-Object { $_ -cmatch "^([0-9a-fA-F]{64})  $escaped$" })
if ($entries.Count -ne 1) { throw "SHA256SUMS must name $env:HD_ARCHIVE_NAME exactly once" }
$expected = $entries[0].Substring(0, 64)
# Cost: one streamed archive hash on hits and misses; extract from verified
# bytes on every install rather than trusting an old extracted executable.
$actual = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash
if ($actual -ne $expected) { throw "SHA-256 mismatch for $env:HD_ARCHIVE_NAME" }
New-Item -ItemType Directory -Force -Path $env:HD_INSTALL_PATH | Out-Null
$tar = if ($IsWindows) { Join-Path $env:SystemRoot 'System32/tar.exe' } else { 'tar' }
$start = [System.Diagnostics.ProcessStartInfo]::new($tar)
$start.UseShellExecute = $false
foreach ($argument in @('-xf', $archive, '-C', $env:HD_INSTALL_PATH)) { $start.ArgumentList.Add($argument) }
$process = [System.Diagnostics.Process]::Start($start)
try {
    if (-not $process.WaitForExit(30000)) { $process.Kill($true); throw 'Archive extraction exceeded 30 seconds' }
    if ($process.ExitCode -ne 0) { throw 'Archive extraction failed' }
} finally { $process.Dispose() }
$binary = if ($env:RUNNER_OS -eq 'Windows') { 'hd.exe' } else { 'hd' }
$executable = Join-Path $env:HD_INSTALL_PATH $binary
if (-not (Test-Path -LiteralPath $executable -PathType Leaf)) { throw 'Archive has no hd executable' }
$nodeFile = Join-Path $env:HD_INSTALL_PATH '.node-version'
if (-not (Test-Path -LiteralPath $nodeFile -PathType Leaf)) { throw 'Archive has no .node-version' }
$nodeVersion = (Get-Content -LiteralPath $nodeFile -Raw).Trim()
if ($nodeVersion -notmatch '^\d+\.\d+\.\d+$') { throw 'Archive has an invalid .node-version' }
$start = [System.Diagnostics.ProcessStartInfo]::new($executable)
$start.UseShellExecute = $false
$start.ArgumentList.Add('--version')
$start.RedirectStandardOutput = $true
$start.RedirectStandardError = $true
$process = [System.Diagnostics.Process]::Start($start)
try {
    $out = $process.StandardOutput.ReadToEndAsync()
    $err = $process.StandardError.ReadToEndAsync()
    if (-not $process.WaitForExit(30000)) { $process.Kill($true); throw 'hd --version exceeded 30 seconds' }
    $reported = $out.GetAwaiter().GetResult().Trim()
    $errors = $err.GetAwaiter().GetResult()
    if ($process.ExitCode -ne 0 -or $reported -cne "hd $($env:HD_VERSION.Substring(1))") { throw "Installed binary version mismatch: $errors" }
} finally { $process.Dispose() }
"node-version=$nodeVersion" | Add-Content -LiteralPath $env:GITHUB_OUTPUT -Encoding utf8
$env:HD_INSTALL_PATH | Add-Content -LiteralPath $env:GITHUB_PATH -Encoding utf8
Write-Host "Installed $reported from a verified archive"
