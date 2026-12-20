# ============================================================
# EasyTier Relay Node One-Click Setup (Windows)
# ------------------------------------------------------------
# Purpose:
#   Run an EasyTier relay on a Windows machine (your PC or a
#   Windows VPS). All PCL "Link" players who fill the SAME
#   custom node will be joined into one virtual LAN.
#
# Usage (run PowerShell as Administrator):
#   Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass
#   .\easytier-relay-setup.ps1
#
#   Optional parameters:
#     -Version  "2.6.4"      (EasyTier version)
#     -Port     11010        (listen port, TCP + UDP)
#     -InstallDir  "C:\Program Files\EasyTier"
#
# After deploy, in PCL: Link -> Settings -> Custom Node, every
# player (host & guests) fills:
#     tcp://<this machine's public IP or LAN IP>:11010
# ============================================================

param(
  [string]$Version    = "2.6.4",
  [int]   $Port       = 11010,
  [string]$InstallDir = "$env:ProgramFiles\EasyTier"
)

$ErrorActionPreference = "Stop"

Write-Host "==> Detecting CPU architecture"
$arch = $env:PROCESSOR_ARCHITECTURE
if ($env:PROCESSOR_ARCHITEW6432) { $arch = $env:PROCESSOR_ARCHITEW6432 }
switch ($arch) {
  "AMD64" { $ET_ARCH = "x86_64" }
  "X86"   { $ET_ARCH = "i686" }
  "ARM64" { $ET_ARCH = "arm64" }
  default { Write-Error "Unsupported architecture: $arch"; exit 1 }
}
Write-Host "    Architecture: $ET_ARCH"

# Admin check (needed for firewall rule + startup task)
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
  Write-Warning "Not running as Administrator. Firewall rule and auto-start will be SKIPPED."
  Write-Warning "Re-run this script from an elevated PowerShell to install them."
}

# ------------------------------------------------------------
# Download helper: tries Invoke-WebRequest first, then curl.exe
# (built into Windows 10/11 / Server 2019+). After a download
# it VERIFIES the file is a real zip ("PK" magic + >= 1 MB) --
# mirrors like ghproxy sometimes return an HTML error page
# instead of the archive, which would otherwise break
# Expand-Archive with "cannot find central directory".
# ------------------------------------------------------------
function Test-IsValidZip($path) {
  if (-not (Test-Path $path)) { return $false }
  $item = Get-Item $path
  if ($item.Length -lt 1MB) { return $false }            # a real ET zip is ~30 MB
  $sig = [System.IO.File]::ReadAllBytes($path)[0..1]
  return ($sig[0] -eq 0x50 -and $sig[1] -eq 0x4B)        # "PK"
}

function Get-FileFromUrl($url, $outFile) {
  try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest -Uri $url -OutFile $outFile -ErrorAction Stop -TimeoutSec 180
    if (Test-Path $outFile) { return $true }
  } catch { }
  # Fallback to curl.exe
  try {
    & curl.exe -L -s -S -o $outFile $url
    if ($LASTEXITCODE -eq 0 -and (Test-Path $outFile)) { return $true }
  } catch { }
  return $false
}

Write-Host "==> Downloading EasyTier v$Version (windows-$ET_ARCH)"
$base = "https://github.com/EasyTier/EasyTier/releases/download/v$Version/easytier-windows-$ET_ARCH-v$Version.zip"
$candidates = @(
  "https://ghproxy.net/$base",
  "https://ghproxy.com/$base",
  "https://mirror.ghproxy.com/$base",
  "https://github.moeyy.xyz/$base",
  $base
)

$tmp   = Join-Path $env:TEMP ("easytier-" + [guid]::NewGuid().ToString("N"))
$zip   = Join-Path $tmp "et.zip"
New-Item -ItemType Directory -Path $tmp -Force | Out-Null

$downloaded = $false
foreach ($url in $candidates) {
  Write-Host "    Trying: $url"
  if (Test-Path $zip) { Remove-Item $zip -Force }
  if (Get-FileFromUrl $url $zip) {
    if (Test-IsValidZip $zip) {
      $downloaded = $true
      Write-Host ("    OK ({0} MB)." -f [math]::Round((Get-Item $zip).Length / 1MB, 1))
      break
    } else {
      Write-Host "    Downloaded file is NOT a valid zip (mirror likely returned an error page). Trying next source..."
    }
  } else {
    Write-Host "    Download failed."
  }
}
if (-not $downloaded) {
  Write-Error "All download sources failed. Check your network, or manually download '$base' and re-run this script."
  Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
  exit 1
}

Write-Host "==> Extracting to $InstallDir"
New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
Expand-Archive -Path $zip -DestinationPath $tmp -Force
$core = Get-ChildItem -Path $tmp -Recurse -Filter "easytier-core.exe" | Select-Object -First 1
if (-not $core) {
  Write-Error "easytier-core.exe not found in the archive."
  Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
  exit 1
}
# Copy the whole extracted folder contents (exes + dlls) into InstallDir
Copy-Item -Path (Join-Path $core.DirectoryName "*") -Destination $InstallDir -Recurse -Force
$exe = Join-Path $InstallDir "easytier-core.exe"
Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
Write-Host "    Installed: $exe"

# Build the relay command (listen on TCP + UDP on all interfaces)
$relayArgs = "--listeners tcp://0.0.0.0:$Port --listeners udp://0.0.0.0:$Port"

if ($isAdmin) {
  Write-Host "==> Opening firewall port $Port (TCP + UDP)"
  try {
    New-NetFirewallRule -DisplayName "EasyTier Relay TCP" -Direction Inbound -Protocol TCP -LocalPort $Port -Action Allow -ErrorAction Stop | Out-Null
  } catch {
    netsh advfirewall firewall add rule name="EasyTier Relay TCP" dir=in action=allow protocol=TCP localport=$Port | Out-Null
  }
  try {
    New-NetFirewallRule -DisplayName "EasyTier Relay UDP" -Direction Inbound -Protocol UDP -LocalPort $Port -Action Allow -ErrorAction Stop | Out-Null
  } catch {
    netsh advfirewall firewall add rule name="EasyTier Relay UDP" dir=in action=allow protocol=UDP localport=$Port | Out-Null
  }

  Write-Host "==> Creating startup task (auto-start at boot, runs as SYSTEM)"
  $tr = "`"$exe`" $relayArgs"
  & schtasks /create /tn "EasyTierRelay" /tr $tr /sc onstart /ru SYSTEM /f | Out-Null
  & schtasks /run   /tn "EasyTierRelay" | Out-Null
  Write-Host "    Task created and started."
} else {
  Write-Host "==> Skipped auto-start (not admin). To run manually:"
  Write-Host "    $exe $relayArgs"
}

Write-Host ""
Write-Host "Deploy complete!"
Write-Host "In PCL: Link -> Settings -> Custom Node, every player fills:"
Write-Host "    tcp://<this machine's public/LAN IP>:$Port"
Write-Host "(Host creates a room and shares the invite code; guests join to form a virtual LAN.)"
