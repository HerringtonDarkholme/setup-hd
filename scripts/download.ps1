$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
New-Item -ItemType Directory -Force -Path $env:HD_CACHE_PATH | Out-Null
# Cost: exactly two requested assets, only on an exact-key cache miss.
Invoke-WebRequest -Uri $env:HD_ARCHIVE_URL -OutFile (Join-Path $env:HD_CACHE_PATH $env:HD_ARCHIVE_NAME) -TimeoutSec 120 -MaximumRetryCount 3 -RetryIntervalSec 2
Invoke-WebRequest -Uri $env:HD_CHECKSUMS_URL -OutFile (Join-Path $env:HD_CACHE_PATH 'SHA256SUMS') -TimeoutSec 30 -MaximumRetryCount 3 -RetryIntervalSec 2
