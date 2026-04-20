<#
.SYNOPSIS
    Set up OpenSSH Server on Windows for remote access over Tailscale.

.DESCRIPTION
    Walks through 7 steps with a pause for confirmation between each:
      1. Verify Tailscale is running and capture the hostname.
      2. Install OpenSSH Server if missing.
      3. Start sshd and set it to auto-start.
      4. Ensure an inbound firewall rule on TCP/22 exists.
      5. Set PowerShell as the default SSH shell.
      6. Enable Tailscale SSH (`tailscale up --ssh`) - may open a browser.
      7. Print the SSH command to use from the Mac and a test suggestion.

    Must be run in an elevated PowerShell session. Stops on any error.

.NOTES
    Launch with:
        Right-click PowerShell -> "Run as Administrator"
        Set-ExecutionPolicy -Scope Process Bypass -Force
        .\setup-windows-ssh.ps1
#>

$ErrorActionPreference = 'Stop'

function Write-Header {
    param([string]$Title)
    Write-Host ""
    Write-Host ("=" * 70) -ForegroundColor Cyan
    Write-Host $Title -ForegroundColor Cyan
    Write-Host ("=" * 70) -ForegroundColor Cyan
}

function Write-Ok   { param($m) Write-Host "[ OK ] $m"   -ForegroundColor Green }
function Write-Info { param($m) Write-Host "[INFO] $m"   -ForegroundColor Gray  }
function Write-Warn { param($m) Write-Host "[WARN] $m"   -ForegroundColor Yellow }
function Write-Err  { param($m) Write-Host "[FAIL] $m"   -ForegroundColor Red   }

function Confirm-Continue {
    param([string]$Prompt = "Press Enter to continue to the next step, or Ctrl+C to abort")
    Write-Host ""
    Read-Host $Prompt | Out-Null
}

function Stop-WithError {
    param([string]$Message)
    Write-Host ""
    Write-Err $Message
    Write-Err "Stopping. Fix the issue above and re-run the script."
    exit 1
}

# ---------------------------------------------------------------------------
# Step 0: Must be elevated
# ---------------------------------------------------------------------------
Write-Header "Preflight: Administrator check"

$currentId   = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal   = [Security.Principal.WindowsPrincipal]::new($currentId)
$isAdmin     = $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not $isAdmin) {
    Write-Err "This script is NOT running as Administrator."
    Write-Err "Close this window, right-click PowerShell, choose 'Run as Administrator', and re-run."
    exit 1
}
Write-Ok "Running elevated."

# ---------------------------------------------------------------------------
# Step 1: Verify Tailscale
# ---------------------------------------------------------------------------
Write-Header "Step 1/7: Verify Tailscale is running"

try {
    $tsCmd = Get-Command tailscale -ErrorAction Stop
    Write-Info "Found tailscale at: $($tsCmd.Source)"
} catch {
    Stop-WithError "tailscale.exe not found on PATH. Install Tailscale first or open a new shell."
}

Write-Info "Running: tailscale status"
& tailscale status
if ($LASTEXITCODE -ne 0) {
    Stop-WithError "tailscale status exited with code $LASTEXITCODE. Is Tailscale signed in?"
}

try {
    $tsJson = & tailscale status --json | ConvertFrom-Json
} catch {
    Stop-WithError "Could not parse 'tailscale status --json' output: $_"
}

$tsHostShort = $tsJson.Self.HostName
$tsHostDns   = $tsJson.Self.DNSName
if ($tsHostDns) { $tsHostDns = $tsHostDns.TrimEnd('.') }
$tsIP        = $tsJson.Self.TailscaleIPs | Select-Object -First 1

if (-not $tsHostShort -or -not $tsIP) {
    Stop-WithError "Could not determine this machine's Tailscale hostname / IP from status JSON."
}

Write-Ok "Tailscale hostname : $tsHostShort"
if ($tsHostDns) { Write-Ok "Tailscale FQDN     : $tsHostDns" }
Write-Ok "Tailscale IP       : $tsIP"

Confirm-Continue

# ---------------------------------------------------------------------------
# Step 2: Install OpenSSH Server
# ---------------------------------------------------------------------------
Write-Header "Step 2/7: Install OpenSSH Server"

$sshCap = Get-WindowsCapability -Online -Name 'OpenSSH.Server*'
$sshCap | Format-Table Name, State -AutoSize | Out-String | Write-Host

if ($sshCap.State -eq 'Installed') {
    Write-Ok "OpenSSH Server is already installed."
} else {
    Write-Info "Installing OpenSSH.Server~~~~0.0.1.0 ..."
    $result = Add-WindowsCapability -Online -Name 'OpenSSH.Server~~~~0.0.1.0'
    $result | Format-List | Out-String | Write-Host
    if ($result.RestartNeeded) {
        Write-Warn "Install reports RestartNeeded=True. SSH may still work without reboot, but reboot if it misbehaves."
    }
    Write-Ok "OpenSSH Server installed."
}

Confirm-Continue

# ---------------------------------------------------------------------------
# Step 3: Start sshd and set to auto-start
# ---------------------------------------------------------------------------
Write-Header "Step 3/7: Start sshd and set StartupType=Automatic"

try {
    Start-Service sshd
    Write-Ok "Start-Service sshd: ok"
} catch {
    Stop-WithError "Failed to start sshd: $_"
}

try {
    Set-Service -Name sshd -StartupType 'Automatic'
    Write-Ok "Set-Service sshd -StartupType Automatic: ok"
} catch {
    Stop-WithError "Failed to set sshd startup type: $_"
}

$svc = Get-Service sshd
Write-Info ("sshd status: {0}, starttype: {1}" -f $svc.Status, $svc.StartType)
if ($svc.Status -ne 'Running') {
    Stop-WithError "sshd is not Running after Start-Service. Check the Event Log."
}
Write-Ok "sshd is Running."

Confirm-Continue

# ---------------------------------------------------------------------------
# Step 4: Firewall rule for TCP/22
# ---------------------------------------------------------------------------
Write-Header "Step 4/7: Verify inbound firewall rule for TCP/22"

$existingRules = Get-NetFirewallRule -Name '*ssh*' -ErrorAction SilentlyContinue
if ($existingRules) {
    Write-Info "Existing *ssh* firewall rules:"
    $existingRules | Format-Table Name, DisplayName, Enabled, Direction, Action -AutoSize | Out-String | Write-Host
} else {
    Write-Info "No *ssh* firewall rules found."
}

# Look specifically for an enabled inbound TCP/22 rule
$hasInbound22 = $false
foreach ($r in $existingRules) {
    if ($r.Direction -ne 'Inbound' -or $r.Action -ne 'Allow' -or -not $r.Enabled) { continue }
    $portFilter = $r | Get-NetFirewallPortFilter -ErrorAction SilentlyContinue
    if ($portFilter -and $portFilter.Protocol -eq 'TCP' -and ($portFilter.LocalPort -contains '22' -or $portFilter.LocalPort -eq '22')) {
        $hasInbound22 = $true
        Write-Ok "Found enabled inbound TCP/22 rule: $($r.Name)"
        break
    }
}

if (-not $hasInbound22) {
    Write-Info "Creating firewall rule 'sshd' for inbound TCP/22 ..."
    New-NetFirewallRule `
        -Name sshd `
        -DisplayName 'OpenSSH Server (sshd)' `
        -Enabled True `
        -Direction Inbound `
        -Protocol TCP `
        -Action Allow `
        -LocalPort 22 | Out-Null
    Write-Ok "Firewall rule 'sshd' created."
}

Confirm-Continue

# ---------------------------------------------------------------------------
# Step 5: Default SSH shell = PowerShell
# ---------------------------------------------------------------------------
Write-Header "Step 5/7: Set PowerShell as the default SSH shell"

$regPath = 'HKLM:\SOFTWARE\OpenSSH'
$psPath  = 'C:\Windows\System32\WindowsPowerShell\v1.0\powershell.exe'

if (-not (Test-Path $psPath)) {
    Stop-WithError "PowerShell not found at $psPath. This is unexpected on a normal Windows install."
}

if (-not (Test-Path $regPath)) {
    Write-Info "Registry key $regPath missing - creating it."
    New-Item -Path $regPath -Force | Out-Null
}

New-ItemProperty -Path $regPath -Name DefaultShell -Value $psPath -PropertyType String -Force | Out-Null
$verify = Get-ItemProperty -Path $regPath -Name DefaultShell
Write-Ok "DefaultShell = $($verify.DefaultShell)"

Confirm-Continue

# ---------------------------------------------------------------------------
# Step 6: Enable Tailscale SSH  (may re-auth in browser)
# ---------------------------------------------------------------------------
Write-Header "Step 6/7: Enable Tailscale SSH"

Write-Warn "About to run:  tailscale up --ssh"
Write-Warn "This may open a browser window to re-authenticate this machine to your tailnet."
Write-Warn "If that happens, complete the auth in your browser before continuing."
Write-Host ""
$answer = Read-Host "Type 'yes' to run it now, anything else to skip"
if ($answer -ne 'yes') {
    Write-Warn "Skipped 'tailscale up --ssh' at your request."
    Write-Warn "You can run it manually later. Tailscale SSH will be off until you do."
} else {
    & tailscale up --ssh
    if ($LASTEXITCODE -ne 0) {
        Stop-WithError "'tailscale up --ssh' exited with code $LASTEXITCODE."
    }
    Write-Ok "Tailscale SSH enabled."
}

Confirm-Continue

# ---------------------------------------------------------------------------
# Step 7: Print connection info and test suggestion
# ---------------------------------------------------------------------------
Write-Header "Step 7/7: Connection info"

$winUser   = $env:USERNAME
$targetHost = if ($tsHostDns) { $tsHostDns } else { $tsHostShort }

Write-Host ""
Write-Host "From your Mac's terminal, connect with:" -ForegroundColor Cyan
Write-Host ""
Write-Host "    ssh $winUser@$targetHost" -ForegroundColor White
Write-Host ""
if ($tsHostDns -and $tsHostShort -and $tsHostDns -ne $tsHostShort) {
    Write-Host "Short-hostname form (works if MagicDNS is on):" -ForegroundColor Gray
    Write-Host "    ssh $winUser@$tsHostShort" -ForegroundColor Gray
    Write-Host ""
}
Write-Host "Fallback by Tailscale IP:" -ForegroundColor Gray
Write-Host "    ssh $winUser@$tsIP" -ForegroundColor Gray

Write-Host ""
Write-Host "Quick test from the Mac:" -ForegroundColor Cyan
Write-Host ""
Write-Host "    ssh $winUser@$targetHost 'Get-Service sshd | Format-List Name,Status,StartType'" -ForegroundColor White
Write-Host ""
Write-Host "Expected:" -ForegroundColor Cyan
Write-Host "  - First time: browser opens for Tailscale SSH identity check, then command runs."
Write-Host "  - Subsequent: runs immediately and prints sshd service info from PowerShell."
Write-Host "  - Interactive session (just 'ssh user@host') drops you at a 'PS C:\Users\$winUser>' prompt."
Write-Host ""
Write-Ok "Setup complete."
