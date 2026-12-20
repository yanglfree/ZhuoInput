param(
    [switch]$Uninstall,
    [string]$InstallDir = "$env:ProgramFiles\ZhuoInput"
)

$ErrorActionPreference = "Stop"

$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator
)
if (-not $IsAdmin) {
    throw "Windows TSF registration requires Administrator privileges. Run this script in an elevated PowerShell or run ZhuoInputSetup-x64.exe."
}

$RootDir = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$DistDir = Join-Path $RootDir "build\windows\dist"

function Invoke-RegSvr([string]$RegSvrExe, [string[]]$RegArgs) {
    $proc = Start-Process -FilePath $RegSvrExe -ArgumentList $RegArgs -Wait -PassThru -NoNewWindow
    if ($proc.ExitCode -ne 0) {
        throw "regsvr32 failed ($RegSvrExe $($RegArgs -join ' ')) with exit code $($proc.ExitCode)"
    }
}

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
        if (Test-Path $WowReg) { Invoke-RegSvr $WowReg @("/u", "/s", "`"$Tip32`"") }
    }
    if (Test-Path $Tip64) {
        Invoke-RegSvr "$env:WINDIR\System32\regsvr32.exe" @("/u", "/s", "`"$Tip64`"")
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

& "$env:WINDIR\System32\icacls.exe" "$InstallDir" /grant "*S-1-15-2-1:(OI)(CI)(RX)" /grant "*S-1-15-2-2:(OI)(CI)(RX)" | Out-Null
& (Join-Path $InstallDir "ZhuoBroker.exe") --grant-update-acl "$InstallDir" | Out-Null

Invoke-RegSvr "$env:WINDIR\System32\regsvr32.exe" @("/s", "`"$(Join-Path $InstallDir 'zhuo_tip64.dll')`"")
$Tip32Dst = Join-Path $InstallDir "zhuo_tip32.dll"
if ((Test-Path $Tip32Dst) -and (Test-Path "$env:WINDIR\SysWOW64\regsvr32.exe")) {
    Invoke-RegSvr "$env:WINDIR\SysWOW64\regsvr32.exe" @("/s", "`"$Tip32Dst`"")
}

Set-ItemProperty -Path "HKCU:\Software\Microsoft\Windows\CurrentVersion\Run" -Name "ZhuoInputBroker" -Value "`"$InstallDir\ZhuoBroker.exe`" --daemon"
Start-Process -FilePath (Join-Path $InstallDir "ZhuoBroker.exe") -ArgumentList "--launch-unelevated", "--activate-ime"

Write-Host "[install] Installed and registered ZhuoInput in $InstallDir"
