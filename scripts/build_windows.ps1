param(
    [switch]$RunTests,
    [switch]$BuildInstaller
)

$ErrorActionPreference = "Stop"

$RootDir = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$WinDir = Join-Path $RootDir "platforms\windows"
$BuildRoot = Join-Path $RootDir "build\windows"
$DistDir = Join-Path $BuildRoot "dist"
$DictSrc = Join-Path $RootDir "data\compiled\system.zdict"
$AppVersion = if ($env:ZHUO_VERSION) { $env:ZHUO_VERSION } else { "0.2.1" }

if (-not (Test-Path $DictSrc)) {
    throw "Missing $DictSrc. Build system.zdict first with zhuo-cli build-dict."
}

python "$RootDir\scripts\generate_windows_assets.py" "$WinDir\resources\zhuo.ico"

$env:RUSTFLAGS = "-C target-feature=+crt-static"

Write-Host "[windows] Building Rust x86_64-pc-windows-msvc (zhuo-ffi + zhuo-cli)..."
cargo build --release --target x86_64-pc-windows-msvc -p zhuo-ffi -p zhuo-cli

Write-Host "[windows] Building x64 zhuo_tip64.dll, ZhuoBroker.exe, ZhuoWinTests.exe..."
cmake -S $WinDir -B "$BuildRoot\x64" -A x64 `
    -DZHUO_WIN_ARCH=x64 `
    -DZHUO_APP_VERSION="$AppVersion" `
    -DZHUO_BUILD_TIP=ON `
    -DZHUO_BUILD_BROKER=ON `
    -DZHUO_FFI_LIB="$RootDir\target\x86_64-pc-windows-msvc\release\zhuo_ffi.lib"
cmake --build "$BuildRoot\x64" --config Release

Write-Host "[windows] Building x86 WoW64 zhuo_tip32.dll..."
cmake -S $WinDir -B "$BuildRoot\x86" -A Win32 `
    -DZHUO_WIN_ARCH=x86 `
    -DZHUO_APP_VERSION="$AppVersion" `
    -DZHUO_BUILD_TIP=ON `
    -DZHUO_BUILD_BROKER=OFF
cmake --build "$BuildRoot\x86" --config Release

if ($RunTests) {
    Write-Host "[windows] Running ZhuoWinTests.exe..."
    & "$BuildRoot\x64\Release\ZhuoWinTests.exe" --dict $DictSrc
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

New-Item -ItemType Directory -Force -Path $DistDir | Out-Null
Copy-Item "$BuildRoot\x64\Release\ZhuoBroker.exe" $DistDir -Force
Copy-Item "$BuildRoot\x64\Release\zhuo_tip64.dll" $DistDir -Force
Copy-Item "$BuildRoot\x64\Release\ZhuoWinTests.exe" $DistDir -Force
Copy-Item "$BuildRoot\x86\Release\zhuo_tip32.dll" $DistDir -Force
Copy-Item "$RootDir\target\x86_64-pc-windows-msvc\release\zhuo-cli.exe" $DistDir -Force
Copy-Item $DictSrc "$DistDir\system.zdict" -Force

if ($BuildInstaller) {
    Write-Host "[windows] Building NSIS installer..."
    makensis "/INPUTCHARSET" "UTF8" "/DAPP_VERSION=$AppVersion" "/DDIST_DIR=$DistDir" "/DOUT_FILE=$DistDir\ZhuoInputSetup-x64.exe" "$WinDir\installer\ZhuoInput.nsi"
    if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

Write-Host "[windows] DONE: $DistDir"
