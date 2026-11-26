param(
    [switch]$Uninstall,
    [string]$InstallDir = "$env:LOCALAPPDATA\ZhuoInput\App"
)

$ErrorActionPreference = "Stop"

$RootDir = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$DistDir = Join-Path $RootDir "build\windows\dist"

if ($Uninstall) {
    $BrokerExe = Join-Path $InstallDir "ZhuoBroker.exe"
    if (Test-Path $BrokerExe) {
        & $BrokerExe --shutdown | Out-Null
        Start-Sleep -Milliseconds 300
    }
    $Tip64 = Join-Path $InstallDir "zhuo_tip64.dll"
    $Tip32 = Join-Path $InstallDir "zhuo_tip32.dll"
    if (Test-Path $Tip32) {
        $WowReg = "$env:WINDIR\SysWOW64\regsvr32.exe"
        if (Test-Path $WowReg) { & $WowReg /u /s $Tip32 }
    }
    if (Test-Path $Tip64) {
        & "$env:WINDIR\System32\regsvr32.exe" /u /s $Tip64
    }
    Remove-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run" -Name "ZhuoInputBroker" -ErrorAction SilentlyContinue
    Write-Host "[install] Unregistered ZhuoInput from $InstallDir"
    exit 0
}

if (-not (Test-Path (Join-Path $DistDir "ZhuoBroker.exe"))) {
    throw "Missing build output under $DistDir. Run scripts\build_windows.ps1 first."
}

New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
$ExistingBroker = Join-Path $InstallDir "ZhuoBroker.exe"
if (Test-Path $ExistingBroker) {
    & $ExistingBroker --shutdown | Out-Null
    Start-Sleep -Milliseconds 300
}

Copy-Item "$DistDir\ZhuoBroker.exe" $InstallDir -Force
Copy-Item "$DistDir\zhuo_tip64.dll" $InstallDir -Force
if (Test-Path "$DistDir\zhuo_tip32.dll") {
    Copy-Item "$DistDir\zhuo_tip32.dll" $InstallDir -Force
}
Copy-Item "$DistDir\zhuo-cli.exe" $InstallDir -Force
Copy-Item "$DistDir\system.zdict" $InstallDir -Force

& "$env:WINDIR\System32\regsvr32.exe" /s (Join-Path $InstallDir "zhuo_tip64.dll")
$Tip32Dst = Join-Path $InstallDir "zhuo_tip32.dll"
if ((Test-Path $Tip32Dst) -and (Test-Path "$env:WINDIR\SysWOW64\regsvr32.exe")) {
    & "$env:WINDIR\SysWOW64\regsvr32.exe" /s $Tip32Dst
}

Set-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run" -Name "ZhuoInputBroker" -Value "`"$InstallDir\ZhuoBroker.exe`" --daemon"
Start-Process -FilePath (Join-Path $InstallDir "ZhuoBroker.exe") -ArgumentList "--daemon"

Write-Host "[install] Installed and registered ZhuoInput in $InstallDir"
