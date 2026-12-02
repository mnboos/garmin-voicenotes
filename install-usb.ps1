[CmdletBinding(SupportsShouldProcess)]
param(
    [string]$Device = 'fenix847mm',
    [ValidateSet('beta', 'release')][string]$Channel = 'beta',
    [string]$SettingsFile
)
$ErrorActionPreference = 'Stop'

function Get-GarminAppsFolder($root) {
    $garmin = $root.GetFolder.Items() | Where-Object { $_.IsFolder -and $_.Name -eq 'GARMIN' }
    if ($garmin) {
        $garmin.GetFolder.Items() | Where-Object { $_.IsFolder -and $_.Name -eq 'APPS' }
    }
}

function Get-Sha256([string]$path) {
    $sha256 = [System.Security.Cryptography.SHA256]::Create()
    try {
        return [BitConverter]::ToString($sha256.ComputeHash([IO.File]::ReadAllBytes($path)))
    } finally {
        $sha256.Dispose()
    }
}

$shell = New-Object -ComObject Shell.Application
$targets = @(foreach ($item in $shell.NameSpace(17).Items()) {
    if ($item.Path -match '\\usb#vid_091e&') {
        foreach ($storage in ($item.GetFolder.Items() | Where-Object IsFolder)) {
            Get-GarminAppsFolder $storage
        }
    } elseif ($item.Path -match '^[A-Z]:\\$' -and [IO.DriveInfo]::new($item.Path).DriveType -eq 'Removable') {
        Get-GarminAppsFolder $item
    }
})
if ($targets.Count -eq 0) {
    throw 'No Garmin USB device with a GARMIN/APPS folder found. Connect the watch and wait until it appears in File Explorer.'
}
if ($targets.Count -gt 1) {
    throw 'Multiple GARMIN/APPS folders found. Disconnect the other Garmin devices and try again.'
}
if (!$PSCmdlet.ShouldProcess("GARMIN/APPS ($Device, $Channel)", 'Build, copy, and verify watch app')) { return }
$apps = $targets[0].GetFolder

$buildOptions = @{ Device = $Device; Channel = $Channel }
if ($SettingsFile) { $buildOptions.SettingsFile = $SettingsFile }
$buildOutput = @(& "$PSScriptRoot/build.ps1" @buildOptions | ForEach-Object { Write-Host $_; $_ })
$artifact = Get-Item -LiteralPath $buildOutput[-1]

$expectedHash = Get-Sha256 $artifact.FullName
$readback = New-Item -ItemType Directory -Path ([IO.Path]::Combine([IO.Path]::GetTempPath(), [guid]::NewGuid().ToString()))
$readbackPath = Join-Path $readback.FullName $artifact.Name
try {
    $readbackFolder = $shell.NameSpace($readback.FullName)
    $apps.CopyHere($artifact.FullName, 16) # Ask Explorer to overwrite the same filename.

    $deadline = [datetime]::UtcNow.AddSeconds(30)
    $installed = $null
    do {
        $installed = $apps.Items() | Where-Object Name -eq $artifact.Name
        if (!$installed) { Start-Sleep -Milliseconds 500 }
    } while (!$installed -and [datetime]::UtcNow -lt $deadline)

    if ($installed) {
        $readbackFolder.CopyHere($installed, 16)
        do {
            $copied = Get-Item -LiteralPath $readbackPath -ErrorAction SilentlyContinue
            if ($copied -and $copied.Length -eq $artifact.Length) {
                try {
                    if ((Get-Sha256 $readbackPath) -eq $expectedHash) {
                        Write-Output "Copied and verified $($artifact.Name). Disconnect the watch and open Voicenotes."
                        return
                    }
                } catch [System.IO.IOException] {
                    # Explorer may still be writing the readback file.
                }
            }
            Start-Sleep -Milliseconds 500
        } while ([datetime]::UtcNow -lt $deadline)
    }

    throw "Could not verify $($artifact.Name) on the watch. Check File Explorer for a pending copy prompt."
} finally {
    Remove-Item -LiteralPath $readbackPath -Force -Confirm:$false -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $readback.FullName -Force -Confirm:$false -ErrorAction SilentlyContinue
}
