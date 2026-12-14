$ErrorActionPreference = "SilentlyContinue"

# Check if active OpenXR runtime is SteamVR; if user uses Meta/Oculus/VDXR, skip SteamVR launch
$activeRt = (Get-ItemProperty -Path "HKLM:\SOFTWARE\Khronos\OpenXR\1" -Name "ActiveRuntime").ActiveRuntime
if ($activeRt -and ($activeRt -notmatch "SteamVR")) {
    exit 10
}

# If SteamVR (vrserver) is already running, proceed immediately
if (Get-Process -Name "vrserver" -ErrorAction SilentlyContinue) {
    exit 10
}

# Launch SteamVR and wait for headset connection confirmation
Start-Process "steam://run/250820"
Add-Type -AssemblyName System.Windows.Forms

$isJa = [System.Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName -eq "ja"
if ($isJa) {
    $title = "Quickdrive VR 起動準備"
    $msg = "SteamVR が起動していなかったため自動で起動しました。`n`nVR ヘッドセットが SteamVR に接続されたことを確認してから [OK] を押してください。`n([キャンセル] を押すと通常モードで起動します)"
} else {
    $title = "Quickdrive VR Ready Check"
    $msg = "SteamVR was not running and has been launched automatically.`n`nPlease confirm your VR headset is connected to SteamVR, then click [OK].`n(Click [Cancel] to launch in Non-VR mode)"
}

$r = [System.Windows.Forms.MessageBox]::Show($msg, $title, [System.Windows.Forms.MessageBoxButtons]::OKCancel, [System.Windows.Forms.MessageBoxIcon]::Information)
if ($r -eq [System.Windows.Forms.DialogResult]::Cancel) { exit 20 } else { exit 10 }