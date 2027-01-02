# Creates a desktop shortcut that opens Silo Cleaner as administrator.
# The shortcut is built on this PC from the folder this script lives in.
# It does not contain a personal path, and it does not need to run as admin.
#Requires -Version 5.1

$ErrorActionPreference = 'Stop'

function Show-ShortcutMessage([string]$text, [string]$icon = 'Information') {
  try {
    Add-Type -AssemblyName System.Windows.Forms -ErrorAction Stop
    $kind = [System.Windows.Forms.MessageBoxIcon]::Information
    if ($icon -eq 'Error') { $kind = [System.Windows.Forms.MessageBoxIcon]::Error }
    [void][System.Windows.Forms.MessageBox]::Show($text, 'Silo Cleaner', [System.Windows.Forms.MessageBoxButtons]::OK, $kind)
  } catch {
    Write-Host $text
  }
}

function Get-NativeSystemDirectory {
  $root = $env:SystemRoot
  if (-not $root) { $root = $env:WINDIR }
  if (-not $root) { throw 'Could not find the Windows folder.' }
  $system32 = Join-Path $root 'System32'
  # 32-bit PowerShell on 64-bit Windows would otherwise see SysWOW64.
  if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
    $sysnative = Join-Path $root 'Sysnative'
    if (Test-Path -LiteralPath $sysnative) { return $sysnative }
  }
  return $system32
}

function Get-DesktopDirectory {
  $desktop = [Environment]::GetFolderPath([Environment+SpecialFolder]::Desktop)
  if (-not $desktop) {
    try {
      $desktop = (New-Object -ComObject Shell.Application).NameSpace('shell:Desktop').Self.Path
    } catch { }
  }
  if (-not $desktop -or -not (Test-Path -LiteralPath $desktop)) {
    throw 'Could not find your Desktop folder. If Desktop is redirected to OneDrive, make sure OneDrive is signed in and the Desktop folder is available.'
  }
  return $desktop
}

function Set-ShortcutRunAsAdministrator([string]$lnkPath) {
  $bytes = [System.IO.File]::ReadAllBytes($lnkPath)
  if ($bytes.Length -lt 0x16) { throw 'The shortcut file was too small to mark as Run as administrator.' }
  # Shell Link header starts with 0x0000004C. LinkFlags is a little-endian DWORD at offset 0x14.
  if ($bytes[0] -ne 0x4C -or $bytes[1] -ne 0x00 -or $bytes[2] -ne 0x00 -or $bytes[3] -ne 0x00) {
    throw 'The shortcut file did not look like a Windows .lnk file.'
  }
  # RunAsUser is bit 0x00002000, which is 0x20 in the byte at offset 0x15.
  $bytes[0x15] = $bytes[0x15] -bor 0x20
  [System.IO.File]::WriteAllBytes($lnkPath, $bytes)
}

function Test-ShortcutRunAsAdministrator([string]$lnkPath) {
  $bytes = [System.IO.File]::ReadAllBytes($lnkPath)
  if ($bytes.Length -lt 0x16) { return $false }
  return (($bytes[0x15] -band 0x20) -eq 0x20)
}

try {
  $appDir = $PSScriptRoot
  if (-not $appDir) { $appDir = Split-Path -Parent $MyInvocation.MyCommand.Path }
  if (-not $appDir) { throw 'Could not find the Silo Cleaner folder.' }

  $scriptPath = Join-Path $appDir 'SiloCleaner.ps1'
  if (-not (Test-Path -LiteralPath $scriptPath)) {
    throw "SiloCleaner.ps1 was not found in:`r`n$appDir`r`n`r`nKeep this file in the same folder as Silo Cleaner, then try again."
  }

  $systemDir = Get-NativeSystemDirectory
  $powershell = Join-Path $systemDir 'WindowsPowerShell\v1.0\powershell.exe'
  if (-not (Test-Path -LiteralPath $powershell)) {
    throw "Windows PowerShell was not found at:`r`n$powershell"
  }
  # 'Sysnative' only exists for 32-bit processes, so the saved shortcut must say System32.
  $savedDir = Join-Path (Split-Path -Parent $systemDir) 'System32'
  $powershell = Join-Path $savedDir 'WindowsPowerShell\v1.0\powershell.exe'

  $iconExe = Join-Path $savedDir 'cleanmgr.exe'
  if (-not (Test-Path -LiteralPath (Join-Path $systemDir 'cleanmgr.exe'))) { $iconExe = $powershell }

  $desktop = Get-DesktopDirectory
  $lnkPath = Join-Path $desktop 'Silo Cleaner.lnk'

  $shell = New-Object -ComObject WScript.Shell
  $shortcut = $shell.CreateShortcut($lnkPath)
  $shortcut.TargetPath = $powershell
  $shortcut.Arguments = '-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "' + $scriptPath + '"'
  $shortcut.WorkingDirectory = $appDir
  $shortcut.WindowStyle = 1
  $shortcut.IconLocation = $iconExe + ',0'
  $shortcut.Description = 'Silo Cleaner'
  $shortcut.Save()

  Set-ShortcutRunAsAdministrator $lnkPath

  $check = $shell.CreateShortcut($lnkPath)
  if ($check.TargetPath -ne $powershell) { throw 'The shortcut target did not save correctly.' }
  if ($check.WorkingDirectory.TrimEnd('\') -ne $appDir.TrimEnd('\')) { throw 'The shortcut working folder did not save correctly.' }
  $wantArgs = '-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "' + $scriptPath + '"'
  if ($check.Arguments -ne $wantArgs) { throw 'The shortcut arguments did not save correctly.' }
  if (-not (Test-ShortcutRunAsAdministrator $lnkPath)) { throw 'The shortcut was created, but the Run as administrator flag could not be set.' }

  Show-ShortcutMessage ("A desktop shortcut named Silo Cleaner was created.`r`n`r`nDouble-click it to open Silo Cleaner. Windows will ask once whether to let it run as administrator.`r`n`r`nIf you move the Silo Cleaner folder later, run Create Desktop Shortcut again.")
  exit 0
} catch {
  Show-ShortcutMessage ("Could not create the desktop shortcut.`r`n`r`n" + $_.Exception.Message) 'Error'
  exit 1
}
