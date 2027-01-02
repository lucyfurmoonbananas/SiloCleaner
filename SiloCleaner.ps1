# Silo Cleaner v2 - a friendly, safe PC cleaner (CCleaner-style tabs, no scary stuff)
# Made by Silo Grok Bot
#   Normal use : double-click "Silo Cleaner.bat", or a desktop shortcut from "Create Desktop Shortcut.bat"
#   -Auto      : silent safe-junk clean (used by the scheduled task, no window)
#   -EmptyBin  : with -Auto, also empties the Recycle Bin (only if the user ticked it on the Schedule tab)
#   -TestScan  : read-only self test, prints numbers and builds (but never shows) the window
param([switch]$Auto, [switch]$EmptyBin, [switch]$TestScan)

$ErrorActionPreference = 'Continue'
$L = $env:LOCALAPPDATA
$T = $env:TEMP
$script:logBox = $null
$script:busy = $false

if (-not $Auto) {
  Add-Type -AssemblyName System.Windows.Forms
  Add-Type -AssemblyName System.Drawing
  Add-Type -AssemblyName Microsoft.VisualBasic
  [System.Windows.Forms.Application]::EnableVisualStyles()
}

# ---------- safety guard (same idea as v1) ----------
if (-not $L -or $L.Length -lt 10 -or -not $T -or $T.Length -lt 10 -or -not $env:APPDATA -or $env:APPDATA.Length -lt 10) {
  if ($Auto -or $TestScan) { Write-Host "Couldn't find the user folders, stopping to be safe."; exit 1 }
  [System.Windows.Forms.MessageBox]::Show("Couldn't find your user folders, so Silo Cleaner stopped to be safe.") | Out-Null
  exit
}

$AppDir    = Join-Path $L 'SiloCleaner'
$BackupDir = Join-Path $AppDir 'RegistryBackups'
$TaskDir   = Join-Path $env:ProgramData 'SiloCleaner'
$TaskScript= Join-Path $TaskDir 'SiloCleaner.ps1'
$AutoLog   = Join-Path $TaskDir 'auto.log'
$TaskName  = 'SiloCleaner Auto'
$WinPs     = Join-Path $env:WINDIR 'System32\WindowsPowerShell\v1.0\powershell.exe'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$safeRoots = @($L, $env:APPDATA, $T, $env:WINDIR, $env:ProgramData) | Where-Object { $_ -and $_.Length -ge 10 }

# ---------- logging ----------
function Say($t) {
  if ($script:logBox) {
    if ($script:logBox.IsDisposed) { return }
    $script:logBox.AppendText([string]$t + "`r`n")
    [SiloTheme]::ScrollToEnd($script:logBox)
    Set-Status ([string]$t)
    [System.Windows.Forms.Application]::DoEvents()
  } elseif ($Auto) {
    if (Test-Path -LiteralPath $TaskDir) {
      Add-Content -LiteralPath $AutoLog -Value ('{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $t)
    } else { Write-Host $t }
  } else { Write-Host $t }
}
function Pump { if ($script:logBox) { [System.Windows.Forms.Application]::DoEvents() } }

# Placeholders for -Auto and -TestScan; the window section replaces them.
function Set-Status([string]$text) { }
function Set-Progress([int]$done, [int]$total, [string]$text) { }

function Fmt([int64]$b) {
  if ($b -ge 1GB) { '{0:N2} GB' -f ($b / 1GB) } elseif ($b -ge 1MB) { '{0:N1} MB' -f ($b / 1MB) }
  elseif ($b -gt 0 -and $b -lt 1KB) { '{0} bytes' -f $b } else { '{0:N0} KB' -f ($b / 1KB) }
}

# ====================================================================
#  JUNK + PRIVACY CATEGORIES
# ====================================================================
$cats = @(
  @{ Name='Your temp files';                  On=$true;  Admin=$false; Folders=@($T) },
  @{ Name='Windows temp files';               On=$true;  Admin=$true;  Folders=@("$env:WINDIR\Temp") },
  @{ Name='Old Windows Update downloads';     On=$true;  Admin=$true;  Folders=@("$env:WINDIR\SoftwareDistribution\Download"); Special='wu' },
  @{ Name='Delivery Optimization cache';      On=$true;  Admin=$true;  Folders=@("$env:WINDIR\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache"); Special='do' },
  @{ Name='Crash dumps and error reports';    On=$true;  Admin=$true;  Folders=@("$L\CrashDumps","$env:WINDIR\Minidump","$env:ProgramData\Microsoft\Windows\WER\ReportArchive","$env:ProgramData\Microsoft\Windows\WER\ReportQueue") },
  @{ Name='Recycle Bin (can''t undo!)';       On=$false; Admin=$false; Folders=@(); Special='recycle' },
  @{ Name='Firefox cache (close Firefox first)'; On=$false; Admin=$false; Folders=@("$L\Mozilla\Firefox\Profiles\*\cache2"); Proc='firefox' },
  @{ Name='Chrome cache (close Chrome first)';   On=$false; Admin=$false; Folders=@("$L\Google\Chrome\User Data\*\Cache","$L\Google\Chrome\User Data\*\Code Cache"); Proc='chrome' },
  @{ Name='Edge cache (close Edge first)';       On=$false; Admin=$false; Folders=@("$L\Microsoft\Edge\User Data\*\Cache","$L\Microsoft\Edge\User Data\*\Code Cache"); Proc='msedge' },
  @{ Name='Game shader caches (games may stutter once while rebuilding)'; On=$false; Admin=$false; Folders=@("$L\D3DSCache","$L\AMD\DxCache","$L\AMD\DxcCache","$L\AMD\VkCache","$L\AMD\GLCache") },
  # ---- privacy (all OFF by default) ----
  @{ Name='[Privacy] Firefox cookies (logs you out of sites!)'; On=$false; Admin=$false; Priv=$true; Proc='firefox'; Folders=@("$env:APPDATA\Mozilla\Firefox\Profiles\*\cookies.sqlite*") },
  @{ Name='[Privacy] Chrome browsing history'; On=$false; Admin=$false; Priv=$true; Proc='chrome'; Folders=@("$L\Google\Chrome\User Data\*\History","$L\Google\Chrome\User Data\*\History-journal","$L\Google\Chrome\User Data\*\Visited Links","$L\Google\Chrome\User Data\*\Top Sites","$L\Google\Chrome\User Data\*\Top Sites-journal") },
  @{ Name='[Privacy] Chrome cookies (logs you out of sites!)'; On=$false; Admin=$false; Priv=$true; Proc='chrome'; Folders=@("$L\Google\Chrome\User Data\*\Network\Cookies","$L\Google\Chrome\User Data\*\Network\Cookies-journal","$L\Google\Chrome\User Data\*\Cookies","$L\Google\Chrome\User Data\*\Cookies-journal") },
  @{ Name='[Privacy] Edge browsing history'; On=$false; Admin=$false; Priv=$true; Proc='msedge'; Folders=@("$L\Microsoft\Edge\User Data\*\History","$L\Microsoft\Edge\User Data\*\History-journal","$L\Microsoft\Edge\User Data\*\Visited Links","$L\Microsoft\Edge\User Data\*\Top Sites","$L\Microsoft\Edge\User Data\*\Top Sites-journal") },
  @{ Name='[Privacy] Edge cookies (logs you out of sites!)'; On=$false; Admin=$false; Priv=$true; Proc='msedge'; Folders=@("$L\Microsoft\Edge\User Data\*\Network\Cookies","$L\Microsoft\Edge\User Data\*\Network\Cookies-journal","$L\Microsoft\Edge\User Data\*\Cookies","$L\Microsoft\Edge\User Data\*\Cookies-journal") },
  @{ Name='[Privacy] Windows "recent files" list'; On=$false; Admin=$false; Priv=$true; Folders=@("$env:APPDATA\Microsoft\Windows\Recent\*.lnk") },
  @{ Name='[Privacy] Clipboard (whatever you last copied)'; On=$false; Admin=$false; Priv=$true; Special='clipboard'; Folders=@() }
)
$safeCats = @($cats | Where-Object { $_.On -eq $true })

function Test-Under($path) {
  foreach ($r in $safeRoots) { if ($path.StartsWith($r + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true } }
  return $false
}

function Get-NormPath([string]$p) {
  if (-not $p) { return '' }
  try { $p = [IO.Path]::GetFullPath($p) } catch { }
  return $p.TrimEnd('\')
}
# True when $path is $root itself or anything inside it.
function Test-InFolder([string]$path, [string]$root) {
  if (-not $path -or -not $root) { return $false }
  return ($path -ieq $root -or $path.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase))
}

# %TEMP% is just an environment variable. If someone pointed it at a folder that holds real
# data (a drive root, the user profile, Documents...), refuse to clean it.
function Test-TempFolderSafe([string]$temp) {
  $t = Get-NormPath $temp
  if ($t -notmatch '^[A-Za-z]:\\.+') { return $false }
  $keep = @($env:USERPROFILE, $L, $env:APPDATA, $env:WINDIR, $env:ProgramData, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramW6432, $env:PUBLIC, $env:OneDrive, $AppDir)
  foreach ($sf in 'Desktop', 'MyDocuments', 'MyPictures', 'MyMusic', 'MyVideos') {
    try { $keep += [Environment]::GetFolderPath($sf) } catch { }
  }
  if ($env:USERPROFILE) { $keep += (Join-Path $env:USERPROFILE 'Downloads'); $keep += (Split-Path -Parent $env:USERPROFILE) }
  foreach ($k in $keep) {
    if ($k -and (Test-InFolder (Get-NormPath $k) $t)) { return $false }
  }
  # Inside Windows or Program Files only the real Windows\Temp is acceptable.
  foreach ($k in @($env:WINDIR, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramW6432, $env:ProgramData)) {
    if ($k -and (Test-InFolder $t (Get-NormPath $k)) -and $t -ine (Get-NormPath "$env:WINDIR\Temp")) { return $false }
  }
  return $true
}
$tempSafe = Test-TempFolderSafe $T
if (-not $tempSafe) { $cats[0].Folders = @(); $cats[0].Blocked = "your TEMP folder ($T) doesn't look like a temp folder, so it was left alone." }

# Folder Silo Cleaner runs from. Opening the app straight from a zip puts it inside %TEMP%.
$SelfDirs = @()
if ($PSScriptRoot) {
  $SelfDirs = @($PSScriptRoot.TrimEnd('\'), (Get-NormPath $PSScriptRoot))
  # %TEMP% is often written in short (8.3) form, so compare against that spelling too.
  $tLong = Get-NormPath $T
  if (Test-InFolder $SelfDirs[1] $tLong) { $SelfDirs += $T.TrimEnd('\') + $SelfDirs[1].Substring($tLong.Length) }
}
function Test-HoldsSelf([string]$path) {
  foreach ($s in $SelfDirs) {
    if (Test-InFolder $s $path) { return $true }
    if ((Test-InFolder $path $s) -and ([IO.Path]::GetFileName($path) -match '^(Silo ?Cleaner|Create Desktop Shortcut)\.(ps1|bat)$')) { return $true }
  }
  return $false
}

# True if $path, or a folder between it and $root, is a junction or symlink.
function Test-LinkedPath([string]$path, [string]$root) {
  $cur = $path.TrimEnd('\')
  $stop = $root.TrimEnd('\')
  try {
    while ($cur.Length -gt $stop.Length) {
      if ([IO.File]::GetAttributes($cur) -band [IO.FileAttributes]::ReparsePoint) { return $true }
      $cut = $cur.LastIndexOf('\')
      if ($cut -lt 0) { break }
      $cur = $cur.Substring(0, $cut)
    }
  } catch { return $true }
  return $false
}

function Get-Kids($folders) {
  foreach ($f in $folders) {
    $root = @($safeRoots | Where-Object { $f.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) })[0]
    if (-not $root) { continue }
    $f = [WildcardPattern]::Escape($f.Substring(0, $root.Length)) + $f.Substring($root.Length)
    foreach ($r in @(Resolve-Path -Path $f -ErrorAction SilentlyContinue)) {
      if (Test-LinkedPath $r.ProviderPath $root) { continue }
      Get-ChildItem -LiteralPath $r.ProviderPath -Force -ErrorAction SilentlyContinue |
        Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and (Test-Under $_.FullName) -and
          -not (Test-HoldsSelf $_.FullName) }
    }
  }
}

function Get-RecycleFolders {
  foreach ($d in Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue) {
    $p = Join-Path $d.Root ('$Recycle.Bin\' + $sid)
    if (Test-Path -LiteralPath $p) { $p }
  }
}

function Get-CatSize($c) {
  if ($c.Special -eq 'clipboard') { return [int64]0 }
  $items = if ($c.Special -eq 'recycle') { Get-RecycleKids } else { Get-Kids $c.Folders }
  [int64]$sum = 0
  foreach ($i in $items) {
    if ($i.PSIsContainer) {
      $m = Get-ChildItem -LiteralPath $i.FullName -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum
      if ($m.Sum) { $sum += [int64]$m.Sum }
    } else { $sum += [int64]$i.Length }
  }
  $sum
}
function Get-RecycleKids {
  foreach ($f in @(Get-RecycleFolders)) {
    # desktop.ini is always there; counting it made an empty bin look like it held something.
    Get-ChildItem -LiteralPath $f -Force -ErrorAction SilentlyContinue | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $_.Name -ine 'desktop.ini' }
  }
}

function Test-PendingReboot {
  $cbs = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Component Based Servicing\RebootPending'
  $au  = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired'
  return ((Test-Path $cbs) -or (Test-Path $au))
}

function Get-WuBusyReason {
  try {
    $ti = Get-Service -Name 'TrustedInstaller' -ErrorAction SilentlyContinue
    if ($ti -and $ti.Status -eq 'Running') {
      return 'Windows is still installing an update (TrustedInstaller is running). I left those files alone.'
    }
  } catch { }
  $tiw = $null
  try { $tiw = Get-Process -Name 'TiWorker' -ErrorAction SilentlyContinue } catch { }
  if ($tiw) { return 'Windows is still installing an update. I left those files alone.' }
  try {
    $wu = Get-Service -Name 'wuauserv' -ErrorAction SilentlyContinue
    if ($wu -and $wu.Status -eq 'Running') {
      $bits = $null
      try { $bits = @(Get-BitsTransfer -AllUsers -ErrorAction SilentlyContinue) } catch { }
      if (-not $bits) { try { $bits = @(Get-BitsTransfer -ErrorAction SilentlyContinue) } catch { } }
      if ($bits -and $bits.Count -gt 0) { return 'Windows is still downloading an update. I left those files alone.' }
    }
  } catch { }
  if (Test-PendingReboot) {
    return 'Windows is waiting to restart after an update. I left those files alone.'
  }
  return $null
}

function Clean-Cat($c) {
  # Clear-RecycleBin is known to report an error even when it worked, so errors are ignored here.
  if ($c.Special -eq 'recycle') { try { Clear-RecycleBin -Force -ErrorAction SilentlyContinue } catch { }; return }
  if ($c.Special -eq 'clipboard') { try { [System.Windows.Forms.Clipboard]::Clear() } catch { }; return }
  if ($c.Special -eq 'do' -and (Get-Command Delete-DeliveryOptimizationCache -ErrorAction SilentlyContinue)) {
    Delete-DeliveryOptimizationCache -Force -ErrorAction SilentlyContinue; return
  }
  $stopped = @()
  try {
    if ($c.Special -eq 'wu') {
      foreach ($s in 'wuauserv','bits') {
        $svc = Get-Service -Name $s -ErrorAction SilentlyContinue
        if ($svc -and $svc.Status -ne 'Stopped') { $stopped += $s; Stop-Service -Name $s -Force -ErrorAction SilentlyContinue }
      }
    }
    $n = 0
    foreach ($i in (Get-Kids $c.Folders)) {
      if ($i.PSIsContainer) { Remove-Tree $i.FullName }
      else { Remove-Item -LiteralPath $i.FullName -Force -ErrorAction SilentlyContinue }
      $n++; if (($n % 25) -eq 0) { Pump }
    }
  } finally {
    foreach ($s in $stopped) { Start-Service -Name $s -ErrorAction SilentlyContinue }
  }
}

# Deletes a folder tree. cmd's rd removes junctions without following them, but cmd also
# expands %NAME% inside paths, so those folders go through a walker that skips links.
function Remove-Tree([string]$path) {
  if ($path.Contains('%')) { Remove-TreeNoLinks $path; return }
  cmd /c rd /s /q "`"$path`"" 2>$null
}
function Remove-TreeNoLinks([string]$path) {
  foreach ($i in @(Get-ChildItem -LiteralPath $path -Force -ErrorAction SilentlyContinue)) {
    if ($i.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
    if ($i.PSIsContainer) { Remove-TreeNoLinks $i.FullName }
    else { Remove-Item -LiteralPath $i.FullName -Force -ErrorAction SilentlyContinue }
  }
  try { [IO.Directory]::Delete($path, $false) } catch { }
}

# Why a category would be skipped right now, or $null if it can be cleaned.
function Get-SkipReason($c) {
  if ($c.Blocked) { return $c.Blocked }
  if ($c.Admin -and -not $isAdmin) { return 'needs admin.' }
  if ($c.Special -eq 'wu') {
    $why = Get-WuBusyReason
    if ($why) { return $why }
  }
  if ($c.Proc -and (Get-Process -Name $c.Proc -ErrorAction SilentlyContinue)) { return 'that browser is open.' }
  return $null
}

# Cleans a list of categories. Returns bytes freed. (Callers ask Yes/No first in the window.)
function Invoke-Clean($list) {
  [int64]$freed = 0
  $list = @($list)
  $step = 0
  foreach ($c in $list) {
    Set-Progress $step $list.Count ("Cleaning $($c.Name)...")
    $step++
    $why = Get-SkipReason $c
    if ($why) { Say ("Skipped $($c.Name): " + $why); continue }
    Say "Cleaning $($c.Name)..."
    # One failing category (e.g. Delivery Optimization with its service disabled) must not stop the rest.
    try {
      $before = Get-CatSize $c
      [void](Clean-Cat $c)
      $after = Get-CatSize $c
    } catch { Say ("  couldn't clean this one: " + $_.Exception.Message); continue }
    $f = [Math]::Max([int64]0, $before - $after); $freed += $f
    $extra = ''
    if ($after -gt 0) { $extra = '  (some files were in use and got skipped, that''s normal)' }
    Say ('  freed ' + (Fmt $f) + $extra)
  }
  Set-Progress $list.Count $list.Count ''
  $freed
}

# ====================================================================
#  SCHEDULED TASK HELPERS (needed before -Auto)
# ====================================================================
$TrustedOwners = @('S-1-5-32-544', 'S-1-5-18', 'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464')

function Test-Reparse([string]$path) {
  try { return [bool]([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) } catch { return $false }
}

# Any user may create folders in ProgramData, and whoever created one owns it. An owner can
# always give themselves write access again, so only admin-owned items are trusted.
function Test-TrustedOwner([string]$path) {
  try {
    $owner = (Get-Acl -LiteralPath $path -ErrorAction Stop).GetOwner([Security.Principal.SecurityIdentifier]).Value
    return ($TrustedOwners -contains $owner)
  } catch { return $false }
}

function Set-SiloTaskAcl($path) {
  $acl = Get-Acl -LiteralPath $path -ErrorAction Stop
  $acl.SetAccessRuleProtection($true, $false)
  foreach ($r in @($acl.Access)) { try { [void]$acl.RemoveAccessRule($r) } catch { } }
  foreach ($r in @($acl.Access)) { try { $acl.RemoveAccessRuleSpecific($r) } catch { } }
  $isDir = (Get-Item -LiteralPath $path -Force -ErrorAction Stop).PSIsContainer
  $admins = New-Object System.Security.Principal.SecurityIdentifier 'S-1-5-32-544'
  if (-not (Test-TrustedOwner $path)) { $acl.SetOwner($admins) }
  $system = New-Object System.Security.Principal.SecurityIdentifier 'S-1-5-18'
  $users  = New-Object System.Security.Principal.SecurityIdentifier 'S-1-5-32-545'
  if ($isDir) {
    $inherit = [System.Security.AccessControl.InheritanceFlags]::ContainerInherit -bor [System.Security.AccessControl.InheritanceFlags]::ObjectInherit
    $prop = [System.Security.AccessControl.PropagationFlags]::None
    $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($admins, 'FullControl', $inherit, $prop, 'Allow')))
    $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($system, 'FullControl', $inherit, $prop, 'Allow')))
    $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($users, 'ReadAndExecute', $inherit, $prop, 'Allow')))
  } else {
    $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($admins, 'FullControl', 'Allow')))
    $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($system, 'FullControl', 'Allow')))
    $acl.AddAccessRule((New-Object System.Security.AccessControl.FileSystemAccessRule($users, 'ReadAndExecute', 'Allow')))
  }
  Set-Acl -LiteralPath $path -AclObject $acl -ErrorAction Stop
  if (-not (Test-TrustedOwner $path)) { throw "Couldn't take ownership of $path." }
}

function Initialize-TaskDir {
  if (Test-Reparse $TaskDir) { throw "$TaskDir is a link to another folder. Remove that link and try again." }
  if (-not (Test-Path -LiteralPath $TaskDir)) { New-Item -ItemType Directory -Path $TaskDir -Force -ErrorAction Stop | Out-Null }
  $wasTrusted = Test-TrustedOwner $TaskDir
  try { Set-SiloTaskAcl $TaskDir }
  catch { throw "Couldn't lock down $TaskDir ($($_.Exception.Message)). If another account created that folder, delete it and try again." }
  # Never append to a log that another account may have planted in this folder.
  if ([IO.File]::Exists($AutoLog) -or (Test-Reparse $AutoLog)) {
    if ((Test-Reparse $AutoLog) -or -not $wasTrusted) {
      try { [IO.File]::Delete($AutoLog) }
      catch { throw "$AutoLog couldn't be replaced. Delete the folder $TaskDir and try again." }
    } elseif (-not (Test-TrustedOwner $AutoLog)) { Set-SiloTaskAcl $AutoLog }
  }
}

function Publish-TaskScript {
  Initialize-TaskDir
  if (-not $PSCommandPath -or -not (Test-Path -LiteralPath $PSCommandPath)) { throw "Couldn't find SiloCleaner.ps1 to copy for the schedule." }
  if ($PSCommandPath -ine $TaskScript) {
    # Always write a fresh file, so nothing planted earlier (or a hard link) is reused.
    if ([IO.File]::Exists($TaskScript) -or (Test-Reparse $TaskScript)) {
      if (-not (Test-Reparse $TaskScript)) { [IO.File]::SetAttributes($TaskScript, [IO.FileAttributes]::Normal) }
      [IO.File]::Delete($TaskScript)
    }
    Copy-Item -LiteralPath $PSCommandPath -Destination $TaskScript -Force -ErrorAction Stop
  }
  Set-SiloTaskAcl $TaskScript
}

function Get-TaskArg([bool]$bin) {
  $a = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $TaskScript + '" -Auto'
  if ($bin) { $a += ' -EmptyBin' }
  $a
}
function Test-TaskEmptiesBin($t) {
  try { return ([string]$t.Actions[0].Arguments) -match '(^|\s)-EmptyBin(\s|$)' } catch { return $false }
}

function Get-AutoTask { try { Get-ScheduledTask -TaskName $TaskName -ErrorAction Stop } catch { $null } }

function Sync-ScheduledCopy {
  if (-not $isAdmin) { return }
  $t = Get-AutoTask
  if (-not $t) { return }
  $needCopy = $true
  if ($PSCommandPath -and (Test-Path -LiteralPath $PSCommandPath) -and (Test-Path -LiteralPath $TaskScript) -and
      -not (Test-Reparse $TaskDir) -and -not (Test-Reparse $TaskScript) -and (Test-TrustedOwner $TaskDir) -and (Test-TrustedOwner $TaskScript)) {
    $h1 = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash
    $h2 = (Get-FileHash -LiteralPath $TaskScript -Algorithm SHA256).Hash
    if ($h1 -and $h1 -eq $h2) { $needCopy = $false }
  }
  if ($needCopy) {
    Publish-TaskScript
    Say "Updated the automatic-clean copy in $TaskDir."
  } else {
    Initialize-TaskDir
    if (Test-Path -LiteralPath $TaskScript) { Set-SiloTaskAcl $TaskScript }
  }
  $argNow = ''
  try { $argNow = [string]$t.Actions[0].Arguments } catch { }
  $want = Get-TaskArg (Test-TaskEmptiesBin $t)
  if ($argNow -ne $want) {
    $action = New-ScheduledTaskAction -Execute $WinPs -Argument $want
    Set-ScheduledTask -TaskName $TaskName -Action $action -ErrorAction Stop | Out-Null
    Say "Pointed the automatic-clean task at $TaskDir."
  }
}

function Register-AutoTask([string]$freq, [datetime]$at, [bool]$bin = $false) {
  Publish-TaskScript
  $arg = Get-TaskArg $bin
  $desc = 'Silo Cleaner: cleans only safe junk files (temp files, old update downloads, crash reports).'
  if ($bin) { $desc = 'Silo Cleaner: cleans safe junk files (temp files, old update downloads, crash reports) and empties the Recycle Bin.' }
  $action = New-ScheduledTaskAction -Execute $WinPs -Argument $arg
  if ($freq -eq 'Weekly') { $trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Sunday -At $at }
  else { $trigger = New-ScheduledTaskTrigger -Daily -At $at }
  $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
  $principal = New-ScheduledTaskPrincipal -UserId $me -LogonType Interactive -RunLevel Highest
  $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 1)
  Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description $desc -Force -ErrorAction Stop | Out-Null
}

# ====================================================================
#  -Auto  (scheduled silent clean, no window)
# ====================================================================
if ($Auto) {
  try {
    if ($isAdmin) { Initialize-TaskDir }
    if ((Test-Path -LiteralPath $AutoLog) -and (Get-Item -LiteralPath $AutoLog).Length -gt 512KB) {
      $keep = Get-Content -LiteralPath $AutoLog -Tail 1000
      Set-Content -LiteralPath $AutoLog -Value $keep
    }
    Say ('--- Auto clean started (admin: {0}) ---' -f $isAdmin)
    $list = @($safeCats)
    if ($EmptyBin) { $list += @($cats | Where-Object { $_.Special -eq 'recycle' }) }
    $freed = Invoke-Clean $list
    Say ('--- Auto clean finished. Freed about {0}. ---' -f (Fmt $freed))
  } catch {
    if (-not (Test-Reparse $TaskDir) -and -not (Test-Reparse $AutoLog)) { Say ('Auto clean error: ' + $_.Exception.Message) }
    exit 1
  }
  exit 0
}

# ====================================================================
#  REGISTRY (conservative)
# ====================================================================
function Get-Hive($h) { if ($h -eq 'HKCU') { [Microsoft.Win32.Registry]::CurrentUser } else { [Microsoft.Win32.Registry]::LocalMachine } }
# One unreadable key must not stop a whole scan.
function Open-RegKey($base, [string]$path) {
  try { return $base.OpenSubKey($path) } catch { return $null }
}

$UninstRoots = @(
  @{ Hive='HKCU'; Path='Software\Microsoft\Windows\CurrentVersion\Uninstall' },
  @{ Hive='HKLM'; Path='SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall' },
  @{ Hive='HKLM'; Path='SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall' }
)
$RunRoots = @(
  @{ Hive='HKCU'; Path='Software\Microsoft\Windows\CurrentVersion\Run' },
  @{ Hive='HKLM'; Path='SOFTWARE\Microsoft\Windows\CurrentVersion\Run' },
  @{ Hive='HKLM'; Path='SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run' }
)
$MuiPath = 'Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\MuiCache'
$CompatPaths = @(
  'Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Compatibility Assistant\Store',
  'Software\Microsoft\Windows NT\CurrentVersion\AppCompatFlags\Compatibility Assistant\Persisted'
)

# Pull a full file path out of a command line like:  "C:\a b\x.exe" /S   or   C:\a b\x.exe,0
function Get-PathFromCmd($s) {
  if (-not $s) { return $null }
  $s = [Environment]::ExpandEnvironmentVariables(([string]$s).Trim())
  $p = $null
  if ($s.StartsWith('"')) {
    $m = [regex]::Match($s, '^"([^"]+)"')
    if ($m.Success) { $p = $m.Groups[1].Value }
  } else {
    $m = [regex]::Match($s, '^(.+?\.(exe|dll|ico|cpl|msc|bat|cmd|com|scr))(?=$|[\s,"])', 'IgnoreCase')
    if ($m.Success) { $p = $m.Groups[1].Value }
  }
  if (-not $p) { return $null }
  $p = $p.Trim()
  if ($p -notmatch '^[A-Za-z]:\\') { return $null }
  $p
}

# True only when we are SURE it's gone (drive is there and ready, path is not).
function Test-Gone($p) {
  if (-not $p) { return $false }
  try {
    $root = [IO.Path]::GetPathRoot($p)
    $di = New-Object System.IO.DriveInfo($root)
    if (-not $di.IsReady) { return $false }
    # Very long paths and odd characters can look "missing" to Test-Path even when they exist.
    if ($p.Length -ge 248 -or $p.IndexOfAny([IO.Path]::GetInvalidPathChars()) -ge 0 -or $p -match '[*?"<>|]') { return $false }
    try { [void][IO.File]::GetAttributes($p); return $false }
    catch [IO.FileNotFoundException], [IO.DirectoryNotFoundException] { return $true }
    catch { return $false }   # access denied and the like: not sure, so leave it alone
  } catch { return $false }
}

function New-Finding($kind, $hive, $key, $val, $what, $missing, $actions) {
  if ($null -eq $actions) { $actions = @(@{ Hive = $hive; Key = $key; Value = $val }) }
  else { $actions = @($actions) }
  [pscustomobject]@{ Kind=$kind; Hive=$hive; Key=$key; Value=$val; What=$what; Missing=$missing; Actions=$actions }
}

function Get-RegFindings {
  $out = New-Object System.Collections.ArrayList
  # (a) leftover Uninstall entries: UninstallString exe is gone, and InstallLocation is empty or gone.
  # DisplayIcon is ignored. MSI entries are skipped unless InstallLocation is set and that folder is gone.
  foreach ($r in $UninstRoots) {
    $k = Open-RegKey (Get-Hive $r.Hive) $r.Path
    if (-not $k) { continue }
    foreach ($n in $k.GetSubKeyNames()) {
      $sk = Open-RegKey $k $n; if (-not $sk) { continue }
      $dn = [string]$sk.GetValue('DisplayName')
      if (-not $dn -or $sk.GetValue('SystemComponent') -eq 1) { $sk.Close(); continue }
      $us = [string]$sk.GetValue('UninstallString')
      $isMsi = ($sk.GetValue('WindowsInstaller') -eq 1) -or ($us -match '(?i)msiexec')
      $il = $null
      $ilRaw = $sk.GetValue('InstallLocation')
      if ($ilRaw) {
        $il = [Environment]::ExpandEnvironmentVariables(([string]$ilRaw).Trim().Trim('"')).TrimEnd('\')
        if ($il -notmatch '^[A-Za-z]:\\.+') {
          # An install folder we can't check (network path, drive root) is not proof it's gone.
          if ($il) { $sk.Close(); continue }
          $il = $null
        }
      }
      $sk.Close()
      $flag = $false
      $missing = $null
      if ($isMsi) {
        if ($il -and (Test-Gone $il)) { $flag = $true; $missing = $il }
      } else {
        $exe = Get-PathFromCmd $us
        if ((Test-Gone $exe) -and ((-not $il) -or (Test-Gone $il))) { $flag = $true; $missing = $exe }
      }
      if ($flag) { [void]$out.Add((New-Finding 'Leftover program entry' $r.Hive ($r.Path + '\' + $n) $null $dn $missing)) }
    }
    $k.Close()
  }
  # (b) startup (Run) entries pointing at missing programs
  foreach ($r in $RunRoots) {
    $k = Open-RegKey (Get-Hive $r.Hive) $r.Path
    if (-not $k) { continue }
    foreach ($vn in $k.GetValueNames()) {
      if (-not $vn) { continue }
      $kind = $k.GetValueKind($vn)
      if ($kind -ne 'String' -and $kind -ne 'ExpandString') { continue }
      $p = Get-PathFromCmd $k.GetValue($vn)
      if (Test-Gone $p) { [void]$out.Add((New-Finding 'Startup entry for a missing program' $r.Hive $r.Path $vn $vn $p)) }
    }
    $k.Close()
  }
  # (c) MUICache: one row per missing exe (covers FriendlyAppName, ApplicationCompany, and any other suffix)
  $k = Open-RegKey ([Microsoft.Win32.Registry]::CurrentUser) $MuiPath
  if ($k) {
    $byExe = @{}
    foreach ($vn in $k.GetValueNames()) {
      $m = [regex]::Match($vn, '^([A-Za-z]:\\.+?\.exe)(\.[^\\]+)?$', 'IgnoreCase')
      if ($m.Success -and (Test-Gone $m.Groups[1].Value)) {
        $p = $m.Groups[1].Value
        $nk = $p.ToLower()
        if (-not $byExe.ContainsKey($nk)) { $byExe[$nk] = @{ Path = $p; Names = New-Object System.Collections.ArrayList } }
        [void]$byExe[$nk].Names.Add($vn)
      }
    }
    $k.Close()
    foreach ($nk in $byExe.Keys) {
      $g = $byExe[$nk]
      $acts = @($g.Names | ForEach-Object { @{ Hive='HKCU'; Key=$MuiPath; Value=$_ } })
      [void]$out.Add((New-Finding 'Old name cache (MUICache)' 'HKCU' $MuiPath $g.Names[0] (Split-Path -Leaf $g.Path) $g.Path $acts))
    }
  }
  # AppCompat: one row per missing exe, even if it appears under more than one key
  $byExe = @{}
  foreach ($cp in $CompatPaths) {
    $k = Open-RegKey ([Microsoft.Win32.Registry]::CurrentUser) $cp
    if (-not $k) { continue }
    foreach ($vn in $k.GetValueNames()) {
      if ($vn -match '^[A-Za-z]:\\.+\.(exe|msi|bat|cmd|com|scr|lnk|cpl)$' -and (Test-Gone $vn)) {
        $nk = $vn.ToLower()
        if (-not $byExe.ContainsKey($nk)) { $byExe[$nk] = @{ Path = $vn; Acts = New-Object System.Collections.ArrayList } }
        [void]$byExe[$nk].Acts.Add(@{ Hive='HKCU'; Key=$cp; Value=$vn })
      }
    }
    $k.Close()
  }
  foreach ($nk in $byExe.Keys) {
    $g = $byExe[$nk]
    $acts = @($g.Acts)
    $first = $acts[0]
    [void]$out.Add((New-Finding 'Old compatibility entry (AppCompat)' $first.Hive $first.Key $first.Value (Split-Path -Leaf $g.Path) $g.Path $acts))
  }
  return $out.ToArray()
}

function Export-RegKey($hive, $key, $stamp, $idx) {
  if (-not (Test-Path -LiteralPath $BackupDir)) { New-Item -ItemType Directory -Path $BackupDir -Force | Out-Null }
  $safe = ($hive + '_' + $key) -replace '[\\/:*?"<>|\s]', '_'
  if ($safe.Length -gt 90) { $safe = $safe.Substring(0, 90) }
  $file = Join-Path $BackupDir ('{0}_{1:D3}_{2}.reg' -f $stamp, $idx, $safe)
  & reg.exe export ($hive + '\' + $key) $file /y 2>&1 | Out-Null
  if ($LASTEXITCODE -eq 0 -and (Test-Path -LiteralPath $file) -and (Get-Item -LiteralPath $file).Length -gt 0) { return $file }
  return $null
}

# Backs up each involved key first, then removes every value/key on the ticked rows. Returns rows fixed.
function Invoke-RegFix($findings) {
  $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
  $done = @{}
  $idx = 0; $fixed = 0
  foreach ($f in $findings) {
    $acts = @($f.Actions)
    $needAdmin = $false
    foreach ($a in $acts) { if ($a.Hive -eq 'HKLM') { $needAdmin = $true } }
    if ($needAdmin -and -not $isAdmin) { Say ("Skipped '{0}': needs admin." -f $f.What); continue }
    if (-not (Test-Gone $f.Missing)) { Say ("Skipped '{0}': that file is back, or can't be checked right now." -f $f.What); continue }
    $ok = $true
    foreach ($a in $acts) {
      $bk = $a.Hive + '\' + $a.Key
      if (-not $done.ContainsKey($bk)) {
        $idx++
        $file = Export-RegKey $a.Hive $a.Key $stamp $idx
        $done[$bk] = $file
        if ($file) { Say ('Backed up to ' + $file) }
      }
      if (-not $done[$bk]) { $ok = $false }
    }
    if (-not $ok) { Say ("Skipped '{0}': couldn't make a backup first." -f $f.What); continue }
    $rowOk = $true
    foreach ($a in $acts) {
      try {
        $base = Get-Hive $a.Hive
        if ($a.Value) {
          $k = $base.OpenSubKey($a.Key, $true)
          if ($k) { try { $k.DeleteValue($a.Value, $false) } finally { $k.Close() } }
        } else {
          $cut = $a.Key.LastIndexOf('\')
          $parent = $a.Key.Substring(0, $cut); $leaf = $a.Key.Substring($cut + 1)
          $k = $base.OpenSubKey($parent, $true)
          if ($k) { try { $k.DeleteSubKeyTree($leaf, $false) } finally { $k.Close() } }
        }
      } catch { $rowOk = $false; Say ("Couldn't fix '{0}': {1}" -f $f.What, $_.Exception.Message) }
    }
    if ($rowOk) { $fixed++ }
  }
  $fixed
}

# ====================================================================
#  STARTUP
# ====================================================================
$ApprBase = 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved'
$StartupFolders = @(
  @{ Hive='HKCU'; Dir="$env:APPDATA\Microsoft\Windows\Start Menu\Programs\Startup"; Appr="$ApprBase\StartupFolder"; Where='Startup folder (you)' },
  @{ Hive='HKLM'; Dir="$env:ProgramData\Microsoft\Windows\Start Menu\Programs\Startup"; Appr="$ApprBase\StartupFolder"; Where='Startup folder (everyone)' }
)
$RunDefs = @(
  @{ Hive='HKCU'; Run=$RunRoots[0].Path; Appr="$ApprBase\Run";   Where='Registry (you)' },
  @{ Hive='HKLM'; Run=$RunRoots[1].Path; Appr="$ApprBase\Run";   Where='Registry (everyone)' },
  @{ Hive='HKLM'; Run=$RunRoots[2].Path; Appr="$ApprBase\Run32"; Where='Registry (everyone, 32-bit)' }
)

function Get-ApprState($hive, $apprPath, $name) {
  try {
    $k = (Get-Hive $hive).OpenSubKey($apprPath)
    if ($k) {
      $b = $k.GetValue($name); $k.Close()
      if ($b -is [byte[]] -and $b.Length -ge 1 -and (($b[0] -band 1) -eq 1)) { return $false }
    }
  } catch { }
  return $true
}

function Get-StartupItems {
  $items = New-Object System.Collections.ArrayList
  foreach ($d in $RunDefs) {
    $k = Open-RegKey (Get-Hive $d.Hive) $d.Run
    if (-not $k) { continue }
    foreach ($vn in $k.GetValueNames()) {
      if (-not $vn) { continue }
      $cmd = [string]$k.GetValue($vn)
      [void]$items.Add([pscustomobject]@{ Name=$vn; Command=$cmd; Where=$d.Where; Hive=$d.Hive; Appr=$d.Appr; Enabled=(Get-ApprState $d.Hive $d.Appr $vn) })
    }
    $k.Close()
  }
  foreach ($d in $StartupFolders) {
    if (-not (Test-Path -LiteralPath $d.Dir)) { continue }
    foreach ($f in @(Get-ChildItem -LiteralPath $d.Dir -Force -File -ErrorAction SilentlyContinue)) {
      if ($f.Name -ieq 'desktop.ini') { continue }
      [void]$items.Add([pscustomobject]@{ Name=$f.Name; Command=$f.FullName; Where=$d.Where; Hive=$d.Hive; Appr=$d.Appr; Enabled=(Get-ApprState $d.Hive $d.Appr $f.Name) })
    }
  }
  return $items.ToArray()
}

# Same trick Task Manager uses: a 12-byte value, first byte 02 = on, 03 = off (+ time stamp).
function Set-StartupState($item, [bool]$enable) {
  if ($item.Hive -eq 'HKLM' -and -not $isAdmin) { return $false }
  $bytes = New-Object byte[] 12
  if ($enable) { $bytes[0] = 2 } else {
    $bytes[0] = 3
    $ft = [BitConverter]::GetBytes([int64][DateTime]::UtcNow.ToFileTimeUtc())
    [Array]::Copy($ft, 0, $bytes, 4, 8)
  }
  try {
    $k = (Get-Hive $item.Hive).CreateSubKey($item.Appr)
    $k.SetValue($item.Name, $bytes, [Microsoft.Win32.RegistryValueKind]::Binary)
    $k.Close(); return $true
  } catch { return $false }
}

# ====================================================================
#  WINGET (software updates)
# ====================================================================
function Get-WingetPath {
  $c = Get-Command winget.exe -ErrorAction SilentlyContinue
  if ($c) { return $c.Source }
  $p = Join-Path $L 'Microsoft\WindowsApps\winget.exe'
  if (Test-Path -LiteralPath $p) { return $p }
  return $null
}

# Runs winget hidden, output goes to a temp file so the window never freezes. Returns lines.
function Invoke-Winget([string]$argString, [int]$timeoutSec, [bool]$live) {
  $script:lastWingetExit = $null
  $script:lastWingetTimedOut = $false
  $wg = Get-WingetPath
  if (-not $wg) { return @() }
  $tmp = Join-Path $env:TEMP ('silo-winget-' + [guid]::NewGuid().ToString('N') + '.txt')
  $cmdline = '/c chcp 65001 >nul & "' + $wg + '" ' + $argString + ' > "' + $tmp + '" 2>&1'
  $p = Start-Process -FilePath cmd.exe -ArgumentList $cmdline -WindowStyle Hidden -PassThru -ErrorAction Stop
  # Without touching Handle now, Windows PowerShell often reports an empty ExitCode later.
  try { $null = $p.Handle } catch { }
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $fs = $null; $sr = $null; $carry = ''
  $all = New-Object System.Collections.ArrayList
  try {
    while (-not $p.HasExited) {
      Pump; Start-Sleep -Milliseconds 150
      if ($sw.Elapsed.TotalSeconds -gt $timeoutSec) {
        $script:lastWingetTimedOut = $true
        # Stop a stuck update check completely. A running installer ($live) is left to finish.
        if (-not $live) { try { & taskkill.exe /PID $p.Id /T /F 2>&1 | Out-Null } catch { } }
        try { if (-not $p.HasExited) { $p.Kill() } } catch { }
        Say '  (timed out, stopped waiting)'; break
      }
      if (-not $sr -and (Test-Path -LiteralPath $tmp)) {
        try { $fs = New-Object IO.FileStream($tmp, 'Open', 'Read', 'ReadWrite'); $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8) } catch { }
      }
      if ($sr) {
        $chunk = $sr.ReadToEnd()
        if ($chunk) {
          $parts = ($carry + $chunk) -split "[\r\n]+"
          $carry = $parts[$parts.Count - 1]
          for ($i = 0; $i -lt $parts.Count - 1; $i++) {
            [void]$all.Add($parts[$i])
            if ($live) { Show-WingetLine $parts[$i] }
          }
        }
      }
    }
    if ($sr) {
      $rest = $sr.ReadToEnd()
      $parts = ($carry + $rest) -split "[\r\n]+"
      foreach ($x in $parts) { if ($x -ne '') { [void]$all.Add($x); if ($live) { Show-WingetLine $x } } }
    } elseif (Test-Path -LiteralPath $tmp) {
      foreach ($x in @(Get-Content -LiteralPath $tmp -Encoding UTF8)) { [void]$all.Add($x) }
    }
  } finally {
    if ($sr) { $sr.Dispose() }
    if ($fs) { $fs.Dispose() }
    Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
  }
  try {
    if (-not $p.HasExited) { [void]$p.WaitForExit(1000) }
    if ($p.HasExited -and -not $script:lastWingetTimedOut) { $script:lastWingetExit = $p.ExitCode }
    $p.Dispose()
  } catch { }
  return $all.ToArray()
}
function Show-WingetLine([string]$l) {
  $t = $l.Trim()
  if ($t.Length -lt 3) { return }
  if ($t -match '[\u2588\u2592\u2591]') { return }
  if ($t -match '^[\d\.,]+\s*([KMG]B|B)\s*/') { return }
  if ($t -match '^\d+\s*%$') { return }
  if ($t -match '^[\-\\\|/\s]+$') { return }
  Say ('  ' + $t)
}

# 3010 = ERROR_SUCCESS_REBOOT_REQUIRED
# 0x8A150109 = APPINSTALLER_CLI_ERROR_INSTALL_REBOOT_REQUIRED_TO_FINISH
function Test-WingetRebootExit($code) {
  if ($null -eq $code) { return $false }
  try {
    $u = [uint32](([int64]$code) -band [int64]0xFFFFFFFFL)
    return ($u -eq [uint32]3010 -or $u -eq [uint32]0x8A150109L)
  } catch { return $false }
}

function Test-PackageNeedsReboot($id) {
  if (-not $id) { return $false }
  $id = [string]$id
  if ($id -like 'namazso.PawnIO*') { return $true }
  if ($id -like 'Microsoft.VCRedist.*') { return $true }
  if ($id -like 'Microsoft.DotNet.*') { return $true }
  return $false
}

function Test-AppOnlyRestartLine([string]$line) {
  if ($line -notmatch '(?i)restart|reboot') { return $false }
  if ($line -match '(?i)(computer|system|windows|machine|device|\bpc\b)') { return $false }
  if ($line -match '(?i)reboot required') { return $false }
  if ($line -match '(?i)restart the (application|app)\b') { return $true }
  if ($line -match '(?i)restart .+ to (complete|finish)') { return $true }
  return $false
}

function Get-UpdateRestartKind($lines, $exitCodes, $packageIds) {
  $machine = $false
  $app = $false
  foreach ($c in @($exitCodes)) {
    if (Test-WingetRebootExit $c) { $machine = $true }
  }
  foreach ($ln in @($lines)) {
    if ($ln -notmatch '(?i)restart|reboot') { continue }
    if (Test-AppOnlyRestartLine $ln) { $app = $true } else { $machine = $true }
  }
  foreach ($id in @($packageIds)) {
    if (Test-PackageNeedsReboot $id) { $machine = $true }
  }
  if (Test-PendingReboot) { $machine = $true }
  if ($machine) { return 'machine' }
  if ($app) { return 'app' }
  return $null
}

function Show-UpdateRestartNotice($kind) {
  if ($kind -eq 'machine') {
    $msg = 'Restart recommended: some updates finish after a restart. Save your stuff and restart when it''s convenient.'
    Say $msg
    if (Confirm-Action 'Restart recommended' "Some updates need a restart to finish.`r`n`r`nSave your work first. You can also restart later." @() 'Restart in 30 seconds' $true 'Restart later') {
      Say 'Restarting in 30 seconds. (To cancel, run: shutdown /a)'
      & shutdown.exe /r /t 30 /c "Silo Cleaner: restarting to finish updates." | Out-Null
    } else {
      Say 'Restart skipped for now. Restart whenever it''s convenient.'
    }
  } elseif ($kind -eq 'app') {
    $msg = 'Some apps may need to be closed and opened again to finish updating.'
    Say $msg
    Tell $msg
  }
}


function Get-VersionMajor([string]$s) {
  if (-not $s) { return $null }
  $t = $s.Trim()
  if ($t -eq '' -or $t -match '^(?i)unknown' -or $t.StartsWith('<')) { return $null }
  $m = [regex]::Match($t, '^\D*(\d+)')
  [int64]$n = 0
  if ($m.Success -and [int64]::TryParse($m.Groups[1].Value, [ref]$n)) { return $n }
  return $null
}

function Test-BogusWingetUpdate($id, $name, $ver, $avail) {
  $vt = ''
  $at = ''
  if ($ver) { $vt = ([string]$ver).Trim() }
  if ($avail) { $at = ([string]$avail).Trim() }
  if ($vt -eq '' -or $vt -match '^(?i)unknown' -or $vt.StartsWith('<')) { return $true }
  if ($at -eq '' -or $at -match '^(?i)unknown' -or $at.StartsWith('<')) { return $true }
  $im = Get-VersionMajor $vt
  $am = Get-VersionMajor $at
  if ($null -eq $im -or $null -eq $am) { return $false }
  if ($im -gt $am) { return $true }
  if ($im -gt 0 -and $am -gt ($im * 3)) { return $true }
  return $false
}

# winget ids only use these characters. Anything else (for example an id cut short with "...")
# can't be passed safely to the command line.
function Test-WingetId([string]$id) { return ($id -match '^[\p{L}\p{Nd}_][\p{L}\p{Nd}._+\-]*$') }

function Get-WingetUpdates {
  $script:wingetCheckFailed = $false
  $wg = Get-WingetPath
  if (-not $wg) { return $null }
  $lines = @(Invoke-Winget 'upgrade --accept-source-agreements --disable-interactivity' 180 $false)
  $res = ConvertFrom-WingetTable $lines
  if ($null -eq $res) {
    # No table. winget exits 0 (or "no applications found") when everything is current.
    $code = $script:lastWingetExit
    $none = $false
    if ($null -ne $code) { $none = @(0, 0x8A150014L, 0x8A15002BL) -contains (([int64]$code) -band [int64]0xFFFFFFFFL) }
    if (-not $none) { $script:wingetCheckFailed = $true }
    return ,@()
  }
  return ,$res
}

# Reads the first table in winget's output. Returns $null when there is no table.
function ConvertFrom-WingetTable($lines) {
  $lines = @($lines)
  $hi = -1
  for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match '^\s*Name\s+Id\s+Version\s+Available') { $hi = $i; break } }
  $res = New-Object System.Collections.ArrayList
  if ($hi -ge 0) {
    $h = $lines[$hi]
    $idI  = [regex]::Match($h, '\bId\b').Index
    $verI = [regex]::Match($h, '\bVersion\b').Index
    $avI  = [regex]::Match($h, '\bAvailable\b').Index
    $srcM = [regex]::Match($h, '\bSource\b')
    $srcI = -1; if ($srcM.Success) { $srcI = $srcM.Index }
  } else {
    # Other display languages: the header is the line above the dashes, columns in the same order.
    for ($i = 1; $i -lt $lines.Count; $i++) { if ($lines[$i] -match '^-{10,}\s*$') { $hi = $i - 1; break } }
    if ($hi -lt 0) { return $null }
    $cols = [regex]::Matches([string]$lines[$hi], '\S+')
    if ($cols.Count -lt 4 -or $cols.Count -gt 5) { return $null }
    $idI = $cols[1].Index; $verI = $cols[2].Index; $avI = $cols[3].Index
    $srcI = -1; if ($cols.Count -eq 5) { $srcI = $cols[4].Index }
  }
  $rows = 0
  for ($i = $hi + 2; $i -lt $lines.Count; $i++) {
    $ln = [string]$lines[$i]
    if ($ln -match '^\s*\d+\s+upgrades?\s+available') { break }
    if ($ln.Trim() -eq '') { if ($rows -gt 0) { break } else { continue } }
    if ($ln.Length -lt $verI) { if ($rows -gt 0) { break } else { continue } }
    if ($rows -gt 0 -and $ln.Length -le $avI) { break }
    $rows++
    $name = $ln.Substring(0, $idI).Trim()
    $id   = $ln.Substring($idI, $verI - $idI).Trim()
    $ver  = ''; $avail = ''; $src = ''
    if ($ln.Length -gt $verI) {
      $endV = $ln.Length; if ($avI -lt $endV) { $endV = $avI }
      $ver = $ln.Substring($verI, $endV - $verI).Trim()
    }
    if ($ln.Length -gt $avI) {
      $endA = $ln.Length; if ($srcI -gt $avI -and $srcI -lt $endA) { $endA = $srcI }
      $avail = $ln.Substring($avI, $endA - $avI).Trim()
    }
    if ($srcI -ge 0 -and $ln.Length -gt $srcI) { $src = $ln.Substring($srcI).Trim() }
    if (-not $id) { continue }
    if ($id -match 'Steam App [0-9]+$' -or $name -match '^Steam App [0-9]+$') { continue }
    if (-not (Test-WingetId $id)) { continue }
    if (Test-BogusWingetUpdate $id $name $ver $avail) { continue }
    [void]$res.Add([pscustomobject]@{ Name=$name; Id=$id; Version=$ver; Available=$avail; Source=$src })
  }
  return ,($res.ToArray())
}

# ====================================================================
#  DRIVERS (read only)
# ====================================================================
function Get-DriverList {
  try {
    $d = Get-CimInstance Win32_PnPSignedDriver -ErrorAction Stop | Where-Object {
      $_.DeviceClass -eq 'DISPLAY' -or ($_.DeviceClass -eq 'SYSTEM' -and ($_.Manufacturer -match 'AMD|Advanced Micro Devices' -or $_.DeviceName -match 'AMD'))
    } | Sort-Object DeviceClass, DeviceName
    return @($d)
  } catch { return @() }
}

# ====================================================================
#  TOOLS: installed apps
# ====================================================================
function Get-InstalledApps {
  $seen = @{}
  $res = New-Object System.Collections.ArrayList
  foreach ($r in $UninstRoots) {
    $k = Open-RegKey (Get-Hive $r.Hive) $r.Path
    if (-not $k) { continue }
    foreach ($n in $k.GetSubKeyNames()) {
      $sk = Open-RegKey $k $n; if (-not $sk) { continue }
      $dn = [string]$sk.GetValue('DisplayName'); $us = [string]$sk.GetValue('UninstallString')
      if ($dn -and $us -and $sk.GetValue('SystemComponent') -ne 1 -and -not $sk.GetValue('ParentKeyName')) {
        $ver = [string]$sk.GetValue('DisplayVersion')
        $key = ([string]$dn) + '|' + $ver
        if (-not $seen.ContainsKey($key)) {
          $seen[$key] = 1
          [int64]$sz = 0; $es = $sk.GetValue('EstimatedSize')
          if ($es -and [int64]::TryParse([string]$es, [ref]$sz) -and $sz -gt 0 -and $sz -lt 1TB) { $sz = $sz * 1KB } else { $sz = 0 }
          [void]$res.Add([pscustomobject]@{ Name=[string]$dn; Publisher=[string]$sk.GetValue('Publisher'); Size=$sz; Version=$ver; Uninstall=[string]$us })
        }
      }
      $sk.Close()
    }
    $k.Close()
  }
  return @($res.ToArray() | Sort-Object Name)
}

# ====================================================================
#  SLEEP / ECO / STOP (apps running right now)
# ====================================================================
$SleepFile = Join-Path $AppDir 'sleeping.json'
$script:sleepState = @{}     # pid -> @{ Pid; Start; Name }  (apps we put to sleep)
$script:ecoState = @{}       # pid -> original priority name (apps we put in Eco mode)
$script:ownChain = $null
$script:descCache = @{}
$script:sleepHidden = 0
$SleepProtectRx = '^(System|Idle|Registry|Memory Compression|Secure System|smss|csrss|wininit|winlogon|services|lsass|lsaiso|svchost|dwm|explorer|fontdrvhost|sihost|ctfmon|RuntimeBroker|SearchHost|SearchApp|SearchIndexer|SearchUI|StartMenuExperienceHost|ShellExperienceHost|TextInputHost|audiodg|conhost|OpenConsole|dllhost|taskhostw|WmiPrvSE|ApplicationFrameHost|LockApp|LogonUI|spoolsv|WUDFHost|dasHost|sppsvc|MsMpEng|MpDefenderCoreService|DefenderSessionHelper|DefenderAiPlatformHost|SecurityHealthHost|ShellHost|AggregatorHost|vmmem.*|MsSense|NisSrv|SecurityHealthService|SecurityHealthSystray|SgrmBroker|smartscreen|powershell|powershell_ise|pwsh|cmd|wscript|cscript|vmmem|vmcompute|CompPkgSrv|backgroundTaskHost|MoUsoCoreWorker|TrustedInstaller|TiWorker|wlanext|Norton.*|NS|nsWscSvc|Aura.*|Avast.*|AVG.*|avp|Kaspersky.*|McAfee.*|mfe.*|mbam.*|bdagent|bdservicehost|Bitdefender.*|grok.*|cursor.*|SiloCleaner.*)$'
$SleepGameRx = '\\steamapps\\common\\|\\Epic Games\\|\\XboxGames\\|\\GOG Games\\|\\GOG Galaxy\\Games\\|\\Riot Games\\|\\Battle\.net\\|\\EA Games\\|\\Origin Games\\|\\Ubisoft Game Launcher\\games\\'

function Initialize-SleepApi {
  if ('SiloSleep' -as [type]) { return }
  Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
[StructLayout(LayoutKind.Sequential)]
public struct SiloPTS { public uint Version; public uint ControlMask; public uint StateMask; }
public static class SiloSleep {
  public const uint SUSPEND = 0x0800;
  public const uint SETINFO = 0x0200;
  public const uint QUERYLTD = 0x1000;
  public const uint TRIM = 0x0500;
  [DllImport("ntdll.dll")] public static extern int NtSuspendProcess(IntPtr h);
  [DllImport("ntdll.dll")] public static extern int NtResumeProcess(IntPtr h);
  [DllImport("kernel32.dll", SetLastError=true)] public static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
  [DllImport("kernel32.dll")] public static extern bool CloseHandle(IntPtr h);
  [DllImport("kernel32.dll", SetLastError=true)] static extern bool SetProcessInformation(IntPtr h, int cls, ref SiloPTS s, int size);
  [DllImport("psapi.dll", SetLastError=true)] public static extern bool EmptyWorkingSet(IntPtr h);
  public static bool SetEco(IntPtr h, bool on) {
    SiloPTS s = new SiloPTS(); s.Version = 1; s.ControlMask = 1; s.StateMask = on ? 1u : 0u;
    return SetProcessInformation(h, 4, ref s, 12);
  }
}
'@
}

function Get-SleepOwnChain {
  if ($script:ownChain) { return $script:ownChain }
  $chain = @{}
  $chain[[int]$PID] = $true
  try {
    $map = @{}
    foreach ($w in @(Get-CimInstance Win32_Process -ErrorAction Stop | Select-Object ProcessId, ParentProcessId)) { $map[[int]$w.ProcessId] = [int]$w.ParentProcessId }
    $cur = [int]$PID
    for ($i = 0; $i -lt 4; $i++) {
      if (-not $map.ContainsKey($cur)) { break }
      $cur = $map[$cur]
      if ($cur -le 4) { break }
      $chain[$cur] = $true
    }
  } catch { }
  $script:ownChain = $chain
  return $chain
}

function Test-SleepProtected([string]$name, [int]$id) {
  if ($name -match $SleepProtectRx) { return $true }
  if ((Get-SleepOwnChain).ContainsKey($id)) { return $true }
  return $false
}

# returns a short reason if sleeping/stopping this app deserves an extra warning, else $null
function Get-SleepWarn([string]$name, [string]$path) {
  if ($name -match '^(steam|steamwebhelper|steamservice)$') { return 'Steam (it runs your games and downloads)' }
  if ($name -match '^discord') { return 'Discord (voice chat)' }
  if ($name -match '^(AMD|Radeon|Realtek|Rtk|RAV|LG|MSI|Nahimic|NV)') { return 'an audio or driver helper (AMD, Realtek, LG, MSI or similar)' }
  if ($path -and $path -match $SleepGameRx) { return 'a game' }
  return $null
}

function Get-ProcStart($p) { try { return [int64]$p.StartTime.ToFileTimeUtc() } catch { return [int64]0 } }

function Save-SleepState {
  try {
    if (-not (Test-Path -LiteralPath $AppDir)) { New-Item -ItemType Directory -Path $AppDir -Force | Out-Null }
    $arr = @()
    foreach ($k in @($script:sleepState.Keys)) {
      $v = $script:sleepState[$k]
      $arr += [pscustomobject]@{ Pid = [int]$v.Pid; Start = [int64]$v.Start; Name = [string]$v.Name }
    }
    if ($arr.Count -eq 0) { Set-Content -LiteralPath $SleepFile -Value '[]' -Encoding UTF8 }
    else { ConvertTo-Json -InputObject $arr | Set-Content -LiteralPath $SleepFile -Encoding UTF8 }
  } catch { }
}

function Load-SleepState {
  $script:sleepState = @{}
  if (-not (Test-Path -LiteralPath $SleepFile)) { return }
  $total = 0
  try {
    $raw = Get-Content -LiteralPath $SleepFile -Raw -ErrorAction Stop
    if (-not $raw -or -not $raw.Trim()) { return }
    # Assign first: in Windows PowerShell 5.1, @($raw | ConvertFrom-Json) nests the whole list
    # as one item, which lost every sleeping app as soon as there were two or more.
    $saved = ConvertFrom-Json -InputObject $raw
    foreach ($o in $saved) {
      if ($null -eq $o) { continue }
      $total++
      try {
        $id = [int]$o.Pid
        $p = Get-Process -Id $id -ErrorAction SilentlyContinue
        if ($p -and $p.ProcessName -eq [string]$o.Name -and [int64]$o.Start -ne 0 -and (Get-ProcStart $p) -eq [int64]$o.Start) {
          $script:sleepState[$id] = @{ Pid = $id; Start = [int64]$o.Start; Name = [string]$o.Name }
        }
      } catch { }
    }
  } catch { }
  if ($total -ne $script:sleepState.Count) { Save-SleepState }
}

function Get-SleepingPids([string]$procName) {
  $r = @()
  foreach ($k in @($script:sleepState.Keys)) {
    if (-not $procName -or $script:sleepState[$k].Name -eq $procName) { $r += [int]$k }
  }
  return $r
}

function Get-GroupPids([string]$procName) {
  $mySess = (Get-Process -Id $PID).SessionId
  return @(Get-Process -ErrorAction SilentlyContinue | Where-Object {
      $_.ProcessName -eq $procName -and $_.SessionId -eq $mySess -and $_.SessionId -ne 0 -and -not (Test-SleepProtected $_.ProcessName $_.Id)
    } | ForEach-Object { [int]$_.Id })
}

# the list: one row per app name, user session only, protected stuff left out
function Get-SleepGroups([int]$sampleMs = 700) {
  Initialize-SleepApi
  $mySess = (Get-Process -Id $PID).SessionId
  $procs = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Id -ne 0 -and $_.SessionId -ne 0 -and $_.SessionId -eq $mySess })
  $c1 = @{}
  foreach ($p in $procs) { try { $c1[[int]$p.Id] = $p.TotalProcessorTime.TotalMilliseconds } catch { } }
  $t1 = [datetime]::UtcNow
  $waited = 0
  while ($waited -lt $sampleMs) { Start-Sleep -Milliseconds 100; $waited += 100; Pump }
  $el = ([datetime]::UtcNow - $t1).TotalMilliseconds
  if ($el -lt 1) { $el = 1 }
  $cores = [Environment]::ProcessorCount
  $by = @{}
  $alive = @{}
  $hidden = 0
  foreach ($p in $procs) {
    $id = [int]$p.Id
    $alive[$id] = $true
    if (Test-SleepProtected $p.ProcessName $id) { $hidden++; continue }
    $key = $p.ProcessName.ToLower()
    if (-not $by.ContainsKey($key)) {
      $by[$key] = @{ Proc = $p.ProcessName; Count = 0; Mem = [int64]0; Cpu = [double]0; Path = ''; Slept = 0; Eco = 0 }
    }
    $e = $by[$key]
    $e.Count++
    try { $p.Refresh(); $e.Mem += [int64]$p.WorkingSet64 } catch { }
    if ($c1.ContainsKey($id)) {
      try { $d = $p.TotalProcessorTime.TotalMilliseconds - $c1[$id]; if ($d -gt 0) { $e.Cpu += $d / ($el * $cores) * 100 } } catch { }
    }
    if (-not $e.Path) { try { $pp = $p.MainModule.FileName; if ($pp) { $e.Path = [string]$pp } } catch { } }
    if ($script:sleepState.ContainsKey($id)) { $e.Slept++ }
    if ($script:ecoState.ContainsKey($id)) { $e.Eco++ }
  }
  $script:sleepHidden = $hidden
  $dropped = $false
  foreach ($k in @($script:sleepState.Keys)) { if (-not $alive.ContainsKey([int]$k)) { $script:sleepState.Remove($k); $dropped = $true } }
  foreach ($k in @($script:ecoState.Keys)) { if (-not $alive.ContainsKey([int]$k)) { $script:ecoState.Remove($k) } }
  if ($dropped) { Save-SleepState }
  $out = @()
  foreach ($key in $by.Keys) {
    $e = $by[$key]
    $nm = $e.Proc
    if ($e.Path) {
      if (-not $script:descCache.ContainsKey($e.Path)) {
        $dsc = ''
        try { $fi = [System.Diagnostics.FileVersionInfo]::GetVersionInfo($e.Path); $dsc = [string]$fi.FileDescription; if (-not $dsc.Trim()) { $dsc = [string]$fi.ProductName } } catch { }
        $script:descCache[$e.Path] = $dsc.Trim()
      }
      if ($script:descCache[$e.Path]) { $nm = $script:descCache[$e.Path] }
    }
    $st = 'Running'
    if ($e.Slept -gt 0 -and $e.Slept -ge $e.Count) { $st = 'Sleeping' }
    elseif ($e.Slept -gt 0) { $st = 'Partly asleep' }
    elseif ($e.Eco -gt 0) { $st = 'Eco' }
    $cpu = [math]::Min([double]100, [double][math]::Round($e.Cpu, 1))
    $out += [pscustomobject]@{ Name = $nm; Proc = $e.Proc; Count = [int]$e.Count; MemMB = [math]::Round($e.Mem / 1MB, 0); Cpu = $cpu; Status = $st; Path = $e.Path }
  }
  return @($out | Sort-Object MemMB -Descending)
}

# Sleep ($true) or wake ($false) these process ids. Never touches protected processes when sleeping.
function Set-SleepPids($ids, [bool]$sleep) {
  Initialize-SleepApi
  $ok = 0; $failed = 0; $skipped = 0
  foreach ($x in @($ids)) {
    $id = [int]$x
    $p = Get-Process -Id $id -ErrorAction SilentlyContinue
    if (-not $p) { $script:sleepState.Remove($id); continue }
    if ($sleep) {
      if (Test-SleepProtected $p.ProcessName $id) { $skipped++; continue }
      if ($script:sleepState.ContainsKey($id)) { continue }
    } else {
      if (-not $script:sleepState.ContainsKey($id)) { continue }
      # Windows reuses process ids; don't touch a different process that got the same number.
      $was = $script:sleepState[$id]
      if ($p.ProcessName -ne $was.Name -or ($was.Start -ne 0 -and (Get-ProcStart $p) -ne $was.Start)) { $script:sleepState.Remove($id); continue }
    }
    $h = [SiloSleep]::OpenProcess([SiloSleep]::SUSPEND, $false, $id)
    if ($h -eq [IntPtr]::Zero) { $failed++; continue }
    $r = -1
    try {
      if ($sleep) { $r = [SiloSleep]::NtSuspendProcess($h) } else { $r = [SiloSleep]::NtResumeProcess($h) }
    } finally { [void][SiloSleep]::CloseHandle($h) }
    if ($r -eq 0) {
      $ok++
      if ($sleep) { $script:sleepState[$id] = @{ Pid = $id; Start = (Get-ProcStart $p); Name = [string]$p.ProcessName } }
      else { $script:sleepState.Remove($id) }
    } else { $failed++ }
  }
  Save-SleepState
  return [pscustomobject]@{ Ok = $ok; Failed = $failed; Skipped = $skipped }
}

# Eco mode = Windows Efficiency mode (EcoQoS + low priority). Normal = put it back.
function Set-EcoPids($ids, [bool]$on) {
  Initialize-SleepApi
  $ok = 0; $failed = 0; $skipped = 0
  foreach ($x in @($ids)) {
    $id = [int]$x
    $p = Get-Process -Id $id -ErrorAction SilentlyContinue
    if (-not $p) { $script:ecoState.Remove($id); continue }
    if ($on -and (Test-SleepProtected $p.ProcessName $id)) { $skipped++; continue }
    $ecoOk = $false
    $hadState = $script:ecoState.ContainsKey($id)
    $h = [SiloSleep]::OpenProcess(([SiloSleep]::SETINFO -bor [SiloSleep]::QUERYLTD), $false, $id)
    if ($h -ne [IntPtr]::Zero) {
      try { $ecoOk = [SiloSleep]::SetEco($h, $on) } catch { $ecoOk = $false } finally { [void][SiloSleep]::CloseHandle($h) }
    }
    $prioOk = $false
    try {
      $cur = [string]$p.PriorityClass
      if ($on) {
        if (-not $script:ecoState.ContainsKey($id)) { if ($cur) { $script:ecoState[$id] = $cur } else { $script:ecoState[$id] = 'Normal' } }
        if ($ecoOk) { $p.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::Idle } else { $p.PriorityClass = [System.Diagnostics.ProcessPriorityClass]::BelowNormal }
      } else {
        $orig = 'Normal'
        if ($script:ecoState.ContainsKey($id)) { $orig = [string]$script:ecoState[$id] }
        if ($script:ecoState.ContainsKey($id) -or $cur -eq 'Idle' -or $cur -eq 'BelowNormal') {
          $p.PriorityClass = [System.Diagnostics.ProcessPriorityClass]$orig
        }
      }
      $prioOk = $true
    } catch { }
    if ($ecoOk -or $prioOk) {
      $ok++
      if ($on) { if (-not $script:ecoState.ContainsKey($id)) { $script:ecoState[$id] = 'Normal' } } else { $script:ecoState.Remove($id) }
    } else {
      $failed++
      if ($on -and -not $hadState) { $script:ecoState.Remove($id) }
    }
  }
  return [pscustomobject]@{ Ok = $ok; Failed = $failed; Skipped = $skipped }
}

# Trim memory = ask Windows to move the app's idle memory out to the page file
function Invoke-TrimPids($ids) {
  Initialize-SleepApi
  [int64]$freed = 0; $ok = 0; $failed = 0
  foreach ($x in @($ids)) {
    $id = [int]$x
    $p = Get-Process -Id $id -ErrorAction SilentlyContinue
    if (-not $p) { continue }
    if (Test-SleepProtected $p.ProcessName $id) { continue }
    [int64]$before = 0; try { $before = [int64]$p.WorkingSet64 } catch { }
    $h = [SiloSleep]::OpenProcess([SiloSleep]::TRIM, $false, $id)
    if ($h -eq [IntPtr]::Zero) { $failed++; continue }
    $r = $false
    try { $r = [SiloSleep]::EmptyWorkingSet($h) } finally { [void][SiloSleep]::CloseHandle($h) }
    if ($r) {
      $ok++
      try { $p.Refresh(); $d = $before - [int64]$p.WorkingSet64; if ($d -gt 0) { $freed += $d } } catch { }
    } else { $failed++ }
  }
  return [pscustomobject]@{ Ok = $ok; Failed = $failed; Freed = $freed }
}

function Test-PidAlive([int]$id, [int64]$start) {
  $p = Get-Process -Id $id -ErrorAction SilentlyContinue
  if (-not $p) { return $false }
  if ($start -ne 0 -and (Get-ProcStart $p) -ne $start) { return $false }
  return $true
}

# Politely ask the app's windows to close, wait, and return the ids that are still running.
function Close-PidsGracefully($ids, [int]$waitMs) {
  $starts = @{}
  foreach ($x in @($ids)) {
    $p = Get-Process -Id ([int]$x) -ErrorAction SilentlyContinue
    if ($p) { $starts[[int]$x] = Get-ProcStart $p }
  }
  [void](Set-SleepPids @($starts.Keys) $false)   # a sleeping app can't answer, wake it first
  foreach ($id in @($starts.Keys)) {
    try {
      $p = Get-Process -Id $id -ErrorAction Stop
      if ($p.MainWindowHandle -ne [IntPtr]::Zero) { [void]$p.CloseMainWindow() }
    } catch { }
  }
  $end = [datetime]::UtcNow.AddMilliseconds($waitMs)
  $left = @()
  do {
    $left = @(@($starts.Keys) | Where-Object { Test-PidAlive $_ $starts[$_] })
    if ($left.Count -eq 0) { break }
    Start-Sleep -Milliseconds 250
    Pump
  } while ([datetime]::UtcNow -lt $end)
  return $left
}

# Force stop (only after the user said yes)
function Stop-PidsForce($ids) {
  $n = 0
  foreach ($x in @($ids)) {
    $id = [int]$x
    $p = Get-Process -Id $id -ErrorAction SilentlyContinue
    if ($p -and (Test-SleepProtected $p.ProcessName $id)) { continue }
    try { if ($p) { Stop-Process -Id $id -Force -ErrorAction Stop; $n++ } } catch { continue }
    $script:sleepState.Remove($id); $script:ecoState.Remove($id)
  }
  Save-SleepState
  return $n
}

# ====================================================================
#  TOOLS: duplicate finder
# ====================================================================
$DupSkipNames = @('$Recycle.Bin', 'RECYCLER', 'System Volume Information', '$WinREAgent', '$WINDOWS.~BT', '$WINDOWS.~WS', '$SysReset', 'Windows.old', 'Config.Msi')
$DupSkipTop = @('Windows', 'Program Files', 'Program Files (x86)', 'ProgramData', 'Recovery', 'PerfLogs')
$DupSkipRoots = @(@($env:WINDIR, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramW6432, $env:ProgramData, $L, $env:APPDATA) |
  Where-Object { $_ } | ForEach-Object { Get-NormPath $_ })
if ($tempSafe) { $DupSkipRoots += Get-NormPath $T }
if ($env:USERPROFILE) { $DupSkipRoots += Get-NormPath (Join-Path $env:USERPROFILE 'AppData') }

# Folders where identical files are normal and deleting one can break Windows or an app.
function Test-ProtectedFolder($p) {
  $x = Get-NormPath ([string]$p)
  foreach ($r in $DupSkipRoots) { if (Test-InFolder $x $r) { return $true } }
  $parts = @($x -split '\\' | Select-Object -Skip 1)
  if ($parts.Count -gt 0 -and $DupSkipTop -contains $parts[0]) { return $true }
  foreach ($part in $parts) { if ($DupSkipNames -contains $part) { return $true } }
  # Other people's AppData, e.g. D:\Users\name\AppData
  if ($x -match '^[A-Za-z]:\\Users\\[^\\]+\\AppData(\\|$)') { return $true }
  return $false
}

# Only fixed drives have a Recycle Bin. Elsewhere "recycle" silently becomes a permanent delete.
function Test-HasRecycleBin([string]$p) {
  try {
    if ($p -notmatch '^[A-Za-z]:\\') { return $false }
    $di = New-Object System.IO.DriveInfo([IO.Path]::GetPathRoot($p))
    return ($di.IsReady -and $di.DriveType -eq 'Fixed')
  } catch { return $false }
}

function Get-FileSha([string]$path) {
  $sha = [System.Security.Cryptography.SHA256]::Create()
  try {
    $fs = [IO.File]::Open($path, 'Open', 'Read', 'ReadWrite')
    try { return [BitConverter]::ToString($sha.ComputeHash($fs)) } finally { $fs.Dispose() }
  } catch { return $null } finally { $sha.Dispose() }
}

# True if the file on disk is still exactly what the scan found.
function Test-DupUnchanged($d) {
  try {
    $fi = New-Object IO.FileInfo($d.Path)
    if (-not $fi.Exists -or $fi.Length -ne $d.Size) { return $false }
    if ($fi.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $false }
    return ($fi.LastWriteTimeUtc.Ticks -eq $d.Stamp)
  } catch { return $false }
}

# ====================================================================
#  -TestScan part 1 (read only numbers)
# ====================================================================
if ($TestScan) {
  Write-Host ('Admin: ' + $isAdmin)
  [int64]$tot = 0
  foreach ($c in $cats) {
    $s = Get-CatSize $c
    if ($c.On) { $tot += $s }
    Write-Host ('  {0,-70} {1,12}  default-ticked={2}' -f $c.Name, (Fmt $s), $c.On)
  }
  Write-Host ('JUNK safe (default-ticked) total: ' + (Fmt $tot))
  $why = Get-WuBusyReason
  if ($why) { Write-Host ('WINDOWS UPDATE busy: ' + $why) } else { Write-Host 'WINDOWS UPDATE busy: no' }
  if (Test-PendingReboot) { Write-Host 'PENDING REBOOT: yes' } else { Write-Host 'PENDING REBOOT: no' }
  $rf = @(Get-RegFindings)
  Write-Host ('REGISTRY findings (rows): ' + $rf.Count)
  $actCount = 0
  foreach ($x in $rf) { $actCount += @($x.Actions).Count }
  Write-Host ('  (values/keys those rows would remove: ' + $actCount + ')')
  foreach ($g in ($rf | Group-Object Kind)) { Write-Host ('  {0}: {1}' -f $g.Name, $g.Count) }
  $rf | Select-Object -First 8 | ForEach-Object { Write-Host ('    e.g. [{0}] {1}  ->  {2}' -f $_.Kind, $_.What, $_.Missing) }
  $si = @(Get-StartupItems)
  Write-Host ('STARTUP items: {0} ({1} on, {2} off)' -f $si.Count, @($si | Where-Object { $_.Enabled }).Count, @($si | Where-Object { -not $_.Enabled }).Count)
  $si | ForEach-Object { Write-Host ('    {0} | {1} | {2}' -f $_.Name, $_.Where, $(if ($_.Enabled) { 'On' } else { 'Off' })) }
  $up = Get-WingetUpdates
  if ($null -eq $up) { Write-Host 'UPDATES: winget not found' } elseif ($script:wingetCheckFailed) { Write-Host ('UPDATES: check failed (exit code ' + $script:lastWingetExit + ')') } else {
    Write-Host ('UPDATES available: ' + @($up).Count)
    @($up) | ForEach-Object { Write-Host ('    {0} [{1}] {2} -> {3}' -f $_.Name, $_.Id, $_.Version, $_.Available) }
  }
  $dr = @(Get-DriverList)
  Write-Host ('DRIVERS listed: ' + $dr.Count)
  $dr | ForEach-Object { Write-Host ('    {0} | {1} | {2}' -f $_.DeviceName, $_.DriverVersion, $_.Manufacturer) }
  $apps = @(Get-InstalledApps)
  Write-Host ('INSTALLED apps listed: ' + $apps.Count)
  $t = Get-AutoTask
  Write-Host ('SCHEDULE task exists: ' + [bool]$t)
  Load-SleepState
  $sg = @(Get-SleepGroups 300)
  Write-Host ('SLEEP tab: ' + $sg.Count + ' app groups listed, ' + $script:sleepHidden + ' system/protected processes hidden, ' + $script:sleepState.Count + ' asleep from last time')
  $sg | Select-Object -First 15 | ForEach-Object { Write-Host ('    {0,-34} {1,-22} procs={2,-3} {3,6} MB  cpu={4,5}%  {5}' -f $_.Name, $_.Proc, $_.Count, $_.MemMB, $_.Cpu, $_.Status) }
  $leak = @($sg | Where-Object { $_.Proc -match $SleepProtectRx })
  Write-Host ('SLEEP protect-list leaks in the list: ' + $leak.Count)
}

# ====================================================================
#  WINDOW
# ====================================================================
$script:regFound = @()
$script:startItems = @()
$script:apps = @()
$script:cancelScan = $false
$script:dupInfo = @{}

# Themed controls. C# 5 only, because Windows PowerShell 5.1 compiles it.
if (-not ('SiloTheme' -as [type])) {
  try {
    Add-Type -ReferencedAssemblies System.Windows.Forms, System.Drawing -ErrorAction Stop -TypeDefinition @'
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Runtime.InteropServices;
using System.Windows.Forms;

public static class SiloTheme {
  public static Color Bg = Hex(0x12151B);
  public static Color Side = Hex(0x0D1015);
  public static Color Surface = Hex(0x1A1E26);
  public static Color Raised = Hex(0x242A35);
  public static Color Hover = Hex(0x2E3542);
  public static Color Border = Hex(0x2B313C);
  public static Color Text = Hex(0xE7EAF0);
  public static Color Muted = Hex(0xA0A8B8);
  public static Color Faint = Hex(0x6E7788);
  public static Color Accent = Hex(0x2DD4BF);
  public static Color AccentHover = Hex(0x5EE6D3);
  public static Color AccentDown = Hex(0x22B8A5);
  public static Color AccentSoft = Hex(0x17383A);
  public static Color OnAccent = Hex(0x062320);
  public static Color Danger = Hex(0xF28B82);
  public static Color DangerSoft = Hex(0x3A2327);
  public static float Scale = 1f;
  public static string IconFont = "Segoe MDL2 Assets";

  public static Color Hex(int v) { return Color.FromArgb(255, (v >> 16) & 255, (v >> 8) & 255, v & 255); }
  public static int S(int v) { return (int)Math.Round(v * Scale); }

  public static void Init() {
    using (Graphics g = Graphics.FromHwnd(IntPtr.Zero)) { Scale = g.DpiX / 96f; }
    if (Scale < 1f) Scale = 1f;
  }

  public static GraphicsPath Round(RectangleF r, float rad) {
    GraphicsPath p = new GraphicsPath();
    float d = Math.Min(rad * 2, Math.Min(r.Width, r.Height));
    if (d <= 1) { p.AddRectangle(r); return p; }
    p.AddArc(r.X, r.Y, d, d, 180, 90);
    p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
    p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
    p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
    p.CloseFigure();
    return p;
  }
  public static void Fill(Graphics g, RectangleF r, float rad, Color c) {
    using (GraphicsPath p = Round(r, rad)) using (SolidBrush b = new SolidBrush(c)) g.FillPath(b, p);
  }
  public static void Stroke(Graphics g, RectangleF r, float rad, Color c) {
    using (GraphicsPath p = Round(r, rad)) using (Pen pen = new Pen(c, 1f)) g.DrawPath(pen, p);
  }
  public static Color Back(Control c) {
    Control p = c.Parent;
    while (p != null && p.BackColor.A < 255) p = p.Parent;
    return p == null ? Bg : p.BackColor;
  }
  public static void DrawCheck(Graphics g, Rectangle r, bool on, bool enabled) {
    SmoothingMode old = g.SmoothingMode;
    g.SmoothingMode = SmoothingMode.AntiAlias;
    RectangleF rf = new RectangleF(r.X + 0.5f, r.Y + 0.5f, r.Width - 1, r.Height - 1);
    if (on) {
      Fill(g, rf, S(4), enabled ? Accent : Faint);
      using (Pen pen = new Pen(OnAccent, Math.Max(1.6f, 1.8f * Scale))) {
        pen.StartCap = LineCap.Round; pen.EndCap = LineCap.Round; pen.LineJoin = LineJoin.Round;
        g.DrawLines(pen, new PointF[] {
          new PointF(r.X + r.Width * 0.26f, r.Y + r.Height * 0.52f),
          new PointF(r.X + r.Width * 0.43f, r.Y + r.Height * 0.69f),
          new PointF(r.X + r.Width * 0.75f, r.Y + r.Height * 0.33f) });
      }
    } else {
      Fill(g, rf, S(4), Bg);
      Stroke(g, rf, S(4), enabled ? Faint : Border);
    }
    g.SmoothingMode = old;
  }

  [DllImport("dwmapi.dll")] static extern int DwmSetWindowAttribute(IntPtr h, int attr, ref int val, int size);
  [DllImport("uxtheme.dll", CharSet = CharSet.Unicode)] static extern int SetWindowTheme(IntPtr h, string app, string idList);

  public static void DarkTitle(Form f) {
    try {
      int on = 1;
      if (DwmSetWindowAttribute(f.Handle, 20, ref on, 4) != 0) DwmSetWindowAttribute(f.Handle, 19, ref on, 4);
      int cap = (Side.B << 16) | (Side.G << 8) | Side.R;
      DwmSetWindowAttribute(f.Handle, 35, ref cap, 4);
    } catch { }
  }
  public static void DarkScroll(Control c) {
    c.HandleCreated += delegate { ApplyDark(c); };
    if (c.IsHandleCreated) ApplyDark(c);
  }
  static void ApplyDark(Control c) { try { SetWindowTheme(c.Handle, "DarkMode_Explorer", null); } catch { } }

  [DllImport("user32.dll")] static extern IntPtr SendMessage(IntPtr h, int msg, IntPtr w, IntPtr l);
  // RichTextBox.ScrollToCaret is unreliable for read-only boxes that don't have focus.
  public static void ScrollToEnd(RichTextBox t) {
    if (t.IsDisposed || !t.IsHandleCreated) return;
    t.Select(t.TextLength, 0);
    SendMessage(t.Handle, 0x0115, (IntPtr)7, IntPtr.Zero);   // WM_VSCROLL, SB_BOTTOM
  }
  public static void ScrollToEndLater(Control host, RichTextBox t) {
    if (host.IsDisposed || !host.IsHandleCreated) return;
    host.BeginInvoke((MethodInvoker)delegate { ScrollToEnd(t); });
  }

  [DllImport("user32.dll")] static extern bool DestroyIcon(IntPtr h);
  public static void DrawLogo(Graphics g, Rectangle r) {
    g.SmoothingMode = SmoothingMode.AntiAlias;
    Fill(g, r, r.Width * 0.28f, Accent);
    float cx = r.X + r.Width / 2f, cy = r.Y + r.Height / 2f, o = r.Width * 0.32f, i = r.Width * 0.09f;
    PointF[] star = {
      new PointF(cx, cy - o), new PointF(cx + i, cy - i), new PointF(cx + o, cy), new PointF(cx + i, cy + i),
      new PointF(cx, cy + o), new PointF(cx - i, cy + i), new PointF(cx - o, cy), new PointF(cx - i, cy - i) };
    using (SolidBrush b = new SolidBrush(OnAccent)) g.FillPolygon(b, star);
  }
  public static Icon MakeIcon() {
    using (Bitmap bmp = new Bitmap(64, 64)) {
      using (Graphics g = Graphics.FromImage(bmp)) { g.Clear(Color.Transparent); DrawLogo(g, new Rectangle(2, 2, 60, 60)); }
      IntPtr h = bmp.GetHicon();
      try { using (Icon tmp = Icon.FromHandle(h)) return (Icon)tmp.Clone(); } finally { DestroyIcon(h); }
    }
  }
}

public class SiloLogo : Control {
  public SiloLogo() { SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer, true); TabStop = false; }
  protected override void OnPaint(PaintEventArgs e) {
    e.Graphics.Clear(SiloTheme.Back(this));
    SiloTheme.DrawLogo(e.Graphics, new Rectangle(0, 0, Width - 1, Height - 1));
  }
}

public class SiloButton : Button {
  public string Kind = "secondary";   // primary, secondary, danger, ghost, nav
  public string Glyph = "";
  bool active, over, down;
  Font glyphFont;

  public SiloButton() {
    SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
    FlatStyle = FlatStyle.Flat; FlatAppearance.BorderSize = 0;
    Cursor = Cursors.Hand; UseMnemonic = false;
  }
  public bool Active { get { return active; } set { active = value; Invalidate(); } }
  const TextFormatFlags Plain = TextFormatFlags.SingleLine | TextFormatFlags.NoPrefix | TextFormatFlags.NoPadding;
  int TextWidth() { return TextRenderer.MeasureText(Text, Font, new Size(int.MaxValue, int.MaxValue), Plain).Width + SiloTheme.S(2); }
  public void FitWidth(int min) {
    int w = TextWidth() + SiloTheme.S(32);
    if (Glyph.Length > 0) w += SiloTheme.S(24);
    Width = Math.Max(SiloTheme.S(min), w);
  }
  protected override void OnMouseEnter(EventArgs e) { over = true; Invalidate(); base.OnMouseEnter(e); }
  protected override void OnMouseLeave(EventArgs e) { over = false; down = false; Invalidate(); base.OnMouseLeave(e); }
  protected override void OnMouseDown(MouseEventArgs e) { down = true; Invalidate(); base.OnMouseDown(e); }
  protected override void OnMouseUp(MouseEventArgs e) { down = false; Invalidate(); base.OnMouseUp(e); }
  protected override void OnEnabledChanged(EventArgs e) { over = false; down = false; Invalidate(); base.OnEnabledChanged(e); }
  protected override void Dispose(bool disposing) { if (disposing && glyphFont != null) glyphFont.Dispose(); base.Dispose(disposing); }

  protected override void OnPaint(PaintEventArgs e) {
    Graphics g = e.Graphics;
    Color back = SiloTheme.Back(this);
    g.Clear(back);
    g.SmoothingMode = SmoothingMode.AntiAlias;
    RectangleF r = new RectangleF(0.5f, 0.5f, Width - 1.5f, Height - 1.5f);
    float rad = SiloTheme.S(7);
    Color fill = SiloTheme.Raised, line = SiloTheme.Border, fg = SiloTheme.Text;
    bool border = true;
    if (Kind == "primary") {
      fill = down ? SiloTheme.AccentDown : over ? SiloTheme.AccentHover : SiloTheme.Accent; fg = SiloTheme.OnAccent; border = false;
    } else if (Kind == "danger") {
      fill = over ? SiloTheme.DangerSoft : SiloTheme.Raised; line = over ? SiloTheme.Danger : SiloTheme.Hex(0x5A3A3E); fg = SiloTheme.Danger;
    } else if (Kind == "dangerfill") {
      fill = over ? SiloTheme.Hex(0xF6A59E) : SiloTheme.Danger; fg = SiloTheme.Hex(0x2A0E0C); border = false;
    } else if (Kind == "ghost") {
      fill = over ? SiloTheme.Raised : back; fg = over ? SiloTheme.Text : SiloTheme.Muted; border = false;
    } else if (Kind == "nav") {
      fill = active ? SiloTheme.AccentSoft : over ? SiloTheme.Surface : back; fg = active ? SiloTheme.Accent : over ? SiloTheme.Text : SiloTheme.Muted; border = false;
    } else {
      fill = down ? SiloTheme.Surface : over ? SiloTheme.Hover : SiloTheme.Raised;
    }
    if (!Enabled && Kind != "nav") { fill = SiloTheme.Surface; line = SiloTheme.Border; fg = SiloTheme.Faint; border = Kind != "ghost"; if (Kind == "ghost") fill = back; }
    SiloTheme.Fill(g, r, rad, fill);
    if (border) SiloTheme.Stroke(g, r, rad, line);
    if (Focused && ShowFocusCues) SiloTheme.Stroke(g, new RectangleF(1.5f, 1.5f, Width - 3.5f, Height - 3.5f), rad, Kind == "primary" ? SiloTheme.Text : SiloTheme.Accent);

    TextFormatFlags tf = TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.NoPrefix | TextFormatFlags.EndEllipsis;
    if (Glyph.Length > 0 && glyphFont == null) glyphFont = new Font(SiloTheme.IconFont, Kind == "nav" ? 12f : 10.5f);
    if (Kind == "nav") {
      if (active) SiloTheme.Fill(g, new RectangleF(0, Height * 0.28f, SiloTheme.S(3), Height * 0.44f), 1.5f, SiloTheme.Accent);
      if (glyphFont != null) TextRenderer.DrawText(g, Glyph, glyphFont, new Rectangle(SiloTheme.S(12), 0, SiloTheme.S(24), Height), fg, tf | TextFormatFlags.HorizontalCenter | TextFormatFlags.NoPadding);
      TextRenderer.DrawText(g, Text, Font, new Rectangle(SiloTheme.S(44), 0, Width - SiloTheme.S(48), Height), active ? SiloTheme.Text : fg, tf | TextFormatFlags.Left);
      return;
    }
    if (glyphFont != null) {
      int tw = TextWidth();
      int gw = SiloTheme.S(18), gap = SiloTheme.S(6);
      int x = Math.Max(SiloTheme.S(6), (Width - (tw + gw + gap)) / 2);
      TextRenderer.DrawText(g, Glyph, glyphFont, new Rectangle(x, 0, gw, Height), fg, tf | TextFormatFlags.HorizontalCenter | TextFormatFlags.NoPadding);
      TextRenderer.DrawText(g, Text, Font, new Rectangle(x + gw + gap, 0, Width - (x + gw + gap), Height), fg, Plain | TextFormatFlags.VerticalCenter | TextFormatFlags.Left);
    } else {
      TextRenderer.DrawText(g, Text, Font, ClientRectangle, fg, Plain | TextFormatFlags.VerticalCenter | TextFormatFlags.HorizontalCenter);
    }
  }
}

public class SiloCard : Panel {
  public SiloCard() {
    SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
    BackColor = SiloTheme.Surface;
  }
  protected override void OnPaintBackground(PaintEventArgs e) {
    e.Graphics.Clear(SiloTheme.Back(this));
    e.Graphics.SmoothingMode = SmoothingMode.AntiAlias;
    RectangleF r = new RectangleF(0.5f, 0.5f, Width - 1.5f, Height - 1.5f);
    SiloTheme.Fill(e.Graphics, r, SiloTheme.S(10), BackColor);
    SiloTheme.Stroke(e.Graphics, r, SiloTheme.S(10), SiloTheme.Border);
  }
}

public class SiloCheck : CheckBox {
  public SiloCheck() {
    SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
    Cursor = Cursors.Hand; UseMnemonic = false; ForeColor = SiloTheme.Text;
  }
  public override Size GetPreferredSize(Size proposed) {
    Size t = TextRenderer.MeasureText(Text, Font);
    return new Size(t.Width + SiloTheme.S(30), Math.Max(t.Height, SiloTheme.S(18)) + SiloTheme.S(10));
  }
  protected override void OnPaint(PaintEventArgs e) {
    e.Graphics.Clear(SiloTheme.Back(this));
    int b = SiloTheme.S(18);
    Rectangle box = new Rectangle(1, (Height - b) / 2, b, b);
    SiloTheme.DrawCheck(e.Graphics, box, Checked, Enabled);
    Rectangle tr = new Rectangle(b + SiloTheme.S(10), 0, Width - b - SiloTheme.S(10), Height);
    TextRenderer.DrawText(e.Graphics, Text, Font, tr, Enabled ? ForeColor : SiloTheme.Faint, TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix | TextFormatFlags.SingleLine);
    if (Focused && ShowFocusCues) using (Pen p = new Pen(SiloTheme.Accent)) e.Graphics.DrawRectangle(p, 0, 0, Width - 1, Height - 1);
  }
}

public class SiloProgress : Control {
  int val = -1; float phase; Timer timer; bool running;
  public SiloProgress() {
    SetStyle(ControlStyles.UserPaint | ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer | ControlStyles.ResizeRedraw, true);
    TabStop = false;
    timer = new Timer(); timer.Interval = 30;
    timer.Tick += delegate { phase += 0.018f; if (phase > 1.3f) phase = -0.3f; Invalidate(); };
  }
  // percent < 0 means "working, length unknown"
  public void Run(int percent) {
    running = true; val = Math.Min(100, percent);
    timer.Enabled = val < 0;
    Invalidate(); Update();
  }
  public void Stop() { running = false; val = -1; timer.Enabled = false; Invalidate(); }
  protected override void Dispose(bool disposing) { if (disposing) timer.Dispose(); base.Dispose(disposing); }
  protected override void OnPaint(PaintEventArgs e) {
    Graphics g = e.Graphics;
    g.Clear(SiloTheme.Back(this));
    g.SmoothingMode = SmoothingMode.AntiAlias;
    RectangleF r = new RectangleF(0, 0, Width - 1, Height - 1);
    SiloTheme.Fill(g, r, Height / 2f, SiloTheme.Raised);
    if (!running) return;
    if (val >= 0) {
      float w = Math.Max(Height, r.Width * val / 100f);
      SiloTheme.Fill(g, new RectangleF(0, 0, w, r.Height), Height / 2f, SiloTheme.Accent);
    } else {
      float x0 = Math.Max(0, phase * r.Width), x1 = Math.Min(r.Width, (phase + 0.3f) * r.Width);
      if (x1 - x0 > 1) SiloTheme.Fill(g, new RectangleF(x0, 0, x1 - x0, r.Height), Height / 2f, SiloTheme.Accent);
    }
  }
}

public class SiloCombo : ComboBox {
  public SiloCombo() {
    DropDownStyle = ComboBoxStyle.DropDownList; FlatStyle = FlatStyle.Flat;
    DrawMode = DrawMode.OwnerDrawFixed; BackColor = SiloTheme.Raised; ForeColor = SiloTheme.Text;
    ItemHeight = SiloTheme.S(26); IntegralHeight = false; MaxDropDownItems = 10;
  }
  protected override void OnDrawItem(DrawItemEventArgs e) {
    bool sel = (e.State & DrawItemState.Selected) != 0 && (e.State & DrawItemState.ComboBoxEdit) == 0;
    using (SolidBrush b = new SolidBrush(sel ? SiloTheme.AccentSoft : SiloTheme.Raised)) e.Graphics.FillRectangle(b, e.Bounds);
    if (e.Index < 0) return;
    Rectangle r = new Rectangle(e.Bounds.X + SiloTheme.S(8), e.Bounds.Y, e.Bounds.Width - SiloTheme.S(8), e.Bounds.Height);
    TextRenderer.DrawText(e.Graphics, GetItemText(Items[e.Index]), Font, r, sel ? SiloTheme.Accent : SiloTheme.Text, TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix | TextFormatFlags.SingleLine);
  }
  protected override void WndProc(ref Message m) {
    base.WndProc(ref m);
    if (m.Msg == 0x000F && IsHandleCreated) {   // WM_PAINT: repaint the closed box in theme colors
      using (Graphics g = Graphics.FromHwnd(Handle)) {
        g.Clear(SiloTheme.Back(this));
        g.SmoothingMode = SmoothingMode.AntiAlias;
        RectangleF r = new RectangleF(0.5f, 0.5f, Width - 1.5f, Height - 1.5f);
        SiloTheme.Fill(g, r, SiloTheme.S(6), Enabled ? SiloTheme.Raised : SiloTheme.Surface);
        SiloTheme.Stroke(g, r, SiloTheme.S(6), Focused ? SiloTheme.Accent : SiloTheme.Border);
        Color fg = Enabled ? SiloTheme.Text : SiloTheme.Faint;
        TextRenderer.DrawText(g, Text, Font, new Rectangle(SiloTheme.S(10), 0, Width - SiloTheme.S(34), Height), fg, TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix | TextFormatFlags.SingleLine | TextFormatFlags.EndEllipsis);
        float cx = Width - SiloTheme.S(15), cy = Height / 2f, d = SiloTheme.S(4);
        using (Pen p = new Pen(SiloTheme.Muted, 1.5f * SiloTheme.Scale)) g.DrawLines(p, new PointF[] { new PointF(cx - d, cy - d / 2), new PointF(cx, cy + d / 2), new PointF(cx + d, cy - d / 2) });
      }
    }
  }
  protected override void OnSelectedIndexChanged(EventArgs e) { base.OnSelectedIndexChanged(e); Invalidate(); }
  protected override void OnGotFocus(EventArgs e) { base.OnGotFocus(e); Invalidate(); }
  protected override void OnLostFocus(EventArgs e) { base.OnLostFocus(e); Invalidate(); }
  protected override void OnDropDownClosed(EventArgs e) { base.OnDropDownClosed(e); Invalidate(); }
}

public class SiloList : ListView {
  string empty = "";
  public bool ClickToCheck = false;
  public int FillColumn = -1;
  public int AccentColumn = -1;
  public bool BandByFirstColumn = false;
  int[] baseW;
  bool fitting;
  Font headFont;
  ImageList spacer;

  public SiloList() {
    View = View.Details; FullRowSelect = true; HideSelection = false; OwnerDraw = true; DoubleBuffered = true;
    BorderStyle = BorderStyle.None; BackColor = SiloTheme.Surface; ForeColor = SiloTheme.Text;
    AllowColumnReorder = false; ShowItemToolTips = true; HeaderStyle = ColumnHeaderStyle.Nonclickable;
    spacer = new ImageList(); spacer.ImageSize = new Size(1, SiloTheme.S(32));
    SmallImageList = spacer;
    SiloTheme.DarkScroll(this);
  }
  public string EmptyText { get { return empty; } set { empty = value ?? ""; Invalidate(); } }

  protected override void Dispose(bool disposing) {
    if (disposing) { spacer.Dispose(); if (headFont != null) headFont.Dispose(); }
    base.Dispose(disposing);
  }

  public void Fit() {
    if (fitting || Columns.Count == 0 || ClientSize.Width <= 0) return;
    int n = Columns.Count;
    int idx = FillColumn < 0 || FillColumn >= n ? n - 1 : FillColumn;
    if (baseW == null || baseW.Length != n) { baseW = new int[n]; for (int i = 0; i < n; i++) baseW[i] = Columns[i].Width; }
    int total = 0; foreach (int b in baseW) total += b;
    int avail = ClientSize.Width;
    // Spare room goes to one column; in a narrow window every column gives up a little.
    double k = avail < total ? Math.Max(0.7, (double)avail / total) : 1.0;
    int[] w = new int[n]; int used = 0;
    for (int i = 0; i < n; i++) { w[i] = (int)(baseW[i] * k); used += w[i]; }
    fits = used <= avail;
    if (used < avail) w[idx] += avail - used;
    fitting = true;
    try {
      // Shrink first, grow last, so the total never briefly exceeds the width.
      for (int i = 0; i < n; i++) if (Columns[i].Width > w[i]) Columns[i].Width = w[i];
      for (int i = 0; i < n; i++) if (Columns[i].Width < w[i]) Columns[i].Width = w[i];
    } finally { fitting = false; }
    if (fits && IsHandleCreated) { try { ShowScrollBar(Handle, 0, false); } catch { } }
  }
  bool fits;
  [DllImport("user32.dll")] static extern bool ShowScrollBar(IntPtr h, int bar, bool show);
  public int RowHeight {
    get { int h = SiloTheme.S(32); if (Items.Count > 0) { try { h = Math.Max(h, GetItemRect(0).Height); } catch { } } return h; }
  }
  bool queued;
  // Resizing a column while the list is still laying out its scrollbars leaves a stray scrollbar.
  public void QueueFit() {
    if (queued || !IsHandleCreated || IsDisposed) return;
    queued = true;
    BeginInvoke((MethodInvoker)delegate { queued = false; if (!IsDisposed) Fit(); });
  }
  protected override void OnClientSizeChanged(EventArgs e) { base.OnClientSizeChanged(e); QueueFit(); }
  protected override void OnHandleCreated(EventArgs e) { base.OnHandleCreated(e); Fit(); QueueFit(); }
  protected override void OnVisibleChanged(EventArgs e) { base.OnVisibleChanged(e); if (Visible) { Fit(); QueueFit(); } }

  protected override void OnDrawColumnHeader(DrawListViewColumnHeaderEventArgs e) {
    if (headFont == null) headFont = new Font("Segoe UI Semibold", 9f);
    using (SolidBrush b = new SolidBrush(SiloTheme.Raised)) e.Graphics.FillRectangle(b, e.Bounds);
    using (Pen p = new Pen(SiloTheme.Border)) e.Graphics.DrawLine(p, e.Bounds.Left, e.Bounds.Bottom - 1, e.Bounds.Right, e.Bounds.Bottom - 1);
    TextRenderer.DrawText(e.Graphics, e.Header.Text, headFont, Cell(e.Bounds, e.ColumnIndex), SiloTheme.Muted, Flags(e.ColumnIndex));
  }
  Rectangle Cell(Rectangle b, int col) {
    int left = SiloTheme.S(12), right = SiloTheme.S(10);
    if (col == 0 && CheckBoxes) left = SiloTheme.S(38);
    return new Rectangle(b.X + left, b.Y, Math.Max(0, b.Width - left - right), b.Height);
  }
  TextFormatFlags Flags(int col) {
    TextFormatFlags f = TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine | TextFormatFlags.NoPrefix | TextFormatFlags.EndEllipsis;
    return f | (Columns[col].TextAlign == HorizontalAlignment.Right ? TextFormatFlags.Right : TextFormatFlags.Left);
  }
  protected override void OnDrawItem(DrawListViewItemEventArgs e) { }
  protected override void OnDrawSubItem(DrawListViewSubItemEventArgs e) {
    Rectangle b = e.Bounds;
    if (e.ColumnIndex == 0) b = new Rectangle(b.X, b.Y, Columns[0].Width, b.Height);
    ListViewItem it = e.Item;
    int band = e.ItemIndex, parsed;
    if (BandByFirstColumn && int.TryParse(it.Text, out parsed)) band = parsed + 1;
    Color back = it.Selected ? SiloTheme.AccentSoft : (band % 2 == 1 ? SiloTheme.Hex(BandByFirstColumn ? 0x20252F : 0x1D222B) : SiloTheme.Surface);
    using (SolidBrush br = new SolidBrush(back)) e.Graphics.FillRectangle(br, b);
    if (e.ColumnIndex == 0) {
      if (it.Selected) using (SolidBrush br = new SolidBrush(SiloTheme.Accent)) e.Graphics.FillRectangle(br, b.X, b.Y, SiloTheme.S(3), b.Height);
      if (CheckBoxes) { int s = SiloTheme.S(16); SiloTheme.DrawCheck(e.Graphics, new Rectangle(b.X + SiloTheme.S(12), b.Y + (b.Height - s) / 2, s, s), it.Checked, Enabled && it.ForeColor.ToArgb() != SiloTheme.Faint.ToArgb()); }
    }
    Color fg = it.ForeColor.ToArgb() != ForeColor.ToArgb() ? it.ForeColor : (e.ColumnIndex == 0 ? SiloTheme.Text : SiloTheme.Muted);
    if (e.ColumnIndex == AccentColumn && it.ForeColor.ToArgb() == ForeColor.ToArgb()) fg = SiloTheme.Accent;
    TextRenderer.DrawText(e.Graphics, e.SubItem.Text, Font, Cell(b, e.ColumnIndex), fg, Flags(e.ColumnIndex));
  }
  protected override void OnItemChecked(ItemCheckedEventArgs e) { base.OnItemChecked(e); Invalidate(e.Item.Bounds); }
  protected override void OnSelectedIndexChanged(EventArgs e) { base.OnSelectedIndexChanged(e); Invalidate(); }

  bool swallowUp;
  protected override void WndProc(ref Message m) {
    if (CheckBoxes && (m.Msg == 0x0201 || m.Msg == 0x0203)) {   // left down / double click
      int lp = unchecked((int)(long)m.LParam);
      Point pt = new Point((short)(lp & 0xFFFF), (short)((lp >> 16) & 0xFFFF));
      ListViewItem it = GetItemAt(pt.X, pt.Y);
      if (it != null) {
        bool onBox = pt.X - it.Bounds.X < SiloTheme.S(36);
        if (onBox || ClickToCheck) {
          Focus();
          if (m.Msg == 0x0201 || !onBox) it.Checked = !it.Checked;
          if (ClickToCheck) { it.Selected = true; it.Focused = true; }
          swallowUp = true;
          return;
        }
        if (m.Msg == 0x0203) return;   // stops the native double-click toggle
      }
    }
    if (m.Msg == 0x0202 && swallowUp) { swallowUp = false; return; }
    base.WndProc(ref m);
    if (m.Msg == 0x000F && Items.Count == 0 && empty.Length > 0) {
      using (Graphics g = Graphics.FromHwnd(Handle)) {
        Rectangle r = new Rectangle(SiloTheme.S(24), SiloTheme.S(28), Math.Max(10, ClientSize.Width - SiloTheme.S(48)), Math.Max(10, ClientSize.Height - SiloTheme.S(36)));
        TextRenderer.DrawText(g, empty, Font, r, SiloTheme.Muted, TextFormatFlags.HorizontalCenter | TextFormatFlags.VerticalCenter | TextFormatFlags.WordBreak | TextFormatFlags.NoPrefix);
      }
    }
  }
}

// A wrapping label whose height follows its width.
public class SiloWrap : Label {
  public SiloWrap() { AutoSize = false; UseMnemonic = false; }
  public void Refit() {
    if (Width <= 0) return;
    int h = 0;
    if (Text.Length > 0) h = TextRenderer.MeasureText(Text, Font, new Size(Math.Max(10, Width - Padding.Horizontal), 0), TextFormatFlags.WordBreak | TextFormatFlags.NoPrefix | TextFormatFlags.TextBoxControl).Height + Padding.Vertical + SiloTheme.S(2);
    if (h != Height) Height = h;
  }
  protected override void OnResize(EventArgs e) { base.OnResize(e); Refit(); }
  protected override void OnTextChanged(EventArgs e) { base.OnTextChanged(e); Refit(); }
  protected override void OnFontChanged(EventArgs e) { base.OnFontChanged(e); Refit(); }
  protected override void OnPaint(PaintEventArgs e) {
    Rectangle r = new Rectangle(Padding.Left, Padding.Top, Width - Padding.Horizontal, Height - Padding.Vertical);
    TextRenderer.DrawText(e.Graphics, Text, Font, r, ForeColor, TextFormatFlags.WordBreak | TextFormatFlags.NoPrefix | TextFormatFlags.TextBoxControl);
  }
}
'@
  } catch {
    $why = 'Silo Cleaner could not build its window: ' + $_.Exception.Message
    if ($TestScan) { Write-Host $why } else { [void][System.Windows.Forms.MessageBox]::Show($why, 'Silo Cleaner') }
    exit 1
  }
}
[SiloTheme]::Init()

function Px([int]$v) { [SiloTheme]::S($v) }
function New-Pad([int]$l, [int]$t, [int]$r, [int]$b) { New-Object System.Windows.Forms.Padding((Px $l), (Px $t), (Px $r), (Px $b)) }
function New-Size([int]$w, [int]$h) { New-Object System.Drawing.Size((Px $w), (Px $h)) }
function Glyph([int]$code) { [string][char]$code }

$fBody  = New-Object System.Drawing.Font('Segoe UI', 10)
$fSmall = New-Object System.Drawing.Font('Segoe UI', 9)
$fBold  = New-Object System.Drawing.Font('Segoe UI Semibold', 10)
$fHead  = New-Object System.Drawing.Font('Segoe UI Semibold', 11.5)
$fTitle = New-Object System.Drawing.Font('Segoe UI Semibold', 18)
$fBig   = New-Object System.Drawing.Font('Segoe UI Semibold', 17)
$fMono  = New-Object System.Drawing.Font('Consolas', 9.5)

# ---------- building blocks ----------
function New-Btn($text, [string]$kind = 'secondary', [int]$glyph = 0) {
  $b = New-Object SiloButton
  $b.Text = $text; $b.Kind = $kind; $b.Font = $fBold
  if ($glyph) { $b.Glyph = Glyph $glyph }
  $b.Height = Px 36
  $b.Margin = New-Pad 0 0 8 8
  $b.FitWidth(88)
  return $b
}

function New-Label($text, $font = $fBody, $color = $null) {
  $l = New-Object System.Windows.Forms.Label
  $l.Text = $text; $l.Font = $font; $l.UseMnemonic = $false; $l.AutoSize = $true
  $l.ForeColor = $(if ($color) { $color } else { [SiloTheme]::Text })
  $l.BackColor = [System.Drawing.Color]::Transparent
  return $l
}
function New-Wrap($text, $color = $null, $font = $fBody) {
  $l = New-Object SiloWrap
  $l.Font = $font; $l.ForeColor = $(if ($color) { $color } else { [SiloTheme]::Muted })
  $l.BackColor = [System.Drawing.Color]::Transparent
  $l.Dock = 'Top'; $l.Text = $text
  return $l
}
function New-InfoLabel($text) {
  $l = New-Label $text $fBody ([SiloTheme]::Muted)
  $l.Margin = New-Pad 4 9 8 0
  return $l
}
function New-Flow {
  $f = New-Object System.Windows.Forms.FlowLayoutPanel
  $f.Dock = 'Top'; $f.AutoSize = $true; $f.AutoSizeMode = 'GrowAndShrink'; $f.WrapContents = $true
  $f.Padding = New-Pad 0 0 0 6; $f.Margin = New-Pad 0 0 0 0
  return $f
}
function New-Gap([int]$h) { $p = New-Object System.Windows.Forms.Panel; $p.Dock = 'Top'; $p.Height = Px $h; return $p }

# Docking is applied from the last control added to the first, so pass them outermost first.
function Add-Docked($parent, $fill, $outer) {
  if ($fill) { $fill.Dock = 'Fill'; $parent.Controls.Add($fill) }
  $arr = @($outer)
  for ($i = $arr.Count - 1; $i -ge 0; $i--) { if ($arr[$i]) { $parent.Controls.Add($arr[$i]) } }
}

function New-Card($inner, [int]$pad = 8) {
  $c = New-Object SiloCard
  $c.Padding = New-Pad $pad $pad $pad $pad
  if ($inner) { $inner.Dock = 'Fill'; $c.Controls.Add($inner) }
  return $c
}

function New-Page($title, $intro, [int]$glyph) {
  $pg = New-Object System.Windows.Forms.Panel
  $pg.Dock = 'Fill'; $pg.BackColor = [SiloTheme]::Bg; $pg.Padding = New-Pad 28 22 28 16; $pg.Visible = $false
  $head = New-Label $title $fTitle
  $head.AutoSize = $false; $head.Dock = 'Top'; $head.Height = Px 44
  $lbl = New-Wrap $intro
  $lbl.Padding = New-Pad 3 0 0 0
  $flow = New-Flow
  return @{ Title = $title; Glyph = $glyph; Page = $pg; Flow = $flow; Top = @($head, $lbl, (New-Gap 16), $flow) }
}
function Set-Body($pg, $ctrl, $extra = @()) { Add-Docked $pg.Page $ctrl (@($pg.Top) + @($extra)) }

# cols: @(name, width[, 'r' for right-aligned]). $fill is the column that takes spare room.
function New-Lv($cols, [bool]$checks, [string]$empty = '', [int]$fill = -1) {
  $lv = New-Object SiloList
  $lv.Font = $fBody; $lv.CheckBoxes = $checks; $lv.Dock = 'Fill'; $lv.EmptyText = $empty; $lv.FillColumn = $fill
  foreach ($c in $cols) {
    $h = $lv.Columns.Add([string]$c[0], (Px $c[1]))
    if ($c.Count -gt 2 -and $c[2] -eq 'r') { $h.TextAlign = 'Right' }
  }
  return $lv
}
function New-Row($cells, $tag = $null) {
  $it = New-Object System.Windows.Forms.ListViewItem([string]$cells[0])
  for ($i = 1; $i -lt $cells.Count; $i++) { [void]$it.SubItems.Add([string]$cells[$i]) }
  $it.Tag = $tag
  $long = @($cells | ForEach-Object { [string]$_ } | Where-Object { $_.Length -gt 40 })
  if ($long.Count -gt 0) { $it.ToolTipText = $long -join "`n" }
  return $it
}

function New-TextArea($font = $fMono) {
  # A RichTextBox only shows its scrollbar when there is something to scroll.
  $t = New-Object System.Windows.Forms.RichTextBox
  $t.ReadOnly = $true; $t.ScrollBars = 'Vertical'; $t.BorderStyle = 'None'; $t.DetectUrls = $false
  $t.BackColor = [SiloTheme]::Surface; $t.ForeColor = [SiloTheme]::Text; $t.Font = $font; $t.TabStop = $false
  [SiloTheme]::DarkScroll($t)
  return $t
}

function New-PathLabel($text) {
  $l = New-Label $text $fSmall ([SiloTheme]::Muted)
  $l.AutoSize = $false; $l.Dock = 'Top'; $l.Height = Px 26; $l.AutoEllipsis = $true; $l.Padding = New-Pad 3 0 0 0
  return $l
}

# ---------- main window ----------
$form = New-Object System.Windows.Forms.Form
$form.Text = 'Silo Cleaner'
$form.AutoScaleMode = 'None'
$form.Font = $fBody
$form.BackColor = [SiloTheme]::Bg; $form.ForeColor = [SiloTheme]::Text
$wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$form.MinimumSize = New-Object System.Drawing.Size([Math]::Min((Px 980), $wa.Width), [Math]::Min((Px 640), $wa.Height))
$form.Size = New-Object System.Drawing.Size([Math]::Min((Px 1180), $wa.Width), [Math]::Min((Px 800), $wa.Height))
$form.StartPosition = 'CenterScreen'
try { $form.Icon = [SiloTheme]::MakeIcon() } catch { }
$form.Add_HandleCreated({ [SiloTheme]::DarkTitle($form) })

$side = New-Object System.Windows.Forms.Panel
$side.Dock = 'Left'; $side.Width = Px 224; $side.BackColor = [SiloTheme]::Side

$brand = New-Object System.Windows.Forms.Panel
$brand.Dock = 'Top'; $brand.Height = Px 76
$logo = New-Object SiloLogo
$logo.Size = New-Size 34 34; $logo.Location = New-Object System.Drawing.Point((Px 20), (Px 22))
$brandName = New-Label 'Silo Cleaner' (New-Object System.Drawing.Font('Segoe UI Semibold', 13.5))
$brandName.Location = New-Object System.Drawing.Point((Px 62), (Px 26))
$brand.Controls.Add($logo); $brand.Controls.Add($brandName)

$navHost = New-Object System.Windows.Forms.FlowLayoutPanel
$navHost.FlowDirection = 'TopDown'; $navHost.WrapContents = $false; $navHost.AutoScroll = $true
$navHost.Padding = New-Pad 12 4 0 4
[SiloTheme]::DarkScroll($navHost)
$navHost.Add_ClientSizeChanged({
  $w = [Math]::Min((Px 200), $navHost.ClientSize.Width - (Px 16))
  foreach ($c in $navHost.Controls) { if ($c -is [SiloButton] -and $w -gt 0) { $c.Width = $w } }
})

$adminBox = New-Object System.Windows.Forms.Panel
$adminBox.Dock = 'Bottom'; $adminBox.Height = $(if ($isAdmin) { Px 48 } else { Px 104 }); $adminBox.Padding = New-Pad 22 10 16 12
$adminNote = if ($isAdmin) { [string][char]0x25CF + '  Running as administrator' } else { [string][char]0x25CF + "  Not running as administrator. Items marked 'Needs admin' are skipped. Open Silo Cleaner.bat to fix this." }
$lblAdmin = New-Wrap $adminNote $(if ($isAdmin) { [SiloTheme]::Accent } else { [SiloTheme]::Danger }) $fSmall
$adminBox.Controls.Add($lblAdmin)
Add-Docked $side $navHost @($brand, $adminBox)

$content = New-Object System.Windows.Forms.Panel
$content.BackColor = [SiloTheme]::Bg
$pageHost = New-Object System.Windows.Forms.Panel
Add-Docked $form $content @($side)

# footer: status line, progress bar, activity log
$footer = New-Object System.Windows.Forms.Panel
$footer.Dock = 'Bottom'; $footer.BackColor = [SiloTheme]::Side; $footer.Padding = New-Pad 28 0 28 14
$statusRow = New-Object System.Windows.Forms.Panel
$statusRow.Dock = 'Top'; $statusRow.Height = Px 44
$lblStatus = New-Label 'Ready' $fBody ([SiloTheme]::Text)
$lblStatus.AutoSize = $false; $lblStatus.TextAlign = 'MiddleLeft'; $lblStatus.AutoEllipsis = $true
$btnLog = New-Btn 'Hide activity' 'ghost'
$btnLog.Dock = 'Right'; $btnLog.Margin = New-Pad 0 0 0 0
$btnLog.Width = (Px 120)
$logBtnHost = New-Object System.Windows.Forms.Panel
$logBtnHost.Dock = 'Right'; $logBtnHost.Width = Px 120; $logBtnHost.Padding = New-Pad 0 7 0 7
$btnLog.Dock = 'Fill'; $logBtnHost.Controls.Add($btnLog)
$barHost = New-Object System.Windows.Forms.Panel
$barHost.Dock = 'Right'; $barHost.Width = Px 240; $barHost.Padding = New-Pad 12 19 12 19
$bar = New-Object SiloProgress
$bar.Dock = 'Fill'; $bar.Visible = $false; $barHost.Controls.Add($bar)
Add-Docked $statusRow $lblStatus @($logBtnHost, $barHost)

$log = New-TextArea
$log.ForeColor = [SiloTheme]::Muted
$logCard = New-Card $log 10
$logCard.Margin = New-Pad 0 0 0 0
Add-Docked $footer $logCard @($statusRow)
$script:logOpenH = Px 156; $script:logShutH = Px 46
$footer.Height = $script:logOpenH
function Set-LogOpen([bool]$open) {
  $script:logOpen = $open; $logCard.Visible = $open
  if ($open) { $footer.Height = $script:logOpenH; $btnLog.Text = 'Hide activity'; [SiloTheme]::ScrollToEnd($log) }
  else { $footer.Height = $script:logShutH; $btnLog.Text = 'Show activity' }
}
$script:logChosen = $false
$btnLog.Add_Click({ $script:logChosen = $true; Set-LogOpen (-not $script:logOpen) })
Set-LogOpen ($form.Height -ge (Px 740))
# On short windows the log folds away by itself, until the user picks one.
$form.Add_Resize({
  if ($script:logChosen -or $form.WindowState -eq 'Minimized') { return }
  $want = $form.Height -ge (Px 740)
  if ($want -ne $script:logOpen) { Set-LogOpen $want }
})
Add-Docked $content $pageHost @($footer)
$script:logBox = $log

# ---------- status and progress ----------
$script:lastStatus = 'Ready'
function Set-Status([string]$text) {
  $t = $text.Trim()
  if (-not $t -or $lblStatus.IsDisposed) { return }
  $script:lastStatus = $t
  $lblStatus.Text = $t
}
function Set-Progress([int]$done, [int]$total, [string]$text) {
  if ($bar.IsDisposed) { return }
  if ($text) { Set-Status $text }
  if (-not $script:busy) { return }
  $bar.Visible = $true
  if ($total -gt 0) { $bar.Run([int][Math]::Floor(100.0 * [Math]::Min($done, $total) / $total)) } else { $bar.Run(-1) }
  $lblStatus.Refresh()
}

# ---------- dialogs ----------
# Themed message. $items lists exactly what the action touches. Returns $true only on the action button.
function Show-SiloDialog([string]$title, [string]$text, $items, [string]$yes, [string]$no, [bool]$danger, [string]$note = '') {
  $items = @($items | Where-Object { $null -ne $_ -and "$_" -ne '' })
  $d = New-Object System.Windows.Forms.Form
  try {
    $d.Text = 'Silo Cleaner'; $d.AutoScaleMode = 'None'; $d.Font = $fBody
    $d.BackColor = [SiloTheme]::Bg; $d.ForeColor = [SiloTheme]::Text
    $d.FormBorderStyle = 'FixedDialog'; $d.MaximizeBox = $false; $d.MinimizeBox = $false; $d.ShowInTaskbar = $false; $d.ShowIcon = $false
    $d.StartPosition = $(if ($form.Visible) { 'CenterParent' } else { 'CenterScreen' })
    $d.Add_HandleCreated({ [SiloTheme]::DarkTitle($this) })
    $w = $(if ($items.Count -gt 0) { Px 660 } else { Px 460 })
    $m = Px 24; $inner = $w - 2 * $m; $y = Px 22
    $add = {
      param($s, $font, $color)
      $l = New-Wrap $s $color $font
      $l.Dock = 'None'; $l.Width = $inner; $l.Refit()
      $l.Location = New-Object System.Drawing.Point($m, $y)
      $d.Controls.Add($l)
      return $l.Height
    }
    $y += (& $add $title (New-Object System.Drawing.Font('Segoe UI Semibold', 13.5)) ([SiloTheme]::Text)) + (Px 10)
    if ($text) { $y += (& $add $text $fBody ([SiloTheme]::Muted)) + (Px 12) }
    if ($items.Count -gt 0) {
      # Items are plain text (wrapped, so long paths stay fully readable) or @(text, detail).
      if ($items[0] -is [array]) {
        $box = New-Object SiloList
        $box.Font = $fBody; $box.HeaderStyle = 'None'; $box.MultiSelect = $false; $box.FillColumn = 0; $box.TabStop = $false
        [void]$box.Columns.Add('', (Px 200))
        $box.Columns.Add('', (Px 130)).TextAlign = 'Right'
        foreach ($x in $items) { [void]$box.Items.Add((New-Row @($x[0], $x[1]))) }
        $card = New-Card $box 6
        $card.SetBounds($m, $y, $inner, (Px 300))
        $d.Controls.Add($card)
        $null = $box.Handle
        $h = [Math]::Min((Px 320), ($items.Count * $box.RowHeight) + (Px 14))
      } else {
        $box = New-TextArea $fBody
        $box.Text = ($items -join "`n")
        $card = New-Card $box 14
        $need = [System.Windows.Forms.TextRenderer]::MeasureText($box.Text, $fBody, (New-Object System.Drawing.Size(($inner - (Px 50)), 0)), [System.Windows.Forms.TextFormatFlags]'WordBreak, NoPrefix, TextBoxControl').Height
        $h = [Math]::Min((Px 300), $need + (Px 30))
        $d.Controls.Add($card)
      }
      $card.SetBounds($m, $y, $inner, $h)
      $y += $h + (Px 14)
    }
    if ($note) { $y += (& $add $note $fBody $(if ($danger) { [SiloTheme]::Danger } else { [SiloTheme]::Muted })) + (Px 12) }
    $y += Px 8
    $ok = New-Btn $yes $(if ($danger) { 'dangerfill' } else { 'primary' })
    $ok.DialogResult = 'OK'
    $ok.Location = New-Object System.Drawing.Point(($w - $m - $ok.Width), $y)
    $d.Controls.Add($ok)
    if ($no) {
      $cancel = New-Btn $no
      $cancel.DialogResult = 'Cancel'
      $cancel.Location = New-Object System.Drawing.Point(($ok.Left - (Px 8) - $cancel.Width), $y)
      $d.Controls.Add($cancel)
      $d.CancelButton = $cancel
      # Risky actions start on Cancel, so a stray Enter never deletes anything.
      if ($danger) { $d.ActiveControl = $cancel } else { $d.ActiveControl = $ok; $d.AcceptButton = $ok }
    } else { $d.AcceptButton = $ok; $d.CancelButton = $ok; $d.ActiveControl = $ok }
    $d.ClientSize = New-Object System.Drawing.Size($w, ($y + $ok.Height + (Px 22)))
    $res = if ($form.Visible) { $d.ShowDialog($form) } else { $d.ShowDialog() }
    return ($res -eq 'OK')
  } finally { $d.Dispose() }
}

function Confirm-Action([string]$title, [string]$text, $items, [string]$yes, [bool]$danger = $false, [string]$no = 'Cancel', [string]$note = '') {
  try { return [bool](Show-SiloDialog $title $text $items $yes $no $danger $note) }
  catch {
    $all = @($text) + @($items | Select-Object -First 25 | ForEach-Object { '- ' + (@($_) -join '  ') }) + @($note) | Where-Object { $_ }
    return ([System.Windows.Forms.MessageBox]::Show(($all -join "`r`n"), $title, 'YesNo', 'Warning', 'Button2') -eq 'Yes')
  }
}
function Tell($text, [string]$title = 'Silo Cleaner') {
  try { [void](Show-SiloDialog $title ([string]$text) @() 'OK' '' $false) }
  catch { [void][System.Windows.Forms.MessageBox]::Show([string]$text, $title) }
}

# ---------- running work ----------
$script:actionButtons = New-Object System.Collections.ArrayList
function Run-Busy([scriptblock]$sb, [string]$what = 'Working...') {
  if ($script:busy) { Tell 'Please wait until the current task has finished.' 'Still working'; return }
  $script:busy = $true
  $was = @{}
  foreach ($b in $script:actionButtons) { $was[$b] = $b.Enabled; $b.Enabled = $false }
  $script:afterBusy = @{}
  Set-Status $what; Set-Progress 0 0 ''
  try { & $sb } catch { Say ('Something went wrong: ' + $_.Exception.Message) }
  finally {
    $script:busy = $false
    if (-not $form.IsDisposed) {
      $bar.Stop(); $bar.Visible = $false
      foreach ($b in $script:actionButtons) {
        if ($script:afterBusy.ContainsKey($b)) { $b.Enabled = $script:afterBusy[$b] } else { $b.Enabled = $was[$b] }
      }
      if ($lblStatus.Text -eq $what) { Set-Status 'Ready' }
    }
  }
}
$script:afterBusy = @{}
# Enable or disable an action button, also from inside Run-Busy.
function Set-Enabled($b, [bool]$on) { if ($script:busy) { $script:afterBusy[$b] = $on } else { $b.Enabled = $on } }

function Add-Actions($pg, $ctrls) {
  foreach ($c in $ctrls) {
    $pg.Flow.Controls.Add($c)
    if ($c -is [SiloButton]) { [void]$script:actionButtons.Add($c) }
  }
}

# ---------- 1. Health Check ----------
$pgH = New-Page 'Health Check' 'One click to look at your PC: junk files, programs that start with Windows, and apps that have updates. Checking changes nothing.' 0xE95E
$btnHCheck = New-Btn 'Check my PC' 'primary' 0xE721
$btnHFix = New-Btn 'Clean safe junk...' 'secondary' 0xEA99
$btnHFix.Enabled = $false
$btnHShortcut = New-Btn 'Create desktop shortcut' 'ghost' 0xE71B
Add-Actions $pgH @($btnHCheck, $btnHFix, $btnHShortcut)

$statRow = New-Object System.Windows.Forms.TableLayoutPanel
$statRow.Dock = 'Top'; $statRow.Height = Px 112; $statRow.ColumnCount = 4; $statRow.RowCount = 1
[void]$statRow.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 100)))
function New-Stat([string]$caption, [int]$col) {
  [void]$statRow.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 25)))
  $c = New-Card $null 0
  $c.Padding = New-Pad 16 12 12 10; $c.Dock = 'Fill'
  $c.Margin = New-Pad 0 0 $(if ($col -lt 3) { 12 } else { 0 }) 14
  $cap = New-Label $caption $fSmall ([SiloTheme]::Muted); $cap.AutoSize = $false; $cap.Dock = 'Top'; $cap.Height = Px 20
  $val = New-Label ([string][char]0x2014) $fBig; $val.AutoSize = $false; $val.Dock = 'Top'; $val.Height = Px 34; $val.AutoEllipsis = $true
  $sub = New-Label 'Not checked yet' $fSmall ([SiloTheme]::Faint); $sub.AutoSize = $false; $sub.AutoEllipsis = $true
  Add-Docked $c $sub @($cap, $val)
  $statRow.Controls.Add($c, $col, 0)
  return @{ Value = $val; Sub = $sub }
}
$stJunk = New-Stat 'Safe junk' 0
$stBin = New-Stat 'Recycle Bin' 1
$stStart = New-Stat 'Startup apps on' 2
$stUpd = New-Stat 'App updates' 3
function Set-Stat($st, [string]$v, [string]$s) { $st.Value.Text = $v; $st.Sub.Text = $s; $st.Sub.ForeColor = [SiloTheme]::Muted }

$lblHFix = New-Wrap "'Clean safe junk' removes temp files, old update downloads and crash reports after you confirm. It then asks separately before emptying the Recycle Bin. Browsers, cookies and game caches are never touched." ([SiloTheme]::Muted) $fSmall
$lblHFix.Padding = New-Pad 3 0 0 12

$txtH = New-TextArea $fBody
Set-Body $pgH (New-Card $txtH 18) @($statRow, $lblHFix)

function Add-HText([string]$text, [string]$style = 'body') {
  $txtH.SelectionStart = $txtH.TextLength; $txtH.SelectionLength = 0
  switch ($style) {
    'head' { $txtH.SelectionFont = $fHead; $txtH.SelectionColor = [SiloTheme]::Accent }
    'item' { $txtH.SelectionFont = $fBody; $txtH.SelectionColor = [SiloTheme]::Muted; $text = '    ' + $text }
    'strong' { $txtH.SelectionFont = $fBold; $txtH.SelectionColor = [SiloTheme]::Text }
    default { $txtH.SelectionFont = $fBody; $txtH.SelectionColor = [SiloTheme]::Text }
  }
  $txtH.SelectedText = $text + "`n"
}
Add-HText 'Ready when you are' 'head'
Add-HText 'Press "Check my PC" to see what can be cleaned. Nothing is removed until you choose to clean and confirm.'

# ---------- 2. Custom Clean ----------
$pgC = New-Page 'Custom Clean' "Tick what you want removed, scan to see sizes, then clean. Privacy items start unticked. Removing cookies signs you out of websites. Open browsers are skipped. Firefox history isn't offered because Firefox keeps it in the same file as your bookmarks." 0xEA99
$btnCScan = New-Btn 'Scan sizes' 'primary' 0xE721
$btnCClean = New-Btn 'Clean ticked...' 'danger' 0xE74D
$lblCTotal = New-InfoLabel ''
Add-Actions $pgC @($btnCScan, $btnCClean, $lblCTotal)
$list = New-Lv @(@('Item', 380), @('Type', 130), @('Size', 120, 'r')) $true '' 0
$list.ClickToCheck = $true; $list.MultiSelect = $false
$script:catSizes = @{}
function Get-CatKind($c) {
  if ($c.Blocked) { return 'Blocked' }
  if ($c.Admin -and -not $isAdmin) { return 'Needs admin' }
  if ($c.Priv) { return 'Privacy' }
  if ($c.Special -eq 'recycle') { return 'Permanent' }
  if ($c.On) { return 'Safe junk' }
  return 'Cache'
}
for ($k = 0; $k -lt $cats.Count; $k++) {
  $c = $cats[$k]
  $it = New-Row @(($c.Name -replace '^\[Privacy\] ', ''), (Get-CatKind $c), '') $k
  $it.Checked = [bool]$c.On
  if ($c.Blocked -or ($c.Admin -and -not $isAdmin)) { $it.ForeColor = [SiloTheme]::Faint }
  [void]$list.Items.Add($it)
}
Set-Body $pgC (New-Card $list)

# ---------- 3. Registry ----------
$pgR = New-Page 'Registry' "Looks only for leftovers that point to programs that are gone. Nothing is ticked until you tick it, and every key is backed up to $BackupDir before it is removed." 0xE8F1
$btnRScan = New-Btn 'Scan registry' 'primary' 0xE721
$btnRAll = New-Btn 'Tick all' 'secondary' 0xE8B3
$btnRFix = New-Btn 'Remove ticked...' 'danger' 0xE74D
$btnRRestore = New-Btn 'Restore backup...' 'secondary' 0xE7A7
$btnROpen = New-Btn 'Open backups folder' 'ghost' 0xE838
Add-Actions $pgR @($btnRScan, $btnRAll, $btnRFix, $btnRRestore, $btnROpen)
$lvR = New-Lv @(@('What', 190), @('Kind', 260), @('Missing file', 210), @('Where', 190)) $true 'Press "Scan registry" to look for leftover entries. Scanning changes nothing.' 2
Set-Body $pgR (New-Card $lvR)

# ---------- 4. Startup ----------
$pgS = New-Page 'Startup' "Programs that start with Windows. Select one or more and turn off the ones you don't need for a faster boot. This uses the same switch as Task Manager: it can be undone and nothing is deleted." 0xE7E8
$btnSDisable = New-Btn 'Turn off selected' 'primary' 0xE711
$btnSEnable = New-Btn 'Turn on selected' 'secondary' 0xE73E
$btnSRefresh = New-Btn 'Refresh list' 'ghost' 0xE72C
Add-Actions $pgS @($btnSDisable, $btnSEnable, $btnSRefresh)
$lvS = New-Lv @(@('Name', 210), @('Status', 80), @('Where', 190), @('Command', 200)) $false 'No startup programs found.'
$lvS.MultiSelect = $true; $lvS.AccentColumn = 1
Set-Body $pgS (New-Card $lvS)

# ---------- 4b. Sleep ----------
$pgSl = New-Page 'Sleep' "Sleep freezes an app so it uses no CPU until you wake it. It looks frozen meanwhile and keeps its memory unless you also trim it. Eco keeps the app running at low priority. Stop closes it. If you don't need an app, stopping it or turning it off under Startup is better. System and security programs are never listed." 0xE708
$btnSlSleep = New-Btn 'Sleep' 'primary' 0xE708
$btnSlWake = New-Btn 'Wake' 'secondary'
$btnSlEco = New-Btn 'Eco mode' 'secondary'
$btnSlNormal = New-Btn 'Normal mode' 'secondary'
$btnSlTrim = New-Btn 'Trim memory' 'secondary'
$btnSlStop = New-Btn 'Stop apps...' 'danger' 0xE71A
$btnSlWakeAll = New-Btn 'Wake all' 'ghost'
$btnSlRefresh = New-Btn 'Refresh list' 'ghost'
foreach ($b in $btnSlSleep, $btnSlWake, $btnSlEco, $btnSlNormal, $btnSlTrim, $btnSlStop, $btnSlWakeAll, $btnSlRefresh) { $b.FitWidth(64); $b.Width -= Px 8; $b.Margin = New-Pad 0 0 6 8 }
Add-Actions $pgSl @($btnSlSleep, $btnSlWake, $btnSlEco, $btnSlNormal, $btnSlTrim, $btnSlStop, $btnSlWakeAll, $btnSlRefresh)
$lblSl = New-PathLabel 'Tick apps in the list. The buttons above act on the ticked apps.'
$lvSl = New-Lv @(@('App', 220), @('Process', 150), @('Count', 80, 'r'), @('Memory MB', 110, 'r'), @('CPU %', 80, 'r'), @('Status', 120)) $true 'No apps to show.' 0
Set-Body $pgSl (New-Card $lvSl) @($lblSl)

# ---------- 5. Software Updater ----------
$pgU = New-Page 'Software Updater' "Checks for app updates with winget, the updater built into Windows. Tick the apps you want, then install. Steam games are left out because Steam updates them itself." 0xE895
$btnUCheck = New-Btn 'Check for updates' 'primary' 0xE72C
$btnUAll = New-Btn 'Tick all' 'secondary' 0xE8B3
$btnUGo = New-Btn 'Install ticked updates...' 'secondary' 0xE896
Add-Actions $pgU @($btnUCheck, $btnUAll, $btnUGo)
$lvU = New-Lv @(@('App', 240), @('Package ID', 240), @('Installed', 130), @('New version', 130)) $true 'Press "Check for updates" to see which apps have newer versions.' 0
$lvU.AccentColumn = 3
Set-Body $pgU (New-Card $lvU)

# ---------- 6. Drivers ----------
$pgD = New-Page 'Drivers' "Look-only: your graphics and AMD chipset driver versions. Silo Cleaner never installs drivers. Use the buttons to open AMD's own app or Windows Update and install from there." 0xE950
$btnDAmd = New-Btn 'Open AMD Software' 'primary' 0xE8A7
$btnDWU = New-Btn 'Open Windows optional updates' 'secondary' 0xE8A7
$btnDRefresh = New-Btn 'Refresh list' 'ghost' 0xE72C
Add-Actions $pgD @($btnDAmd, $btnDWU, $btnDRefresh)
$lvD = New-Lv @(@('Device', 280), @('Maker', 200), @('Driver version', 150), @('Driver date', 120)) $false 'No graphics or AMD chipset drivers found.' 0
Set-Body $pgD (New-Card $lvD)

# ---------- 7a. Uninstaller ----------
$pgX = New-Page 'Uninstaller' "Programs installed on this PC. Select one to open that program's own uninstaller after you confirm." 0xE74D
$btnXGo = New-Btn 'Uninstall selected...' 'danger' 0xE74D
$btnXRefresh = New-Btn 'Refresh list' 'secondary' 0xE72C
$lblFilter = New-InfoLabel 'Search'
$txtFilter = New-Object System.Windows.Forms.TextBox
$txtFilter.BorderStyle = 'None'; $txtFilter.BackColor = [SiloTheme]::Raised; $txtFilter.ForeColor = [SiloTheme]::Text; $txtFilter.Font = $fBody
$txtFilter.AccessibleName = 'Search installed programs'
$filterBox = New-Card $txtFilter 0
$filterBox.BackColor = [SiloTheme]::Raised; $filterBox.Padding = New-Pad 12 9 12 6
$filterBox.Size = New-Size 260 36; $filterBox.Margin = New-Pad 0 0 8 8
$filterBox.Add_Click({ [void]$txtFilter.Focus() })
Add-Actions $pgX @($btnXGo, $btnXRefresh, $lblFilter, $filterBox)
$lvX = New-Lv @(@('Program', 260), @('Publisher', 210), @('Size', 100, 'r'), @('Version', 140)) $false 'No programs to show.' 0
$lvX.MultiSelect = $false
Set-Body $pgX (New-Card $lvX)

# ---------- 7b. Disk Analyzer ----------
$pgK = New-Page 'Disk Analyzer' 'See what is using your space. This page is read-only and deletes nothing. Double-click a row to open it in File Explorer.' 0xEDA2
$btnKGo = New-Btn 'Analyze folder' 'primary' 0xE9D9
$btnKPick = New-Btn 'Choose drive or folder...' 'secondary' 0xE838
$btnKStop = New-Btn 'Stop scan' 'secondary' 0xE71A
$btnKStop.Enabled = $false
Add-Actions $pgK @($btnKGo, $btnKPick)
$pgK.Flow.Controls.Add($btnKStop)
$script:diskFolder = $(if ($env:SystemDrive) { $env:SystemDrive + '\' } else { 'C:\' })
$lblKPath = New-PathLabel ('Folder: ' + $script:diskFolder)
$kTl = New-Object System.Windows.Forms.TableLayoutPanel
$kTl.ColumnCount = 1; $kTl.RowCount = 4
[void]$kTl.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 100)))
foreach ($i in 1, 2) {
  [void]$kTl.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Absolute', (Px 28))))
  [void]$kTl.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 50)))
}
$k1 = New-Label 'Largest folders (files directly inside, top 30)' $fBold; $k1.Margin = New-Pad 2 2 0 0
$k2 = New-Label 'Largest files (top 30)' $fBold; $k2.Margin = New-Pad 2 4 0 0
$lvKF = New-Lv @(@('Size', 110, 'r'), @('Folder', 300)) $false 'Press "Analyze folder" to find the largest folders.'
$lvKX = New-Lv @(@('Size', 110, 'r'), @('File', 300)) $false 'The largest files will appear here.'
$kCard1 = New-Card $lvKF; $kCard1.Dock = 'Fill'; $kCard1.Margin = New-Pad 0 0 0 8
$kCard2 = New-Card $lvKX; $kCard2.Dock = 'Fill'; $kCard2.Margin = New-Pad 0 0 0 0
$kTl.Controls.Add($k1, 0, 0); $kTl.Controls.Add($kCard1, 0, 1); $kTl.Controls.Add($k2, 0, 2); $kTl.Controls.Add($kCard2, 0, 3)
Set-Body $pgK $kTl @($lblKPath)

# ---------- 7c. Duplicate Finder ----------
$pgP = New-Page 'Duplicate Finder' 'Finds exact copies of files (same size and same SHA-256 fingerprint). Removed copies go to the Recycle Bin, and at least one copy in each set always stays. Windows, program and AppData folders are skipped.' 0xE8C8
$btnPGo = New-Btn 'Find duplicates' 'primary' 0xE721
$btnPPick = New-Btn 'Choose folder...' 'secondary' 0xE838
$btnPTick = New-Btn 'Tick extra copies' 'secondary' 0xE8B3
$btnPDel = New-Btn 'Recycle ticked...' 'danger' 0xE74D
$btnPStop = New-Btn 'Stop scan' 'secondary' 0xE71A
$btnPStop.Enabled = $false
Add-Actions $pgP @($btnPGo, $btnPPick, $btnPTick, $btnPDel)
$pgP.Flow.Controls.Add($btnPStop)

$optRow = New-Object System.Windows.Forms.Panel
$optRow.Dock = 'Top'; $optRow.Height = Px 44
$optFlow = New-Flow; $optFlow.Dock = 'Right'; $optFlow.WrapContents = $false; $optFlow.Padding = New-Pad 0 0 0 0
$lblMin = New-InfoLabel 'Skip files smaller than (MB)'; $lblMin.Margin = New-Pad 4 8 8 0
$txtMin = New-Object System.Windows.Forms.TextBox
$txtMin.Text = '1'; $txtMin.MaxLength = 8; $txtMin.TextAlign = 'Right'
$txtMin.BorderStyle = 'None'; $txtMin.BackColor = [SiloTheme]::Raised; $txtMin.ForeColor = [SiloTheme]::Text; $txtMin.Font = $fBody
$txtMin.AccessibleName = 'Skip files smaller than, in megabytes'
$minBox = New-Card $txtMin 0
$minBox.BackColor = [SiloTheme]::Raised; $minBox.Padding = New-Pad 10 8 10 4
$minBox.Size = New-Size 84 34; $minBox.Margin = New-Pad 0 1 0 0
$optFlow.Controls.Add($lblMin); $optFlow.Controls.Add($minBox)
$script:dupFolder = [Environment]::GetFolderPath('MyDocuments')
$lblPath = New-PathLabel ('Folder: ' + $script:dupFolder)
$lblPath.TextAlign = 'MiddleLeft'; $lblPath.Padding = New-Pad 3 0 8 8
Add-Docked $optRow $lblPath @($optFlow)
$lvP = New-Lv @(@('Set', 90), @('Size', 100, 'r'), @('Modified', 150), @('File', 300)) $true 'Choose a folder and press "Find duplicates".'
$lvP.BandByFirstColumn = $true
Set-Body $pgP (New-Card $lvP) @($optRow)

# ---------- 8. Schedule ----------
$pgSch = New-Page 'Schedule' 'Let Silo Cleaner tidy up on its own. It only cleans safe junk (temp files, old Windows Update downloads and crash reports) and never touches browsers, cookies or games.' 0xE787
$btnSchSave = New-Btn 'Save schedule...' 'primary' 0xE74E
$btnSchLog = New-Btn 'Refresh log' 'secondary' 0xE72C
$lblSchState = New-InfoLabel ''
Add-Actions $pgSch @($btnSchSave, $btnSchLog, $lblSchState)

$schCard = New-Card $null 18
$schCard.Dock = 'Top'; $schCard.Height = Px 176
function New-Check([string]$text) {
  $c = New-Object SiloCheck
  $c.Font = $fBody; $c.Text = $text; $c.AutoSize = $true; $c.Margin = New-Pad 0 0 0 10
  return $c
}
$chkSch = New-Check 'Clean safe junk automatically'
$chkSch.Font = $fBold
$chkSchBin = New-Check "Also empty the Recycle Bin every time (can't be undone)"
$chkSchBin.ForeColor = [SiloTheme]::Danger
$chkSchBin.Enabled = $false
$cmbSch = New-Object SiloCombo
$cmbSch.Font = $fBody; [void]$cmbSch.Items.AddRange(@('Daily', 'Weekly (Sundays)')); $cmbSch.SelectedIndex = 1
$cmbSch.Width = Px 190; $cmbSch.Margin = New-Pad 0 2 16 0; $cmbSch.AccessibleName = 'How often'
$cmbHour = New-Object SiloCombo; $cmbMinu = New-Object SiloCombo
foreach ($c in $cmbHour, $cmbMinu) { $c.Font = $fBody; $c.Width = Px 76; $c.Margin = New-Pad 0 2 0 0 }
$cmbHour.AccessibleName = 'Hour'; $cmbMinu.AccessibleName = 'Minute'
for ($i = 0; $i -lt 24; $i++) { [void]$cmbHour.Items.Add($i.ToString('00')) }
for ($i = 0; $i -lt 60; $i += 5) { [void]$cmbMinu.Items.Add($i.ToString('00')) }
$cmbHour.SelectedIndex = 12; $cmbMinu.SelectedIndex = 0
function Set-SchTime([datetime]$t) {
  $cmbHour.SelectedIndex = $t.Hour
  $mm = $t.Minute.ToString('00')
  if (-not $cmbMinu.Items.Contains($mm)) {
    $at = 0; while ($at -lt $cmbMinu.Items.Count -and [int]$cmbMinu.Items[$at] -lt $t.Minute) { $at++ }
    $cmbMinu.Items.Insert($at, $mm)
  }
  $cmbMinu.SelectedItem = $mm
}
function Get-SchTime { [datetime]::Today.AddHours($cmbHour.SelectedIndex).AddMinutes([int]$cmbMinu.SelectedItem) }

$schFlow = New-Flow; $schFlow.FlowDirection = 'TopDown'; $schFlow.WrapContents = $false; $schFlow.BackColor = [SiloTheme]::Surface; $schFlow.Padding = New-Pad 0 0 0 0
$whenFlow = New-Flow; $whenFlow.Dock = 'None'; $whenFlow.WrapContents = $false; $whenFlow.Padding = New-Pad 0 0 0 0; $whenFlow.Margin = New-Pad 0 4 0 14
$lblWhen = New-InfoLabel 'How often'; $lblWhen.Margin = New-Pad 0 8 10 0
$lblAt = New-InfoLabel 'At'; $lblAt.Margin = New-Pad 0 8 10 0
$lblColon = New-InfoLabel ':'; $lblColon.Margin = New-Pad 4 8 4 0
foreach ($c in @($lblWhen, $cmbSch, $lblAt, $cmbHour, $lblColon, $cmbMinu)) { $whenFlow.Controls.Add($c) }
foreach ($c in @($chkSch, $whenFlow, $chkSchBin)) { $schFlow.Controls.Add($c) }
$schCard.Controls.Add($schFlow)
$chkSch.Add_CheckedChanged({ $chkSchBin.Enabled = $chkSch.Checked; if (-not $chkSch.Checked) { $chkSchBin.Checked = $false } })

$lblSchLog = New-Label 'Latest automatic clean log' $fBold
$lblSchLog.AutoSize = $false; $lblSchLog.Dock = 'Top'; $lblSchLog.Height = Px 44; $lblSchLog.TextAlign = 'BottomLeft'; $lblSchLog.Padding = New-Pad 2 0 0 8
$txtSchLog = New-TextArea
$txtSchLog.ForeColor = [SiloTheme]::Muted
Set-Body $pgSch (New-Card $txtSchLog 14) @($schCard, $lblSchLog)

# ---------- navigation ----------
$script:pages = @($pgH, $pgC, $pgR, $pgS, $pgSl, $pgU, $pgD, $pgX, $pgK, $pgP, $pgSch)
function Show-Page($pg) {
  foreach ($p in $script:pages) { $p.Nav.Active = [object]::ReferenceEquals($p, $pg) }
  $pg.Page.Visible = $true; $pg.Page.BringToFront()
  foreach ($p in $script:pages) { if (-not [object]::ReferenceEquals($p, $pg)) { $p.Page.Visible = $false } }
}
function Add-NavGroup([string]$text) {
  $l = New-Label $text (New-Object System.Drawing.Font('Segoe UI Semibold', 8.5)) ([SiloTheme]::Faint)
  $l.Margin = New-Pad 12 10 0 4
  $navHost.Controls.Add($l)
}
foreach ($p in $script:pages) {
  if ($p.Title -eq 'Startup') { Add-NavGroup 'APPS AND SYSTEM' }
  if ($p.Title -eq 'Uninstaller') { Add-NavGroup 'TOOLS' }
  if ($p.Title -eq 'Schedule') { Add-NavGroup 'AUTOMATION' }
  $n = New-Object SiloButton
  $n.Kind = 'nav'; $n.Text = $p.Title; $n.Glyph = Glyph $p.Glyph; $n.Font = $fBody
  $n.Size = New-Size 200 34; $n.Margin = New-Pad 0 0 0 1; $n.Tag = $p
  $n.Add_Click({ Show-Page $this.Tag })
  $p.Nav = $n
  $navHost.Controls.Add($n)
  $pageHost.Controls.Add($p.Page)
}
function Set-NavSize {
  $short = $form.Height -lt (Px 740)
  $h = $(if ($short) { Px 29 } else { Px 34 })
  $brand.Height = $(if ($short) { Px 62 } else { Px 76 })
  $logo.Top = [int](($brand.Height - $logo.Height) / 2); $brandName.Top = [int](($brand.Height - $brandName.Height) / 2)
  foreach ($p in $script:pages) { if ($p.Nav.Height -ne $h) { $p.Nav.Height = $h } }
  foreach ($c in $navHost.Controls) { if ($c -is [System.Windows.Forms.Label]) { $c.Margin = New-Pad 12 $(if ($short) { 4 } else { 10 }) 0 4 } }
}
$form.Add_Resize({ Set-NavSize })
Set-NavSize
Show-Page $pgH

# ====================================================================
#  EVENTS
# ====================================================================

# Asks before cleaning. Lists every category with its size and marks the ones that will be skipped.
# Returns the categories the user agreed to clean (empty when cancelled).
function Confirm-Clean($list2, [string]$title) {
  $go = @(); $rows = @(); $skips = @(); $reasons = @(); [int64]$tot = 0; $i = 0
  $script:cleanCancelled = $false
  $list2 = @($list2)
  foreach ($c in $list2) {
    Set-Progress $i $list2.Count ('Measuring ' + $c.Name + '...')
    $i++
    $why = Get-SkipReason $c
    if ($why) {
      $short = 'Skipped'
      if ($why -like 'needs admin*') { $short = 'Needs admin' } elseif ($why -like '*browser is open*') { $short = 'Browser open' } elseif ($c.Special -eq 'wu') { $short = 'Update busy' }
      $skips += , @(('Skipped: ' + ($c.Name -replace '^\[Privacy\] ', '')), $short)
      $reasons += ('{0}: {1}' -f $c.Name, $why)
      continue
    }
    [int64]$s = Get-CatSize $c
    $tot += $s; $go += $c
    $nm = $c.Name -replace '^\[Privacy\] ', ''
    if ($c.Special -eq 'clipboard') { $rows += , @($nm, 'Will be cleared') }
    else { $rows += , @($nm, (Fmt $s)) }
  }
  Set-Progress 0 0 'Waiting for your confirmation...'
  if ($go.Count -eq 0) {
    [void](Show-SiloDialog 'Nothing can be cleaned right now' 'Every item you picked would be skipped:' $reasons 'OK' '' $false)
    Set-Status 'Nothing was cleaned.'
    return
  }
  $note = 'These files are deleted permanently. They do not go to the Recycle Bin.'
  if (@($go | Where-Object { $_.Priv }).Count -gt 0) { $note += ' Privacy items are included; removing cookies signs you out of websites.' }
  if (@($go | Where-Object { $_.Special -eq 'recycle' }).Count -gt 0) { $note += ' Emptying the Recycle Bin also removes anything the Duplicate Finder sent there.' }
  $msg = 'Silo Cleaner will remove the following (about {0} in total):' -f (Fmt $tot)
  if ($title -eq 'Clean safe junk?') { $msg += "`r`nBrowsers, cookies and game caches are not touched." }
  if (Confirm-Action $title $msg @($rows + $skips) 'Delete permanently' $true 'Cancel' $note) { return $go }
  $script:cleanCancelled = $true
  Set-Status 'Cancelled. Nothing was cleaned.'
}

# ---- Health Check ----
function Get-RecycleCat {
  return @($cats | Where-Object { $_.Special -eq 'recycle' })[0]
}

function Get-JunkReport {
  $lines = @(); [int64]$tot = 0; $i = 0
  foreach ($c in $safeCats) {
    Set-Progress $i ($safeCats.Count + 3) ('Measuring ' + $c.Name + '...')
    $i++
    $s = Get-CatSize $c
    $note = ''
    if ($c.Blocked) { $note = '  (left alone: unusual TEMP folder)' }
    elseif ($c.Admin -and -not $isAdmin) { $note = '  (needs admin)' }
    else { $tot += $s }
    $lines += ('{0}:  {1}{2}' -f $c.Name, (Fmt $s), $note)
  }
  Set-Progress $i ($safeCats.Count + 3) 'Measuring the Recycle Bin...'
  $binCat = Get-RecycleCat
  [int64]$binTotal = 0
  if ($binCat) { $binTotal = Get-CatSize $binCat }
  return @{ Total = $tot; Lines = $lines; BinTotal = $binTotal }
}

$btnHCheck.Add_Click({ Run-Busy {
  Set-Enabled $btnHFix $false
  $txtH.Clear(); Add-HText 'Checking your PC, please wait...'
  foreach ($st in $stJunk, $stBin, $stStart, $stUpd) { Set-Stat $st '...' 'Checking' }
  try {
    Say 'Health check: looking for junk...'
    $j = Get-JunkReport
    Set-Stat $stJunk (Fmt $j.Total) 'Can be cleaned'
    Set-Stat $stBin (Fmt $j.BinTotal) $(if ($j.BinTotal -gt 0) { 'Optional to empty' } else { 'Empty' })
    Say 'Health check: looking at startup programs...'
    Set-Progress ($safeCats.Count + 1) ($safeCats.Count + 3) ''
    $si = @(Get-StartupItems)
    $on = @($si | Where-Object { $_.Enabled }).Count
    Set-Stat $stStart ([string]$on) ('of {0} startup entries' -f $si.Count)
    Say 'Health check: looking for app updates (can take up to a minute)...'
    Set-Progress 0 0 ''
    $up = Get-WingetUpdates
  } catch {
    $txtH.Clear(); Add-HText 'The check did not finish. Press "Check my PC" to try again.'
    throw
  }
  $txtH.Clear()
  Add-HText 'Junk files' 'head'
  Add-HText ('About {0} can be safely cleaned.' -f (Fmt $j.Total))
  foreach ($ln in $j.Lines) { Add-HText $ln 'item' }
  Add-HText ''
  Add-HText 'Recycle Bin' 'head'
  if ($j.BinTotal -gt 0) { Add-HText ('About {0}. Emptying it permanently deletes those files. You are asked separately and can skip it.' -f (Fmt $j.BinTotal)) }
  else { Add-HText 'The Recycle Bin is empty.' }
  Add-HText ''
  Add-HText 'Startup' 'head'
  Add-HText ('{0} programs are set up to start with Windows ({1} turned on).' -f $si.Count, $on)
  if ($on -gt 10) { Add-HText "That is quite a few. Open Startup and turn off the ones you don't need." 'item' }
  Add-HText ''
  Add-HText 'App updates' 'head'
  if ($null -eq $up) {
    Set-Stat $stUpd 'N/A' 'winget not installed'
    Add-HText "Couldn't check, because winget (the Windows app updater) isn't installed on this PC."
  } elseif ($script:wingetCheckFailed) {
    Set-Stat $stUpd 'N/A' "Couldn't check"
    Add-HText "Couldn't check for updates. winget failed or took too long. Try again later in Software Updater."
  } elseif (@($up).Count -eq 0) {
    Set-Stat $stUpd '0' 'All up to date'
    Add-HText 'All your apps are up to date.'
  } else {
    Set-Stat $stUpd ([string]@($up).Count) 'See Software Updater'
    Add-HText ('{0} apps have updates waiting (see Software Updater):' -f @($up).Count)
    foreach ($u in @($up)) { Add-HText ('{0}   {1}  {2}  {3}' -f $u.Name, $u.Version, [char]0x2192, $u.Available) 'item' }
    Show-Updates $up
  }
  if (Test-PendingReboot) {
    Add-HText ''
    Add-HText 'Restart recommended' 'head'
    Add-HText "Some updates finish after a restart. Save your work and restart when it's convenient."
  }
  $txtH.SelectionStart = 0; $txtH.ScrollToCaret()
  $script:healthTotal = $j.Total
  Set-Enabled $btnHFix ($j.Total -gt 0 -or $j.BinTotal -gt 0)
  Say 'Health check done.'
} 'Checking your PC...' })

$btnHFix.Add_Click({ Run-Busy {
  $toClean = @()
  if ($script:healthTotal -gt 0) {
    $toClean = @(Confirm-Clean $safeCats 'Clean safe junk?')
    if ($script:cleanCancelled) { return }
  }
  $binCat = Get-RecycleCat
  [int64]$binSize = 0
  if ($binCat) { $binSize = Get-CatSize $binCat }
  if ($binCat -and $binSize -gt 0) {
    $doBin = Confirm-Action 'Also empty the Recycle Bin?' 'This step is optional.' @(, @('Everything in the Recycle Bin', (Fmt $binSize))) 'Empty Recycle Bin' $true 'Keep Recycle Bin' "This permanently deletes everything in the Recycle Bin, including files the Duplicate Finder sent there. It can't be undone."
    if ($doBin) { $toClean += $binCat }
  }
  if ($toClean.Count -eq 0) {
    if ($binSize -le 0) { Tell 'There is nothing to clean right now.' 'All clean' }
    Set-Status 'Nothing was cleaned.'
    return
  }
  $freed = Invoke-Clean $toClean
  Say ('All done! Freed about ' + (Fmt $freed) + '.')
  Add-HText ''
  Add-HText ('Cleaned. Freed about ' + (Fmt $freed) + '.') 'strong'
  Add-HText 'Press "Check my PC" to look again.'
  [SiloTheme]::ScrollToEnd($txtH)
  Set-Stat $stJunk (Fmt $freed) 'Freed just now'
  if ($toClean | Where-Object { $_.Special -eq 'recycle' }) { Set-Stat $stBin (Fmt (Get-CatSize $binCat)) 'After emptying' }
  Set-Enabled $btnHFix $false
} 'Preparing cleanup...' })

$btnHShortcut.Add_Click({ Run-Busy {
  $appDir = $PSScriptRoot
  if (-not $appDir -and $PSCommandPath) { $appDir = Split-Path -Parent $PSCommandPath }
  $creator = $null
  if ($appDir) { $creator = Join-Path $appDir 'Create Desktop Shortcut.ps1' }
  if (-not $creator -or -not (Test-Path -LiteralPath $creator)) {
    Tell 'Create Desktop Shortcut.ps1 was not found next to Silo Cleaner. Unzip the full download, then try again.' 'Shortcut helper missing'
    return
  }
  try {
    $p = Start-Process -FilePath $WinPs -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File "' + $creator + '"') -WindowStyle Hidden -PassThru -ErrorAction Stop
    $null = $p.Handle
    while (-not $p.HasExited) { Pump; Start-Sleep -Milliseconds 100 }
    if ($p.ExitCode -eq 0) { Say 'Desktop shortcut created.' } else { Say 'Desktop shortcut was not created.' }
  } catch {
    Tell ('Could not start the shortcut helper: ' + $_.Exception.Message) 'Shortcut not created'
  }
} 'Creating desktop shortcut...' })

# ---- Custom Clean ----
function Get-PickedCats { foreach ($it in $list.Items) { if ($it.Checked) { [int]$it.Tag } } }
function Update-CleanTotal {
  # Leave out items that would be skipped anyway.
  $picked = @(Get-PickedCats | Where-Object { -not $cats[$_].Blocked -and ($isAdmin -or -not $cats[$_].Admin) })
  if ($script:catSizes.Count -eq 0) { $lblCTotal.Text = ('{0} ticked' -f $picked.Count); return }
  [int64]$sel = 0; [int64]$all = 0
  foreach ($k in $script:catSizes.Keys) { $all += $script:catSizes[$k] }
  foreach ($k in $picked) { if ($script:catSizes.ContainsKey($k)) { $sel += $script:catSizes[$k] } }
  $lblCTotal.Text = ('{0} ticked: {1}  (found {2} in total)' -f $picked.Count, (Fmt $sel), (Fmt $all))
}
$list.Add_ItemChecked({ Update-CleanTotal })
Update-CleanTotal

function Do-Scan {
  Say 'Scanning...'
  for ($k = 0; $k -lt $cats.Count; $k++) {
    $c = $cats[$k]
    Set-Progress $k $cats.Count ('Scanning {0} of {1}: {2}' -f ($k + 1), $cats.Count, $c.Name)
    Pump
    $s = [int64](Get-CatSize $c)
    $script:catSizes[$k] = $s
    $list.Items[$k].SubItems[2].Text = $(if ($c.Special -eq 'clipboard') { [string][char]0x2014 } else { Fmt $s })
    $list.Invalidate()
  }
  Update-CleanTotal
  Say 'Scan done.'
}
$btnCScan.Add_Click({ Run-Busy { Do-Scan } 'Scanning...' })
$btnCClean.Add_Click({ Run-Busy {
  $picked = @(Get-PickedCats)
  if ($picked.Count -eq 0) { Tell 'Tick at least one item in the list first.' 'Nothing ticked'; return }
  $list2 = @(); foreach ($k in $picked) { $list2 += $cats[$k] }
  $go = @(Confirm-Clean $list2 'Clean the ticked items?')
  if ($go.Count -eq 0) { return }
  $freed = Invoke-Clean $go
  Do-Scan
  Say ('All done! Freed about ' + (Fmt $freed) + '.')
} 'Preparing cleanup...' })

# ---- Registry ----
function Show-RegFindings {
  $lvR.BeginUpdate(); $lvR.Items.Clear()
  foreach ($f in $script:regFound) {
    [void]$lvR.Items.Add((New-Row @($f.What, $f.Kind, $f.Missing, ($f.Hive + '\' + $f.Key)) $f))
  }
  $lvR.EmptyText = 'No leftover registry entries found.'
  $lvR.EndUpdate()
}
function Switch-AllTicks($lv) {
  if ($lv.Items.Count -eq 0) { Tell 'The list is empty. Run a scan first.' 'Nothing to tick'; return }
  $on = ($lv.CheckedItems.Count -lt $lv.Items.Count)
  $lv.BeginUpdate(); foreach ($it in $lv.Items) { $it.Checked = $on }; $lv.EndUpdate(); $lv.Invalidate()
}
$btnRScan.Add_Click({ Run-Busy {
  Say 'Scanning the registry (read-only)...'
  $script:regFound = @(Get-RegFindings)
  Show-RegFindings
  Say ('Registry scan done: ' + $script:regFound.Count + ' leftover entries found.')
} })
$btnRAll.Add_Click({ Switch-AllTicks $lvR })
$btnRFix.Add_Click({ Run-Busy {
  $sel = @(); foreach ($it in $lvR.CheckedItems) { $sel += $it.Tag }
  if ($sel.Count -eq 0) { Tell 'Tick at least one entry in the list first.' 'Nothing ticked'; return }
  $rows = @($sel | ForEach-Object { '{0}  [{1}]  {2}\{3}' -f $_.What, $_.Kind, $_.Hive, $_.Key })
  if (-not (Confirm-Action ("Remove {0} registry entries?" -f $sel.Count) 'These leftover entries will be removed from the registry:' $rows 'Back up and remove' $true 'Cancel' "Each key is backed up first to $BackupDir. You can undo this with 'Restore backup...'.")) { return }
  $n = Invoke-RegFix $sel
  $script:regFound = @(Get-RegFindings)
  Show-RegFindings
  Say ("Registry: removed $n of " + $sel.Count + '.')
} 'Removing registry entries...' })
$btnRRestore.Add_Click({ Run-Busy {
  if (-not (Test-Path -LiteralPath $BackupDir)) { New-Item -ItemType Directory -Path $BackupDir -Force | Out-Null }
  $dlg = New-Object System.Windows.Forms.OpenFileDialog
  $dlg.InitialDirectory = $BackupDir; $dlg.Filter = 'Registry backups (*.reg)|*.reg'; $dlg.Title = 'Pick a backup to put back'
  try {
    if ($dlg.ShowDialog($form) -ne 'OK') { return }
    $file = $dlg.FileName
  } finally { $dlg.Dispose() }
  if (-not (Confirm-Action 'Restore this backup?' 'The entries saved in this file will be put back into the registry:' @($file) 'Restore backup')) { return }
  & reg.exe import $file 2>&1 | Out-Null
  if ($LASTEXITCODE -eq 0) {
    Say ('Restored: ' + $file)
    if ($script:regFound.Count -gt 0 -or $lvR.EmptyText -like 'No leftover*') { $script:regFound = @(Get-RegFindings); Show-RegFindings }
  } else { Say 'Restore failed (HKLM backups need admin).'; Tell 'Windows could not restore that backup. Backups of HKLM keys need Silo Cleaner to run as administrator.' 'Restore failed' }
} 'Restoring backup...' })
$btnROpen.Add_Click({
  try {
    if (-not (Test-Path -LiteralPath $BackupDir)) { New-Item -ItemType Directory -Path $BackupDir -Force -ErrorAction Stop | Out-Null }
    Start-Process explorer.exe -ArgumentList ('"' + $BackupDir + '"') -ErrorAction Stop
  } catch { Say ("Couldn't open the backups folder: " + $_.Exception.Message) }
})

# ---- Startup ----
function Show-Startup {
  $keep = @{}
  foreach ($it in $lvS.SelectedItems) { $keep[$it.Tag.Where + '|' + $it.Tag.Name] = $true }
  $script:startItems = @(Get-StartupItems)
  $lvS.BeginUpdate(); $lvS.Items.Clear()
  foreach ($s in $script:startItems) {
    $st = 'Off'; if ($s.Enabled) { $st = 'On' }
    $it = New-Row @($s.Name, $st, $s.Where, $s.Command) $s
    if (-not $s.Enabled) { $it.ForeColor = [SiloTheme]::Faint }
    [void]$lvS.Items.Add($it)
    if ($keep.ContainsKey($s.Where + '|' + $s.Name)) { $it.Selected = $true }
  }
  $lvS.EndUpdate()
}
$btnSRefresh.Add_Click({ Run-Busy { Show-Startup; Say ('Startup: ' + $script:startItems.Count + ' items.') } })
function Toggle-Startup([bool]$enable) {
  if ($lvS.SelectedItems.Count -eq 0) { Tell 'Select a program in the list first.' 'Nothing selected'; return }
  foreach ($it in @($lvS.SelectedItems)) {
    $s = $it.Tag
    if (Set-StartupState $s $enable) {
      $w = 'turned off'; if ($enable) { $w = 'turned on' }
      Say ("Startup: $w '" + $s.Name + "'.")
    } else { Say ("Startup: couldn't change '" + $s.Name + "' (needs admin?).") }
  }
  Show-Startup
}
$btnSEnable.Add_Click({ Run-Busy { Toggle-Startup $true } })
$btnSDisable.Add_Click({ Run-Busy { Toggle-Startup $false } })

# ---- Sleep ----
function Update-SleepLabel {
  $n = $lvSl.CheckedItems.Count
  if ($n -eq 0) { $lblSl.Text = 'Tick apps in the list. The buttons above act on the ticked apps.' }
  else { $lblSl.Text = ('{0} ticked. The buttons above act on the ticked apps.' -f $n) }
}
$lvSl.Add_ItemChecked({ Update-SleepLabel })
function Show-Sleep([int]$ms = 600) {
  $keep = @{}
  foreach ($it in $lvSl.CheckedItems) { $keep[[string]$it.Tag.Proc] = $true }
  $script:sleepGroups = @(Get-SleepGroups $ms)
  $lvSl.BeginUpdate(); $lvSl.Items.Clear()
  foreach ($g in $script:sleepGroups) {
    $it = New-Row @($g.Name, $g.Proc, $g.Count, $g.MemMB, ('{0:N1}' -f $g.Cpu), $g.Status) $g
    if ($g.Status -ne 'Running') { $it.ForeColor = [SiloTheme]::Accent }
    if ($keep.ContainsKey([string]$g.Proc)) { $it.Checked = $true }
    [void]$lvSl.Items.Add($it)
  }
  $lvSl.EndUpdate()
  Update-SleepLabel
}
function Get-TickedSleep {
  $r = @()
  foreach ($it in @($lvSl.CheckedItems)) { $r += , $it.Tag }
  if ($r.Count -eq 0) { Tell 'Tick the apps you want first.' 'Nothing ticked' }
  return $r
}
function Confirm-Risky($g, [string]$what) {
  $w = Get-SleepWarn $g.Proc $g.Path
  if (-not $w) { return $true }
  $q = "'" + $g.Name + "' looks like " + $w + ".`r`n`r`n$what may disconnect you from online games or voice chat, or pause downloads and sound."
  return (Confirm-Action 'Continue with this app?' $q @() 'Continue anyway' $true 'Skip this app')
}
$btnSlRefresh.Add_Click({ Run-Busy { Show-Sleep; Say ('Sleep: ' + $lvSl.Items.Count + ' apps listed (' + $script:sleepHidden + ' system/protected processes hidden).') } 'Looking at running apps...' })
$btnSlSleep.Add_Click({ Run-Busy {
  $gs = @(Get-TickedSleep); if ($gs.Count -eq 0) { return }
  foreach ($g in $gs) {
    if (-not (Confirm-Risky $g 'Sleeping it')) { Say ("Sleep: skipped '" + $g.Name + "'."); continue }
    $r = Set-SleepPids @(Get-GroupPids $g.Proc) $true
    $m = "Sleep: '" + $g.Name + "' asleep (" + $r.Ok + ' process(es))'
    if ($r.Failed -gt 0) { $m += ', ' + $r.Failed + " couldn't be put to sleep (access denied)" }
    if ($r.Skipped -gt 0) { $m += ', ' + $r.Skipped + ' protected, left alone' }
    Say ($m + '.')
  }
  Show-Sleep 300
} })
$btnSlWake.Add_Click({ Run-Busy {
  $gs = @(Get-TickedSleep); if ($gs.Count -eq 0) { return }
  foreach ($g in $gs) {
    $r = Set-SleepPids @(Get-SleepingPids $g.Proc) $false
    $m = "Sleep: woke '" + $g.Name + "' (" + $r.Ok + ' process(es))'
    if ($r.Failed -gt 0) { $m += ', ' + $r.Failed + " couldn't be woken" }
    Say ($m + '.')
  }
  Show-Sleep 300
} })
$btnSlWakeAll.Add_Click({ Run-Busy {
  $ids = @(Get-SleepingPids)
  if ($ids.Count -eq 0) { Say 'Sleep: nothing is asleep.'; return }
  $r = Set-SleepPids $ids $false
  if ($r.Failed -gt 0) { Say ('Sleep: woke ' + $r.Ok + ' process(es), ' + $r.Failed + " couldn't be woken.") }
  else { Say ('Sleep: woke everything (' + $r.Ok + ' process(es)).') }
  Show-Sleep 300
} })
$btnSlEco.Add_Click({ Run-Busy {
  $gs = @(Get-TickedSleep); if ($gs.Count -eq 0) { return }
  foreach ($g in $gs) {
    if (-not (Confirm-Risky $g 'Eco mode')) { Say ("Eco: skipped '" + $g.Name + "'."); continue }
    $r = Set-EcoPids @(Get-GroupPids $g.Proc) $true
    Say ("Eco: '" + $g.Name + "' now in Eco mode (" + $r.Ok + ' process(es), ' + $r.Failed + ' failed).')
  }
  Show-Sleep 300
} })
$btnSlNormal.Add_Click({ Run-Busy {
  $gs = @(Get-TickedSleep); if ($gs.Count -eq 0) { return }
  foreach ($g in $gs) {
    $r = Set-EcoPids @(Get-GroupPids $g.Proc) $false
    Say ("Eco: '" + $g.Name + "' back to normal (" + $r.Ok + ' process(es), ' + $r.Failed + ' failed).')
  }
  Show-Sleep 300
} })
$btnSlTrim.Add_Click({ Run-Busy {
  $gs = @(Get-TickedSleep); if ($gs.Count -eq 0) { return }
  foreach ($g in $gs) {
    $r = Invoke-TrimPids @(Get-GroupPids $g.Proc)
    Say ("Trim: '" + $g.Name + "' gave back about " + (Fmt $r.Freed) + ' (' + $r.Ok + ' process(es), ' + $r.Failed + " couldn't be trimmed). Windows hands the memory back if the app needs it.")
  }
  Show-Sleep 300
} })
$btnSlStop.Add_Click({ Run-Busy {
  $gs = @(Get-TickedSleep); if ($gs.Count -eq 0) { return }
  $names = @($gs | ForEach-Object { , @([string]$_.Name, [string]$_.Proc) })
  if (-not (Confirm-Action 'Stop these apps?' 'These apps will be asked to close:' $names 'Stop apps' $true 'Cancel' "Anything you haven't saved in them can be lost.")) { Say 'Stop: cancelled.'; return }
  foreach ($g in $gs) {
    if (-not (Confirm-Risky $g 'Stopping it')) { Say ("Stop: skipped '" + $g.Name + "'."); continue }
    $ids = @(Get-GroupPids $g.Proc)
    if ($ids.Count -eq 0) { Say ("Stop: '" + $g.Name + "' is already gone."); continue }
    Say ("Stop: asking '" + $g.Name + "' to close...")
    $left = @(Close-PidsGracefully $ids 5000)
    if ($left.Count -eq 0) { Say ("Stop: '" + $g.Name + "' closed."); continue }
    if (Confirm-Action ("'" + $g.Name + "' didn't close") 'Do you want to force it to stop?' @() 'Force stop' $true 'Leave it running' 'Unsaved work will be lost.') {
      $n = Stop-PidsForce $left
      if ($n -lt $left.Count) { Say ("Stop: force stopped $n of " + $left.Count + " process(es) of '" + $g.Name + "'. The rest couldn't be stopped.") }
      else { Say ("Stop: force stopped '" + $g.Name + "' (" + $n + ' process(es)).') }
    } else { Say ("Stop: left '" + $g.Name + "' running.") }
  }
  Show-Sleep 300
} })
$form.Add_FormClosing({
  param($sender, $e)
  if ($e.CloseReason -eq 'WindowsShutDown' -or $e.CloseReason -eq 'TaskManagerClosing') { return }
  if ($script:busy) {
    $e.Cancel = $true
    $script:cancelScan = $true
    Tell 'A task is still running. Wait for it to finish (or stop the scan), then close Silo Cleaner.' 'Still working'
    return
  }
  if ($script:sleepState.Count -gt 0) {
    if (Confirm-Action 'Wake sleeping apps before closing?' ('' + $script:sleepState.Count + ' process(es) are asleep. If you leave them asleep, Silo Cleaner will remember them next time.') @() 'Wake apps and close' $false 'Leave asleep and close') {
      try { [void](Set-SleepPids @(Get-SleepingPids) $false) } catch { }
    }
  }
})

# ---- Software Updater ----
function Show-Updates($up) {
  $lvU.BeginUpdate(); $lvU.Items.Clear()
  foreach ($u in @($up)) {
    if ($null -eq $u) { continue }
    [void]$lvU.Items.Add((New-Row @($u.Name, $u.Id, $u.Version, $u.Available) $u))
  }
  $lvU.EmptyText = $(if ($script:wingetCheckFailed) { "Couldn't check for updates. Check your internet connection and try again." } else { 'All your apps are up to date.' })
  $lvU.EndUpdate()
}
$btnUCheck.Add_Click({ Run-Busy {
  if (-not (Get-WingetPath)) { Tell 'winget (the Windows app updater) isn''t installed on this PC. You can get it free from the Microsoft Store as "App Installer".' 'winget not found'; Say 'winget not found.'; return }
  Say 'Checking for app updates (up to a minute)...'
  $up = Get-WingetUpdates; if ($null -eq $up) { $up = @() }
  Show-Updates $up
  if ($script:wingetCheckFailed) { Say ("Couldn't check for updates (winget exit code: " + $(if ($null -eq $script:lastWingetExit) { 'none' } else { '0x{0:X8}' -f $script:lastWingetExit }) + ').') }
  else { Say ('Updates found: ' + $lvU.Items.Count) }
} })
$btnUAll.Add_Click({ Switch-AllTicks $lvU })
$btnUGo.Add_Click({ Run-Busy {
  if (-not (Get-WingetPath)) { Tell 'winget isn''t installed on this PC.' 'winget not found'; return }
  $sel = @(); foreach ($it in $lvU.CheckedItems) { $sel += $it }
  if ($sel.Count -eq 0) { Tell 'Tick at least one app in the list first.' 'Nothing ticked'; return }
  $names = @($sel | ForEach-Object { '{0}:  {1}  {2}  {3}' -f $_.Tag.Name, $_.Tag.Version, [char]0x2192, $_.Tag.Available })
  if (-not (Confirm-Action 'Install these updates?' 'winget will download and install:' $names 'Install updates' $false 'Cancel' 'Close these apps first if they are open.')) { return }
  $allLines = New-Object System.Collections.ArrayList
  $exits = New-Object System.Collections.ArrayList
  $ids = @(); $i = 0; $bad = 0
  foreach ($it in $sel) {
    $u = $it.Tag
    Set-Progress $i $sel.Count ''
    $i++
    Say ('Updating {0} ({1} of {2})...' -f $u.Name, $i, $sel.Count)
    if (-not (Test-WingetId $u.Id)) { $bad++; Say ('  skipped: unexpected package id'); continue }
    $wout = @(Invoke-Winget ('upgrade --id "' + $u.Id + '" --exact --silent --accept-package-agreements --accept-source-agreements --disable-interactivity') 1800 $true)
    foreach ($ln in $wout) { [void]$allLines.Add($ln) }
    $code = $script:lastWingetExit
    [void]$exits.Add($code)
    if ($script:lastWingetTimedOut) { $bad++; $ids += $u.Id; Say ('  ' + $u.Name + ' is taking very long. Its installer may still be running.') }
    elseif ($null -eq $code -or $code -eq 0 -or (Test-WingetRebootExit $code)) {
      $ids += $u.Id; Say ('  finished ' + $u.Name); $lvU.Items.Remove($it)
    } else { $bad++; Say ('  {0} was not updated (winget exit code 0x{1:X8}).' -f $u.Name, $code) }
  }
  $lvU.EmptyText = 'Updates installed. Press "Check for updates" to look again.'
  if ($bad -gt 0) { Say ('Updates done: {0} installed, {1} not updated. Details are in the activity log.' -f ($sel.Count - $bad), $bad) }
  else { Say ('Updates done: {0} installed.' -f $sel.Count) }
  if ($ids.Count -gt 0) { Show-UpdateRestartNotice (Get-UpdateRestartKind $allLines $exits $ids) }
} 'Installing updates...' })

# ---- Drivers ----
function Show-Drivers {
  $lvD.BeginUpdate(); $lvD.Items.Clear()
  foreach ($d in @(Get-DriverList)) {
    # Driver dates are stored as midnight UTC; local time would show the day before.
    $dd = ''; if ($d.DriverDate) { try { $dd = ([datetime]$d.DriverDate).ToUniversalTime().ToString('yyyy-MM-dd') } catch { } }
    [void]$lvD.Items.Add((New-Row @($d.DeviceName, $d.Manufacturer, $d.DriverVersion, $dd)))
  }
  $lvD.EndUpdate()
}
function Open-External([string]$target, [string]$okMsg) {
  try { Start-Process -FilePath $target -ErrorAction Stop; Say $okMsg }
  catch { Say ("Couldn't open " + $target + ': ' + $_.Exception.Message) }
}
$btnDRefresh.Add_Click({ Run-Busy { Show-Drivers; Say ('Drivers listed: ' + $lvD.Items.Count) } 'Reading driver versions...' })
$btnDAmd.Add_Click({
  $p = Join-Path $env:ProgramFiles 'AMD\CNext\CNext\RadeonSoftware.exe'
  if (Test-Path -LiteralPath $p) { Open-External $p 'Opened AMD Software: Adrenalin Edition.' }
  else { Open-External 'https://www.amd.com/en/support/download/drivers.html' 'AMD Adrenalin not found, opened the AMD driver download page.' }
})
$btnDWU.Add_Click({ Open-External 'ms-settings:windowsupdate-optionalupdates' 'Opened Windows Update optional updates.' })

# ---- Tools: Uninstaller ----
function Show-Apps {
  $f = $txtFilter.Text.Trim()
  $lvX.BeginUpdate(); $lvX.Items.Clear()
  foreach ($a in $script:apps) {
    if ($f -and $a.Name -notlike ('*' + [WildcardPattern]::Escape($f) + '*')) { continue }
    $sz = ''; if ($a.Size -gt 0) { $sz = Fmt $a.Size }
    [void]$lvX.Items.Add((New-Row @($a.Name, $a.Publisher, $sz, $a.Version) $a))
  }
  $lvX.EmptyText = $(if ($f) { 'No programs match your search.' } else { 'No programs to show.' })
  $lvX.EndUpdate()
}
$btnXRefresh.Add_Click({ Run-Busy { $script:apps = @(Get-InstalledApps); Show-Apps; Say ('Installed programs: ' + $script:apps.Count) } 'Reading installed programs...' })
$txtFilter.Add_TextChanged({ Show-Apps })
$btnXGo.Add_Click({ Run-Busy {
  if ($lvX.SelectedItems.Count -eq 0) { Tell 'Select a program in the list first.' 'Nothing selected'; return }
  $a = $lvX.SelectedItems[0].Tag
  if (-not (Confirm-Action ("Uninstall '" + $a.Name + "'?") "Its own uninstaller will open and may ask you more questions. This command will run:" @($a.Uninstall) 'Open uninstaller' $true)) { return }
  Say ('Starting the uninstaller for ' + $a.Name + '...')
  Start-Process -FilePath cmd.exe -ArgumentList ('/s /c "' + $a.Uninstall + '"') -WindowStyle Hidden -ErrorAction Stop
  Say 'Uninstaller started. Press "Refresh list" when it is finished.'
} })

# ---- Tools: Disk Analyzer ----
function Add-Top($arr, $item, [int]$max) {
  [void]$arr.Add($item)
  if ($arr.Count -gt $max) {
    $sorted = @($arr | Sort-Object Size -Descending | Select-Object -First $max)
    $arr.Clear(); foreach ($s in $sorted) { [void]$arr.Add($s) }
  }
}
function Fill-Top($lv, $arr) {
  $lv.BeginUpdate(); $lv.Items.Clear()
  foreach ($x in @($arr | Sort-Object Size -Descending)) {
    [void]$lv.Items.Add((New-Row @((Fmt $x.Size), $x.Path) $x.Path))
  }
  $lv.EmptyText = 'Nothing found.'
  $lv.EndUpdate()
}
function Select-Folder([string]$desc, [string]$start) {
  $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
  $dlg.Description = $desc; $dlg.SelectedPath = $start; $dlg.ShowNewFolderButton = $false
  try { if ($dlg.ShowDialog($form) -eq 'OK') { return $dlg.SelectedPath } } finally { $dlg.Dispose() }
  return $null
}
$btnKPick.Add_Click({
  $p = Select-Folder 'Pick a drive or folder to look at' $script:diskFolder
  if ($p) { $script:diskFolder = $p; $lblKPath.Text = 'Folder: ' + $p }
})
$stopScan = { $script:cancelScan = $true; Set-Status 'Stopping...' }
$btnKStop.Add_Click($stopScan); $btnPStop.Add_Click($stopScan)
$btnKGo.Add_Click({ Run-Busy {
  $root = $script:diskFolder
  if (-not (Test-Path -LiteralPath $root -PathType Container)) { Tell "That folder can't be found. Choose another one." 'Folder not found'; return }
  $script:cancelScan = $false; $btnKStop.Enabled = $true
  try {
    Say ('Looking through ' + $root + ' (press "Stop scan" any time)...')
    $topF = New-Object System.Collections.ArrayList
    $topD = New-Object System.Collections.ArrayList
    [int64]$minF = 0; [int64]$minD = 0
    $stack = New-Object 'System.Collections.Generic.Stack[string]'
    $stack.Push($root)
    [int64]$fileCount = 0
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while ($stack.Count -gt 0 -and -not $script:cancelScan) {
      $d = $stack.Pop()
      $di = New-Object System.IO.DirectoryInfo($d)
      try { $files = $di.GetFiles() } catch { $files = @() }
      [int64]$sum = 0
      foreach ($f in $files) {
        if ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        $len = $f.Length; $sum += $len; $fileCount++
        if ($len -gt $minF) {
          Add-Top $topF ([pscustomobject]@{ Size = [int64]$len; Path = $f.FullName }) 30
          if ($topF.Count -ge 30) { $minF = ($topF | Measure-Object Size -Minimum).Minimum }
        }
      }
      if ($sum -gt $minD) {
        Add-Top $topD ([pscustomobject]@{ Size = $sum; Path = $d }) 30
        if ($topD.Count -ge 30) { $minD = ($topD | Measure-Object Size -Minimum).Minimum }
      }
      try { $subs = $di.GetDirectories() } catch { $subs = @() }
      foreach ($s in $subs) { if (-not ($s.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $stack.Push($s.FullName) } }
      if ($clock.ElapsedMilliseconds -ge 150) {
        $clock.Restart()
        Set-Status ('Analyzing {0}: looked at {1:N0} files...' -f $root, $fileCount)
        Pump
      }
    }
  } finally { $btnKStop.Enabled = $false }
  Fill-Top $lvKF $topD; Fill-Top $lvKX $topF
  if ($script:cancelScan) { Say ('Stopped early. Showing what was found in {0:N0} files.' -f $fileCount) } else { Say ('Done. Looked at {0:N0} files.' -f $fileCount) }
} 'Analyzing...' })
$openRow = {
  $lv = $this
  if ($lv.SelectedItems.Count -gt 0) {
    $p = [string]$lv.SelectedItems[0].Tag
    if (Test-Path -LiteralPath $p -PathType Leaf) { Start-Process explorer.exe -ArgumentList ('/select,"' + $p + '"') }
    elseif (Test-Path -LiteralPath $p) { Start-Process explorer.exe -ArgumentList ('"' + $p + '"') }
  }
}
$lvKF.Add_DoubleClick($openRow); $lvKX.Add_DoubleClick($openRow)

# ---- Tools: Duplicate Finder ----
$btnPPick.Add_Click({
  $p = Select-Folder 'Pick a folder to look for duplicate files in' $script:dupFolder
  if ($p -and $p -ne $script:dupFolder) {
    $script:dupFolder = $p; $lblPath.Text = 'Folder: ' + $p
    $lvP.Items.Clear(); $script:dupInfo = @{}
    $lvP.EmptyText = 'Press "Find duplicates" to search this folder.'
  }
})
$btnPGo.Add_Click({ Run-Busy {
  $root = $script:dupFolder
  if (-not $root -or -not (Test-Path -LiteralPath $root -PathType Container)) { Tell "That folder can't be found. Choose another one." 'Folder not found'; return }
  if (Test-ProtectedFolder $root) { Tell 'That folder belongs to Windows or your programs. Pick one of your own folders (Documents, Pictures, Downloads...).' 'Protected folder'; return }
  if (-not (Test-HasRecycleBin $root)) { Tell "This location has no Recycle Bin, so removed files couldn't be restored. Pick a folder on one of this PC's internal drives." 'No Recycle Bin here'; return }
  [double]$mb = 0
  if (-not [double]::TryParse($txtMin.Text.Trim(), [ref]$mb) -or $mb -lt 0 -or $mb -gt 10000 -or [double]::IsNaN($mb)) { Tell 'Enter a size between 0 and 10000 MB.' 'Check the minimum size'; return }
  [int64]$minBytes = [int64]($mb * 1MB)
  $lvP.Items.Clear(); $script:dupInfo = @{}
  $script:cancelScan = $false; $btnPStop.Enabled = $true
  try {
    Say ('Looking for duplicates in ' + $root + '...')
    $bySize = @{}
    $stack = New-Object 'System.Collections.Generic.Stack[string]'
    $stack.Push($root); $n = 0
    $skipAttr = [IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::System -bor [IO.FileAttributes]::Offline
    $clock = [Diagnostics.Stopwatch]::StartNew()
    while ($stack.Count -gt 0 -and -not $script:cancelScan) {
      $d = $stack.Pop(); $di = New-Object System.IO.DirectoryInfo($d)
      try { $files = $di.GetFiles() } catch { $files = @() }
      foreach ($f in $files) {
        if ($f.Attributes -band $skipAttr) { continue }
        if ($f.Length -le 0 -or $f.Length -lt $minBytes) { continue }
        $k = [int64]$f.Length
        if (-not $bySize.ContainsKey($k)) { $bySize[$k] = New-Object System.Collections.ArrayList }
        [void]$bySize[$k].Add($f); $n++
      }
      try { $subs = $di.GetDirectories() } catch { $subs = @() }
      foreach ($s in $subs) {
        if ($s.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        if (Test-ProtectedFolder $s.FullName) { continue }
        $stack.Push($s.FullName)
      }
      if ($clock.ElapsedMilliseconds -ge 150) { $clock.Restart(); Set-Status ('Looking for duplicates: checked {0:N0} files...' -f $n); Pump }
    }
    $cands = @($bySize.Keys | Where-Object { $bySize[$_].Count -gt 1 } | Sort-Object -Descending)
    [int]$toHash = 0; foreach ($k in $cands) { $toHash += $bySize[$k].Count }
    if (-not $script:cancelScan) { Say ("Checked $n files. Fingerprinting $toHash files that share a size...") }
    $groups = New-Object System.Collections.ArrayList
    $done = 0
    foreach ($k in $cands) {
      if ($script:cancelScan) { break }
      $byHash = @{}
      foreach ($f in $bySize[$k]) {
        if ($script:cancelScan) { break }
        Set-Progress $done $toHash ('Fingerprinting {0:N0} of {1:N0}: {2}' -f ($done + 1), $toHash, $f.Name)
        Pump
        $done++
        $h = Get-FileSha $f.FullName
        if (-not $h) { continue }
        if (-not $byHash.ContainsKey($h)) { $byHash[$h] = New-Object System.Collections.ArrayList }
        [void]$byHash[$h].Add($f)
      }
      foreach ($h in $byHash.Keys) { if ($byHash[$h].Count -gt 1) { [void]$groups.Add(@{ Hash = $h; Files = $byHash[$h] }) } }
    }
  } finally { $btnPStop.Enabled = $false }
  $lvP.BeginUpdate()
  $set = 0
  foreach ($g in $groups) {
    $set++
    $script:dupInfo[$set] = $g.Files.Count
    foreach ($f in @($g.Files | Sort-Object LastWriteTime, FullName)) {
      $tag = [pscustomobject]@{ Set = $set; Path = $f.FullName; Size = [int64]$f.Length; Stamp = $f.LastWriteTimeUtc.Ticks; Hash = $g.Hash }
      [void]$lvP.Items.Add((New-Row @($set, (Fmt $f.Length), $f.LastWriteTime.ToString('yyyy-MM-dd HH:mm'), $f.FullName) $tag))
    }
  }
  $lvP.EmptyText = 'No duplicate files found.'
  $lvP.EndUpdate()
  if ($script:cancelScan) { Say ("Stopped early. Found $set sets of identical files so far.") } else { Say ("Found $set sets of identical files.") }
} 'Looking for duplicates...' })
$btnPTick.Add_Click({
  if ($lvP.Items.Count -eq 0) { Tell 'Find duplicates first.' 'Nothing to tick'; return }
  $seen = @{}
  $lvP.BeginUpdate()
  foreach ($it in $lvP.Items) {
    $s = $it.Tag.Set
    if (-not $seen.ContainsKey($s)) { $seen[$s] = $true; $it.Checked = $false } else { $it.Checked = $true }
  }
  $lvP.EndUpdate(); $lvP.Invalidate()
  Set-Status ('Ticked {0} extra copies. The oldest copy in each set stays unticked.' -f $lvP.CheckedItems.Count)
})
$btnPDel.Add_Click({ Run-Busy {
  $sel = @(); foreach ($it in $lvP.CheckedItems) { $sel += $it }
  if ($sel.Count -eq 0) { Tell 'Tick the copies you want to remove first.' 'Nothing ticked'; return }
  $cnt = @{}; foreach ($it in $sel) { $s = $it.Tag.Set; if ($cnt.ContainsKey($s)) { $cnt[$s]++ } else { $cnt[$s] = 1 } }
  $okItems = @(); $blocked = 0
  foreach ($it in $sel) { if ($cnt[$it.Tag.Set] -ge $script:dupInfo[$it.Tag.Set]) { $blocked++ } else { $okItems += $it } }
  if ($blocked -gt 0) { Tell "$blocked ticked files were left alone, because you ticked every copy in their set. At least one copy must stay." 'Some files were left alone' }
  if ($okItems.Count -eq 0) { return }
  [int64]$bytes = 0; foreach ($it in $okItems) { $bytes += $it.Tag.Size }
  $rows = @($okItems | ForEach-Object { '{0}   {1}' -f (Fmt $_.Tag.Size), $_.Tag.Path })
  $note = 'You can restore them from the Recycle Bin until it is emptied.'
  $task = Get-AutoTask
  if ($task -and (Test-TaskEmptiesBin $task)) { $note = 'Your schedule empties the Recycle Bin automatically, so you can only restore these files until the next scheduled clean.' }
  if (-not (Confirm-Action ("Move {0} files to the Recycle Bin?" -f $okItems.Count) ("These copies ({0}) will be moved to the Recycle Bin:" -f (Fmt $bytes)) $rows 'Move to Recycle Bin' $true 'Cancel' $note)) { return }

  # The copy that stays must still be on disk, unchanged, at the moment the others go.
  $keepers = @{}
  foreach ($it in $lvP.Items) {
    if ($it.Checked -or -not $cnt.ContainsKey($it.Tag.Set) -or $keepers.ContainsKey($it.Tag.Set)) { continue }
    Pump
    if ((Test-DupUnchanged $it.Tag) -and (Get-FileSha $it.Tag.Path) -eq $it.Tag.Hash) { $keepers[$it.Tag.Set] = $it.Tag }
  }
  $gone = 0; [int64]$moved = 0; $i = 0
  foreach ($it in $okItems) {
    $t = $it.Tag
    Set-Progress $i $okItems.Count ('Moving {0} of {1} to the Recycle Bin...' -f ($i + 1), $okItems.Count); $i++
    Pump
    $keep = $keepers[$t.Set]
    if (-not $keep -or -not (Test-DupUnchanged $keep)) { Say ("Left alone (the copy to keep changed or is missing): " + $t.Path); continue }
    if (-not (Test-DupUnchanged $t)) { Say ("Left alone (changed or missing since the scan): " + $t.Path); continue }
    try {
      [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($t.Path, [Microsoft.VisualBasic.FileIO.UIOption]::AllDialogs, [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin)
      if ([IO.File]::Exists($t.Path)) { Say ("Couldn't remove " + $t.Path); continue }
      $lvP.Items.Remove($it); $gone++; $moved += $t.Size; $script:dupInfo[$t.Set]--
    } catch [System.OperationCanceledException] { Say 'Stopped. The remaining files were left alone.'; break }
    catch { Say ("Couldn't remove " + $t.Path + ': ' + $_.Exception.Message) }
  }
  $lvP.Invalidate()
  Say ("Moved $gone of " + $okItems.Count + ' files to the Recycle Bin (' + (Fmt $moved) + ').')
} 'Checking duplicates...' })

# ---- Schedule ----
function Show-LogEnd { if ($pgSch.Page.Visible) { [SiloTheme]::ScrollToEndLater($form, $txtSchLog) } }
$pgSch.Page.Add_VisibleChanged({ Show-LogEnd })
function Refresh-ScheduleLog {
  if (Test-Path -LiteralPath $AutoLog) {
    $txtSchLog.Text = ((Get-Content -LiteralPath $AutoLog -Tail 40 -ErrorAction SilentlyContinue) -join "`r`n")
    Show-LogEnd
  } else { $txtSchLog.Text = 'No automatic clean has run yet.' }
}
function Refresh-Schedule {
  $t = Get-AutoTask
  if ($t) {
    $chkSch.Checked = $true
    try {
      $tr = $t.Triggers[0]
      if ($tr.CimClass.CimClassName -match 'Weekly') { $cmbSch.SelectedIndex = 1 } else { $cmbSch.SelectedIndex = 0 }
      Set-SchTime ([datetime]$tr.StartBoundary)
    } catch { }
    $chkSchBin.Checked = (Test-TaskEmptiesBin $t)
    $binNote = ''; if ($chkSchBin.Checked) { $binNote = ', also empties the Recycle Bin' }
    $state = 'On'; if ([string]$t.State -eq 'Disabled') { $state = 'Disabled in Task Scheduler' }
    $lblSchState.Text = ('{0}: {1} at {2}{3}' -f $state, $cmbSch.SelectedItem, (Get-SchTime).ToString('t'), $binNote)
    $lblSchState.ForeColor = [SiloTheme]::Accent
  } else {
    $chkSch.Checked = $false
    $chkSchBin.Checked = $false
    $lblSchState.Text = 'Automatic cleaning is off'
    $lblSchState.ForeColor = [SiloTheme]::Muted
  }
  Refresh-ScheduleLog
}
$btnSchLog.Add_Click({ Refresh-ScheduleLog; Set-Status 'Schedule log refreshed.' })
$btnSchSave.Add_Click({ Run-Busy {
  if ($chkSch.Checked) {
    if (-not $isAdmin) { Tell 'Scheduling needs administrator rights. Please start Silo Cleaner with Silo Cleaner.bat.' 'Administrator needed'; return }
    $freq = 'Daily'; if ($cmbSch.SelectedIndex -eq 1) { $freq = 'Weekly' }
    $at = Get-SchTime
    $bin = [bool]$chkSchBin.Checked
    $rows = @($safeCats | ForEach-Object { $_.Name })
    $note = "These files are deleted permanently on every run. A log is written to $AutoLog."
    if ($bin) { $rows += 'Recycle Bin (everything in it)'; $note += " The Recycle Bin is emptied every time too, including anything the Duplicate Finder sent there." }
    $when = '{0} at {1}' -f $cmbSch.SelectedItem, $at.ToString('t')
    if (-not (Confirm-Action 'Turn on automatic cleaning?' ("$when, Silo Cleaner will remove:") $rows 'Turn on schedule' $true 'Cancel' $note)) { return }
    try { Register-AutoTask $freq $at $bin }
    catch { Say ('Schedule not saved: ' + $_.Exception.Message); Tell $_.Exception.Message 'Schedule not saved'; Refresh-Schedule; return }
    Say "Automatic cleaning is on ($when)."
  } else {
    if (Get-AutoTask) {
      if (-not $isAdmin) { Tell 'Changing the schedule needs administrator rights. Please start Silo Cleaner with Silo Cleaner.bat.' 'Administrator needed'; return }
      if (-not (Confirm-Action 'Turn off automatic cleaning?' 'Silo Cleaner will stop cleaning on a schedule.' @() 'Turn off schedule')) { return }
      try { Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction Stop; Say 'Automatic cleaning is off.' }
      catch { Say ('Could not turn off the schedule: ' + $_.Exception.Message); Tell $_.Exception.Message 'Schedule not changed' }
    } else { Set-Status 'Automatic cleaning is already off.' }
  }
  Refresh-Schedule
} 'Saving schedule...' })

# first-time fill for the quick lists. Each step stands alone so one failure can't block the rest.
$form.Add_Shown({
  Run-Busy {
    $steps = @(
      @{ N = 'the schedule'; F = { if ($isAdmin) { Sync-ScheduledCopy } } },
      @{ N = 'schedule settings'; F = { Refresh-Schedule } },
      @{ N = 'sleeping apps'; F = { Load-SleepState } },
      @{ N = 'startup programs'; F = { Show-Startup } },
      @{ N = 'installed programs'; F = { $script:apps = @(Get-InstalledApps); Show-Apps } },
      @{ N = 'drivers'; F = { Show-Drivers } },
      @{ N = 'running apps'; F = { Show-Sleep 300 } }
    )
    $i = 0
    foreach ($s in $steps) {
      Set-Progress $i $steps.Count ('Loading ' + $s.N + '...'); $i++
      Pump
      try { & $s.F } catch { Say ('Could not load ' + $s.N + ': ' + $_.Exception.Message) }
    }
    if (-not $tempSafe) { Say ('Note: ' + $cats[0].Blocked) }
    if ($script:sleepState.Count -gt 0) { Say ('Sleep: ' + $script:sleepState.Count + ' process(es) are still asleep from last time. See the Sleep page.') }
    Say 'Welcome! Start with "Check my PC".'
  } 'Loading...'
})

if ($TestScan) {
  Write-Host ('GUI built OK (not shown). Pages: ' + $script:pages.Count + ', custom-clean items: ' + $list.Items.Count)
  $form.Dispose()
  exit 0
}

try { [void]$form.ShowDialog() }
catch { [System.Windows.Forms.MessageBox]::Show('Silo Cleaner hit a problem: ' + $_.Exception.Message) | Out-Null }
