# Run from the repository root after selecting the Android SDK, NDK, Go and cache.
$ErrorActionPreference = "Stop"
$cache = $env:VYNBOX_CACHE
if (-not $cache) { $cache = "D:\tmp\islet-build-1218" }
$env:VYNBOX_CACHE = $cache
$env:GOOS = "android"
$env:GOARCH = "arm64"
$env:CGO_ENABLED = "1"
$env:CC = Join-Path $env:ANDROID_NDK_HOME "toolchains\llvm\prebuilt\windows-x86_64\bin\aarch64-linux-android24-clang.cmd"
$target = Join-Path $cache "android-phase4"
$env:GOMODCACHE = Join-Path $cache "gomodcache"
$env:GOCACHE = Join-Path $cache "gocache"
$env:GOPATH = Join-Path $cache "gopath"
$env:TEMP = $env:TMP = $cache
if (!(Test-Path -LiteralPath $env:CC)) { throw "Android NDK 28.2.13676358 required" }
Push-Location core
try {
    go build -trimpath '-tags=no_easytier,no_tailscale,no_zerotier,no_fake_tcp,with_low_memory' -buildmode=c-shared -ldflags '-s -w -X github.com/metacubex/mihomo/constant.Version=v1.19.35 -extldflags=-Wl,-z,max-page-size=16384' -o "$target\libmeta.so" .
    if ($LASTEXITCODE -ne 0) { throw "Android frontend build failed" }
} finally {
    Pop-Location
}
python3.12 -B -X utf8 tools/android_cores.py stage
if ($LASTEXITCODE -ne 0) { throw "Android native verification failed" }
