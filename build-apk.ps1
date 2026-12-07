# Builds the APK that talks to this PC over Tailscale. Run it on the PC that runs the call server.
$ErrorActionPreference = "Stop"

$ts = (Get-Command tailscale -ErrorAction SilentlyContinue).Source
if (-not $ts) { $ts = "C:\Program Files\Tailscale\tailscale.exe" }
if (-not (Test-Path $ts)) { throw "Tailscale is not installed." }
$ip = (& $ts ip -4 2>$null | Select-Object -First 1)
if (-not $ip) { throw "Tailscale has no IPv4 address: open the Tailscale tray icon and sign in." }

Set-Location $PSScriptRoot
flutter build apk --debug -t lib/main_dev.dart --dart-define=CALL_SERVER="http://${ip}:8099"
if ($LASTEXITCODE -ne 0) { throw "flutter build failed" }
Write-Host ""
Write-Host "APK : $PSScriptRoot\build\app\outputs\flutter-apk\app-debug.apk"
Write-Host "It connects to http://${ip}:8099"
