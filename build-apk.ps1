# Builds the APK. With -Server it talks to the cloud server; without it, to this PC over Tailscale.
# -Install also puts it on every phone plugged in by USB.
param([switch]$Install, [ValidatePattern('^https://[A-Za-z0-9.-]+$')][string]$Server)
$ErrorActionPreference = "Stop"

if ($Server) {
  $url = $Server
  $name = "call-cloud.apk"
} else {
  $ts = (Get-Command tailscale -ErrorAction SilentlyContinue).Source
  if (-not $ts) { $ts = "C:\Program Files\Tailscale\tailscale.exe" }
  if (-not (Test-Path $ts)) { throw "Tailscale is not installed." }
  $ip = (& $ts ip -4 2>$null | Select-Object -First 1)
  if (-not $ip) { throw "Tailscale has no IPv4 address: open the Tailscale tray icon and sign in." }
  $url = "http://${ip}:8099"
  $name = "call-tailnet.apk"
}

Set-Location $PSScriptRoot
flutter build apk --debug -t lib/main_dev.dart --dart-define=CALL_SERVER="$url"
if ($LASTEXITCODE -ne 0) { throw "flutter build failed" }

# Copied out of build\, where the next Run in Android Studio writes an APK with another server address.
New-Item -ItemType Directory -Force "$PSScriptRoot\dist" | Out-Null
$apk = "$PSScriptRoot\dist\$name"
Copy-Item "$PSScriptRoot\build\app\outputs\flutter-apk\app-debug.apk" $apk -Force

Add-Type -AssemblyName System.IO.Compression.FileSystem
$zip = [IO.Compression.ZipFile]::OpenRead($apk)
try {
  $code = New-Object IO.MemoryStream
  $zip.GetEntry("assets/flutter_assets/kernel_blob.bin").Open().CopyTo($code)
  $found = [Text.Encoding]::GetEncoding(28591).GetString($code.ToArray()).Contains($url)
} finally { $zip.Dispose() }
if (-not $found) { Remove-Item $apk; throw "The built APK does not contain $url. Stop any run in Android Studio and try again." }

Write-Host ""
Write-Host "APK : $apk"
Write-Host "It connects to $url"

if ($Install) {
  $devices = adb devices | Select-Object -Skip 1 | Where-Object { $_ -match '\sdevice$' } | ForEach-Object { ($_ -split '\s+')[0] }
  if (-not $devices) { throw "No phone on USB." }
  foreach ($d in $devices) {
    $model = adb -s $d shell getprop ro.product.model
    Write-Host "installing on $model (accept the prompt on the phone if it asks)"
    adb -s $d install -r $apk
    if ($LASTEXITCODE -ne 0) { throw "install failed on $model" }
  }
}
