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
$AppDir    = Join-Path $L 'SiloCleaner'
$BackupDir = Join-Path $AppDir 'RegistryBackups'
$TaskDir   = Join-Path $env:ProgramData 'SiloCleaner'
$TaskScript= Join-Path $TaskDir 'SiloCleaner.ps1'
$AutoLog   = Join-Path $TaskDir 'auto.log'
$TaskName  = 'SiloCleaner Auto'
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
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
$safeRoots = @($L, $env:APPDATA, $T, $env:WINDIR, $env:ProgramData) | Where-Object { $_ -and $_.Length -ge 10 }

# ---------- logging ----------
function Say($t) {
  if ($script:logBox) {
    $script:logBox.AppendText([string]$t + "`r`n"); [System.Windows.Forms.Application]::DoEvents()
  } elseif ($Auto) {
    if (Test-Path -LiteralPath $TaskDir) {
      Add-Content -LiteralPath $AutoLog -Value ('{0}  {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $t)
    } else { Write-Host $t }
  } else { Write-Host $t }
}
function Pump { if ($script:logBox) { [System.Windows.Forms.Application]::DoEvents() } }

function Fmt([int64]$b) {
  if ($b -ge 1GB) { '{0:N2} GB' -f ($b / 1GB) } elseif ($b -ge 1MB) { '{0:N1} MB' -f ($b / 1MB) } else { '{0:N0} KB' -f ($b / 1KB) }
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

function Get-Kids($folders) {
  foreach ($f in $folders) {
    $root = @($safeRoots | Where-Object { $f.StartsWith($_, [StringComparison]::OrdinalIgnoreCase) })[0]
    if ($root) { $f = [WildcardPattern]::Escape($f.Substring(0, $root.Length)) + $f.Substring($root.Length) }
    foreach ($r in @(Resolve-Path -Path $f -ErrorAction SilentlyContinue)) {
      Get-ChildItem -LiteralPath $r.ProviderPath -Force -ErrorAction SilentlyContinue |
        Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and (Test-Under $_.FullName) }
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
    Get-ChildItem -LiteralPath $f -Force -ErrorAction SilentlyContinue | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) }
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
  if ($c.Special -eq 'recycle') { Clear-RecycleBin -Force -ErrorAction SilentlyContinue; return }
  if ($c.Special -eq 'clipboard') { try { [System.Windows.Forms.Clipboard]::Clear() } catch { }; return }
  if ($c.Special -eq 'do' -and (Get-Command Delete-DeliveryOptimizationCache -ErrorAction SilentlyContinue)) {
    Delete-DeliveryOptimizationCache -Force -ErrorAction SilentlyContinue; return
  }
  if ($c.Special -eq 'wu') { foreach ($s in 'wuauserv','bits') { Stop-Service -Name $s -Force -ErrorAction SilentlyContinue } }
  foreach ($i in (Get-Kids $c.Folders)) {
    if ($i.PSIsContainer) { cmd /c rd /s /q "`"$($i.FullName)`"" 2>$null }
    else { Remove-Item -LiteralPath $i.FullName -Force -ErrorAction SilentlyContinue }
  }
  if ($c.Special -eq 'wu') { foreach ($s in 'wuauserv','bits') { Start-Service -Name $s -ErrorAction SilentlyContinue } }
}

# Cleans a list of categories. Returns bytes freed. (Callers ask Yes/No first in the window.)
function Invoke-Clean($list) {
  [int64]$freed = 0
  foreach ($c in $list) {
    if ($c.Special -eq 'wu') {
      $why = Get-WuBusyReason
      if ($why) { Say ("Skipped $($c.Name): " + $why); continue }
    }
    if ($c.Admin -and -not $isAdmin) { Say "Skipped $($c.Name): needs admin."; continue }
    if ($c.Proc -and (Get-Process -Name $c.Proc -ErrorAction SilentlyContinue)) { Say "Skipped $($c.Name): that browser is open."; continue }
    Say "Cleaning $($c.Name)..."
    $before = Get-CatSize $c
    Clean-Cat $c
    $after = Get-CatSize $c
    $f = [Math]::Max([int64]0, $before - $after); $freed += $f
    $extra = ''
    if ($after -gt 0) { $extra = '  (some files were in use and got skipped, that''s normal)' }
    Say ('  freed ' + (Fmt $f) + $extra)
  }
  $freed
}

# ====================================================================
#  SCHEDULED TASK HELPERS (needed before -Auto)
# ====================================================================
function Set-SiloTaskAcl($path) {
  $acl = Get-Acl -LiteralPath $path
  $acl.SetAccessRuleProtection($true, $false)
  foreach ($r in @($acl.Access)) { try { [void]$acl.RemoveAccessRule($r) } catch { } }
  foreach ($r in @($acl.Access)) { try { $acl.RemoveAccessRuleSpecific($r) } catch { } }
  $isDir = (Get-Item -LiteralPath $path).PSIsContainer
  $admins = New-Object System.Security.Principal.SecurityIdentifier 'S-1-5-32-544'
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
  Set-Acl -LiteralPath $path -AclObject $acl
}

function Initialize-TaskDir {
  if (-not (Test-Path -LiteralPath $TaskDir)) { New-Item -ItemType Directory -Path $TaskDir -Force | Out-Null }
  Set-SiloTaskAcl $TaskDir
}

function Publish-TaskScript {
  Initialize-TaskDir
  if ($PSCommandPath -and (Test-Path -LiteralPath $PSCommandPath)) {
    Copy-Item -LiteralPath $PSCommandPath -Destination $TaskScript -Force
  }
  if (Test-Path -LiteralPath $TaskScript) { Set-SiloTaskAcl $TaskScript }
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
  if ($PSCommandPath -and (Test-Path -LiteralPath $PSCommandPath) -and (Test-Path -LiteralPath $TaskScript)) {
    $h1 = (Get-FileHash -LiteralPath $PSCommandPath -Algorithm SHA256).Hash
    $h2 = (Get-FileHash -LiteralPath $TaskScript -Algorithm SHA256).Hash
    if ($h1 -eq $h2) { $needCopy = $false }
  }
  if ($needCopy) {
    Publish-TaskScript
    Say 'Updated the automatic-clean copy in C:\ProgramData\SiloCleaner.'
  } else {
    Initialize-TaskDir
    if (Test-Path -LiteralPath $TaskScript) { Set-SiloTaskAcl $TaskScript }
  }
  $argNow = ''
  try { $argNow = [string]$t.Actions[0].Arguments } catch { }
  $want = Get-TaskArg (Test-TaskEmptiesBin $t)
  if ($argNow -ne $want) {
    $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $want
    Set-ScheduledTask -TaskName $TaskName -Action $action | Out-Null
    Say 'Pointed the automatic-clean task at C:\ProgramData\SiloCleaner.'
  }
}

function Register-AutoTask([string]$freq, [datetime]$at, [bool]$bin = $false) {
  Publish-TaskScript
  $arg = Get-TaskArg $bin
  $desc = 'Silo Cleaner: cleans only safe junk files (temp files, old update downloads, crash reports).'
  if ($bin) { $desc = 'Silo Cleaner: cleans safe junk files (temp files, old update downloads, crash reports) and empties the Recycle Bin.' }
  $action = New-ScheduledTaskAction -Execute 'powershell.exe' -Argument $arg
  if ($freq -eq 'Weekly') { $trigger = New-ScheduledTaskTrigger -Weekly -DaysOfWeek Sunday -At $at }
  else { $trigger = New-ScheduledTaskTrigger -Daily -At $at }
  $me = [Security.Principal.WindowsIdentity]::GetCurrent().Name
  $principal = New-ScheduledTaskPrincipal -UserId $me -LogonType Interactive -RunLevel Highest
  $settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Hours 1)
  Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger $trigger -Principal $principal -Settings $settings -Description $desc -Force | Out-Null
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
  } catch { Say ('Auto clean error: ' + $_.Exception.Message) }
  exit 0
}

# ====================================================================
#  REGISTRY (conservative)
# ====================================================================
function Get-Hive($h) { if ($h -eq 'HKCU') { [Microsoft.Win32.Registry]::CurrentUser } else { [Microsoft.Win32.Registry]::LocalMachine } }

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
  } catch { return $false }
  return (-not (Test-Path -LiteralPath $p))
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
    $k = (Get-Hive $r.Hive).OpenSubKey($r.Path)
    if (-not $k) { continue }
    foreach ($n in $k.GetSubKeyNames()) {
      $sk = $k.OpenSubKey($n); if (-not $sk) { continue }
      $dn = $sk.GetValue('DisplayName')
      if (-not $dn -or $sk.GetValue('SystemComponent') -eq 1) { $sk.Close(); continue }
      $us = [string]$sk.GetValue('UninstallString')
      $isMsi = ($sk.GetValue('WindowsInstaller') -eq 1) -or ($us -match '(?i)msiexec')
      $il = $null
      $ilRaw = $sk.GetValue('InstallLocation')
      if ($ilRaw) {
        $il = [Environment]::ExpandEnvironmentVariables(([string]$ilRaw).Trim().Trim('"')).TrimEnd('\')
        if ($il -notmatch '^[A-Za-z]:\\.+') { $il = $null }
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
    $k = (Get-Hive $r.Hive).OpenSubKey($r.Path)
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
  $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($MuiPath)
  if ($k) {
    $byExe = @{}
    foreach ($vn in $k.GetValueNames()) {
      $m = [regex]::Match($vn, '^([A-Za-z]:\\.+?\.exe)(\..+)?$', 'IgnoreCase')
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
    $k = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($cp)
    if (-not $k) { continue }
    foreach ($vn in $k.GetValueNames()) {
      if ($vn -match '^[A-Za-z]:\\.+' -and (Test-Gone $vn)) {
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
          if ($k) { $k.DeleteValue($a.Value, $false); $k.Close() }
        } else {
          $cut = $a.Key.LastIndexOf('\')
          $parent = $a.Key.Substring(0, $cut); $leaf = $a.Key.Substring($cut + 1)
          $k = $base.OpenSubKey($parent, $true)
          if ($k) { $k.DeleteSubKeyTree($leaf, $false); $k.Close() }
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
    $k = (Get-Hive $d.Hive).OpenSubKey($d.Run)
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
  $wg = Get-WingetPath
  if (-not $wg) { return @() }
  $tmp = Join-Path $env:TEMP ('silo-winget-' + [guid]::NewGuid().ToString('N') + '.txt')
  $cmdline = '/c chcp 65001 >nul & "' + $wg + '" ' + $argString + ' > "' + $tmp + '" 2>&1'
  $p = Start-Process -FilePath cmd.exe -ArgumentList $cmdline -WindowStyle Hidden -PassThru
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $fs = $null; $sr = $null; $carry = ''
  $all = New-Object System.Collections.ArrayList
  try {
    while (-not $p.HasExited) {
      Pump; Start-Sleep -Milliseconds 150
      if ($sw.Elapsed.TotalSeconds -gt $timeoutSec) { try { $p.Kill() } catch { }; Say '  (timed out, stopped waiting)'; break }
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
    if ($p.HasExited) { $script:lastWingetExit = $p.ExitCode }
  } catch { }
  return $all.ToArray()
}
function Show-WingetLine([string]$l) {
  $t = $l.Trim()
  if ($t.Length -lt 3) { return }
  if ($t -match '[\u2588\u2592\u2591]') { return }
  if ($t -match '^[\d\.]+\s*[KMG]B\s*/') { return }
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
    $q = "Restart recommended`r`n`r`nSome updates need a restart to finish.`r`n`r`nRestart now?`r`n`r`nSave your work first. Choosing No lets you restart later."
    $ans = [System.Windows.Forms.MessageBox]::Show($q, 'Restart recommended', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Question, [System.Windows.Forms.MessageBoxDefaultButton]::Button2)
    if ($ans -eq [System.Windows.Forms.DialogResult]::Yes) {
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

function Get-WingetUpdates {
  $wg = Get-WingetPath
  if (-not $wg) { return $null }
  $lines = @(Invoke-Winget 'upgrade --accept-source-agreements --disable-interactivity' 180 $false)
  $hi = -1
  for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i] -match '^\s*Name\s+Id\s+Version\s+Available') { $hi = $i; break } }
  $res = New-Object System.Collections.ArrayList
  if ($hi -lt 0) { return ,@() }
  $h = $lines[$hi]
  $idI  = [regex]::Match($h, '\bId\b').Index
  $verI = [regex]::Match($h, '\bVersion\b').Index
  $avI  = [regex]::Match($h, '\bAvailable\b').Index
  $srcM = [regex]::Match($h, '\bSource\b')
  $srcI = -1; if ($srcM.Success) { $srcI = $srcM.Index }
  for ($i = $hi + 2; $i -lt $lines.Count; $i++) {
    $ln = $lines[$i]
    if ($ln -match '^\s*\d+\s+upgrades?\s+available') { break }
    if ($ln.Trim() -eq '') { if ($res.Count -gt 0) { break } else { continue } }
    if ($ln.Length -lt $verI) { continue }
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
    $k = (Get-Hive $r.Hive).OpenSubKey($r.Path)
    if (-not $k) { continue }
    foreach ($n in $k.GetSubKeyNames()) {
      $sk = $k.OpenSubKey($n); if (-not $sk) { continue }
      $dn = $sk.GetValue('DisplayName'); $us = $sk.GetValue('UninstallString')
      if ($dn -and $us -and $sk.GetValue('SystemComponent') -ne 1 -and -not $sk.GetValue('ParentKeyName')) {
        $ver = [string]$sk.GetValue('DisplayVersion')
        $key = ([string]$dn) + '|' + $ver
        if (-not $seen.ContainsKey($key)) {
          $seen[$key] = 1
          [int64]$sz = 0; $es = $sk.GetValue('EstimatedSize'); if ($es) { $sz = [int64]$es * 1KB }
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
$SleepProtectRx = '^(System|Idle|Registry|Memory Compression|Secure System|smss|csrss|wininit|winlogon|services|lsass|lsaiso|svchost|dwm|explorer|fontdrvhost|sihost|ctfmon|RuntimeBroker|SearchHost|SearchApp|SearchIndexer|SearchUI|StartMenuExperienceHost|ShellExperienceHost|TextInputHost|audiodg|conhost|OpenConsole|dllhost|taskhostw|WmiPrvSE|ApplicationFrameHost|LockApp|LogonUI|spoolsv|WUDFHost|dasHost|sppsvc|MsMpEng|MpDefenderCoreService|MsSense|NisSrv|SecurityHealthService|SecurityHealthSystray|SgrmBroker|smartscreen|powershell|powershell_ise|pwsh|cmd|wscript|cscript|vmmem|vmcompute|CompPkgSrv|backgroundTaskHost|MoUsoCoreWorker|TrustedInstaller|TiWorker|wlanext|Norton.*|NS|nsWscSvc|Aura.*|Avast.*|AVG.*|avp|Kaspersky.*|McAfee.*|mfe.*|mbam.*|bdagent|bdservicehost|Bitdefender.*|grok.*|cursor.*|SiloCleaner.*)$'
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
    foreach ($o in @($raw | ConvertFrom-Json)) {
      $total++
      $id = [int]$o.Pid
      $p = Get-Process -Id $id -ErrorAction SilentlyContinue
      if ($p -and $p.ProcessName -eq [string]$o.Name -and [int64]$o.Start -ne 0 -and (Get-ProcStart $p) -eq [int64]$o.Start) {
        $script:sleepState[$id] = @{ Pid = $id; Start = [int64]$o.Start; Name = [string]$o.Name }
      }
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
  if ($sampleMs -gt 0) { Start-Sleep -Milliseconds $sampleMs }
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
    $cpu = [math]::Min(100, [math]::Round($e.Cpu, 1))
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
    $h = [SiloSleep]::OpenProcess(([SiloSleep]::SETINFO -bor [SiloSleep]::QUERYLTD), $false, $id)
    if ($h -ne [IntPtr]::Zero) {
      try { $ecoOk = [SiloSleep]::SetEco($h, $on) } catch { $ecoOk = $false } finally { [void][SiloSleep]::CloseHandle($h) }
    }
    $prioOk = $false
    try {
      $cur = [string]$p.PriorityClass
      if ($on) {
        if (-not $script:ecoState.ContainsKey($id)) { $script:ecoState[$id] = $cur }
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
    } else { $failed++ }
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
    if (-not $p) { continue }
    if (Test-SleepProtected $p.ProcessName $id) { continue }
    try { Stop-Process -Id $id -Force -ErrorAction Stop; $n++ } catch { }
  }
  foreach ($x in @($ids)) { $script:sleepState.Remove([int]$x); $script:ecoState.Remove([int]$x) }
  Save-SleepState
  return $n
}

# ====================================================================
#  SCHEDULE
# ====================================================================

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
  if ($null -eq $up) { Write-Host 'UPDATES: winget not found' } else {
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
$script:healthReady = $false

function Ask($text) { return ([System.Windows.Forms.MessageBox]::Show($text, 'Silo Cleaner', 'YesNo', 'Question') -eq 'Yes') }
function Tell($text) { [void][System.Windows.Forms.MessageBox]::Show($text, 'Silo Cleaner') }

function Run-Busy([scriptblock]$sb) {
  if ($script:busy) { Tell 'Please wait, something else is still running.'; return }
  $script:busy = $true; $form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
  try { & $sb } catch { Say ('Something went wrong: ' + $_.Exception.Message) }
  finally { $script:busy = $false; $form.Cursor = [System.Windows.Forms.Cursors]::Default }
}

function New-Btn($text, $w) {
  $b = New-Object System.Windows.Forms.Button
  $b.Text = $text; $b.Size = New-Object System.Drawing.Size($w, 34)
  $b.Margin = New-Object System.Windows.Forms.Padding(0, 4, 8, 0)
  return $b
}

function New-Page($title, $intro, $introH) {
  $tp = New-Object System.Windows.Forms.TabPage
  $tp.Text = $title; $tp.Padding = New-Object System.Windows.Forms.Padding(8)
  $tl = New-Object System.Windows.Forms.TableLayoutPanel
  $tl.Dock = 'Fill'; $tl.ColumnCount = 1; $tl.RowCount = 3
  [void]$tl.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 100)))
  [void]$tl.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Absolute', $introH)))
  [void]$tl.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Absolute', 46)))
  [void]$tl.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 100)))
  $lbl = New-Object System.Windows.Forms.Label
  $lbl.Text = $intro; $lbl.AutoSize = $false; $lbl.Dock = 'Fill'
  $flow = New-Object System.Windows.Forms.FlowLayoutPanel
  $flow.Dock = 'Fill'; $flow.WrapContents = $false
  $tl.Controls.Add($lbl, 0, 0); $tl.Controls.Add($flow, 0, 1)
  $tp.Controls.Add($tl)
  return @{ Page = $tp; Table = $tl; Flow = $flow }
}

function Set-Body($pg, $ctrl) { $ctrl.Dock = 'Fill'; $pg.Table.Controls.Add($ctrl, 0, 2) }

function New-Lv($cols, [bool]$checks) {
  $lv = New-Object System.Windows.Forms.ListView
  $lv.View = 'Details'; $lv.FullRowSelect = $true; $lv.GridLines = $true; $lv.HideSelection = $false
  $lv.CheckBoxes = $checks; $lv.Dock = 'Fill'
  foreach ($c in $cols) { [void]$lv.Columns.Add($c[0], $c[1]) }
  return $lv
}

function New-InfoLabel($text) {
  $l = New-Object System.Windows.Forms.Label
  $l.Text = $text; $l.AutoSize = $true; $l.Margin = New-Object System.Windows.Forms.Padding(8, 12, 0, 0)
  return $l
}

$form = New-Object System.Windows.Forms.Form
$form.Text = 'Silo Cleaner'
$form.Size = New-Object System.Drawing.Size(960, 740)
$form.MinimumSize = New-Object System.Drawing.Size(900, 650)
$form.StartPosition = 'CenterScreen'
$form.Font = New-Object System.Drawing.Font('Segoe UI', 9.5)

$main = New-Object System.Windows.Forms.TableLayoutPanel
$main.Dock = 'Fill'; $main.ColumnCount = 1; $main.RowCount = 2
[void]$main.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 100)))
[void]$main.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 100)))
[void]$main.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Absolute', 150)))
$form.Controls.Add($main)

$tabs = New-Object System.Windows.Forms.TabControl
$tabs.Dock = 'Fill'
$main.Controls.Add($tabs, 0, 0)

$log = New-Object System.Windows.Forms.TextBox
$log.Multiline = $true; $log.ScrollBars = 'Vertical'; $log.ReadOnly = $true; $log.Dock = 'Fill'
$main.Controls.Add($log, 0, 1)
$script:logBox = $log

$adminNote = if ($isAdmin) { 'Running as admin: everything can be cleaned.' } else { 'NOT running as admin: items marked [needs admin] will be skipped. Use Silo Cleaner.bat.' }

# ---------- 1. Health Check ----------
$pgH = New-Page 'Health Check' ("One click to look at your PC: junk files, programs that start with Windows, and apps that have updates.`r`n" + $adminNote) 52
$btnHCheck = New-Btn 'Check my PC' 150
$btnHFix = New-Btn 'Fix safe items' 150
$btnHFix.Enabled = $false
$btnHShortcut = New-Btn 'Desktop shortcut' 150
$pgH.Flow.Controls.Add($btnHCheck); $pgH.Flow.Controls.Add($btnHFix); $pgH.Flow.Controls.Add($btnHShortcut)
$pgH.Table.RowCount = 4
$pgH.Table.RowStyles.Clear()
[void]$pgH.Table.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Absolute', 52)))
[void]$pgH.Table.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Absolute', 46)))
[void]$pgH.Table.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Absolute', 56)))
[void]$pgH.Table.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 100)))
$lblHFix = New-Object System.Windows.Forms.Label
$lblHFix.Text = '"Fix safe items" cleans temp files, old update downloads and crash reports. It then asks before emptying the Recycle Bin, and you can skip that. Never browsers, cookies or games.'
$lblHFix.AutoSize = $false
$lblHFix.Dock = 'Fill'
$pgH.Table.Controls.Add($lblHFix, 0, 2)
$txtH = New-Object System.Windows.Forms.TextBox
$txtH.Multiline = $true; $txtH.ReadOnly = $true; $txtH.ScrollBars = 'Vertical'; $txtH.Font = New-Object System.Drawing.Font('Segoe UI', 11)
$txtH.Text = 'Press "Check my PC" to start.'
$txtH.Dock = 'Fill'
$pgH.Table.Controls.Add($txtH, 0, 3)
[void]$tabs.TabPages.Add($pgH.Page)

# ---------- 2. Custom Clean ----------
$pgC = New-Page 'Custom Clean' ("Tick what you want gone, press Scan to see sizes, then Clean.`r`nPrivacy items start UNTICKED. Cookies log you out of websites (you'll have to sign in again). A browser that is open is skipped. Firefox history isn't offered because Firefox keeps it in the same file as your bookmarks.") 84
$btnCScan = New-Btn 'Scan' 120; $btnCClean = New-Btn 'Clean' 120
$lblCTotal = New-InfoLabel ''
$pgC.Flow.Controls.Add($btnCScan); $pgC.Flow.Controls.Add($btnCClean); $pgC.Flow.Controls.Add($lblCTotal)
$list = New-Object System.Windows.Forms.CheckedListBox
$list.CheckOnClick = $true
foreach ($c in $cats) {
  $n = $c.Name; if ($c.Admin -and -not $isAdmin) { $n += '  [needs admin]' }
  $idx = $list.Items.Add($n); $list.SetItemChecked($idx, $c.On)
}
Set-Body $pgC $list
[void]$tabs.TabPages.Add($pgC.Page)

# ---------- 3. Registry ----------
$pgR = New-Page 'Registry' ("Looks ONLY for leftovers that point to programs that are gone: old uninstall entries, startup entries and old name/compatibility caches.`r`nBefore anything is removed, each key is saved as a .reg backup in $BackupDir. Nothing is ticked until you tick it.") 72
$btnRScan = New-Btn 'Scan registry' 130; $btnRAll = New-Btn 'Tick all' 90; $btnRFix = New-Btn 'Fix ticked' 110
$btnRRestore = New-Btn 'Restore backup...' 140; $btnROpen = New-Btn 'Open backups folder' 160
foreach ($b in @($btnRScan, $btnRAll, $btnRFix, $btnRRestore, $btnROpen)) { $pgR.Flow.Controls.Add($b) }
$lvR = New-Lv @(@('What', 260), @('Kind', 220), @('Missing file', 300), @('Where', 300)) $true
Set-Body $pgR $lvR
[void]$tabs.TabPages.Add($pgR.Page)

# ---------- 4. Startup ----------
$pgS = New-Page 'Startup' ("Programs that start when Windows starts. Turn off the ones you don't need for a faster boot.`r`nDisable is reversible (same switch Task Manager uses), nothing is deleted.") 52
$btnSRefresh = New-Btn 'Refresh' 100; $btnSEnable = New-Btn 'Enable' 100; $btnSDisable = New-Btn 'Disable' 100
foreach ($b in @($btnSRefresh, $btnSEnable, $btnSDisable)) { $pgS.Flow.Controls.Add($b) }
$lvS = New-Lv @(@('Name', 220), @('Status', 80), @('Where', 190), @('Command', 420)) $false
$lvS.MultiSelect = $true
Set-Body $pgS $lvS
[void]$tabs.TabPages.Add($pgS.Page)

# ---------- 4b. Sleep ----------
$pgSl = New-Page 'Sleep' ("Sleep = freezes an app so it uses no CPU until you wake it.  Eco = Windows' Efficiency mode: the app keeps running, but at low priority.  Stop = closes the app.`r`nSleeping does NOT free memory unless you also press Trim memory. A sleeping app looks frozen ('Not responding') until you wake it, that's normal.`r`nIf you don't need an app at all, closing it (Stop), or turning it off on the Startup tab, is better than sleeping it. System and security programs are never listed.") 108
$pgSl.Table.RowStyles[1].Height = 84
$pgSl.Flow.WrapContents = $true
$btnSlRefresh = New-Btn 'Refresh' 90; $btnSlSleep = New-Btn 'Sleep ticked' 120; $btnSlWake = New-Btn 'Wake ticked' 120; $btnSlWakeAll = New-Btn 'Wake all' 100
$btnSlEco = New-Btn 'Eco mode ticked' 140; $btnSlNormal = New-Btn 'Normal mode ticked' 160; $btnSlTrim = New-Btn 'Trim memory ticked' 160; $btnSlStop = New-Btn 'Stop ticked' 110
foreach ($b in @($btnSlRefresh, $btnSlSleep, $btnSlWake, $btnSlWakeAll, $btnSlEco, $btnSlNormal, $btnSlTrim, $btnSlStop)) { $pgSl.Flow.Controls.Add($b) }
$lvSl = New-Lv @(@('App', 260), @('Process', 150), @('Processes', 75), @('Memory (MB)', 95), @('CPU %', 65), @('Status', 100)) $true
Set-Body $pgSl $lvSl
[void]$tabs.TabPages.Add($pgSl.Page)

# ---------- 5. Software Updater ----------
$pgU = New-Page 'Software Updater' ("Checks for app updates with Windows' built-in winget. Tick the apps you want updated, then press Update selected.`r`nSteam games are left out; Steam updates those itself.") 52
$btnUCheck = New-Btn 'Check for updates' 160; $btnUGo = New-Btn 'Update selected' 150; $btnUAll = New-Btn 'Tick all' 90
foreach ($b in @($btnUCheck, $btnUGo, $btnUAll)) { $pgU.Flow.Controls.Add($b) }
$lvU = New-Lv @(@('App', 300), @('Id', 260), @('Now', 120), @('New version', 140)) $true
Set-Body $pgU $lvU
[void]$tabs.TabPages.Add($pgU.Page)

# ---------- 6. Drivers ----------
$pgD = New-Page 'Drivers' ("Look-only page: shows your graphics and AMD chipset driver versions. Silo Cleaner never installs drivers.`r`nUse the buttons to open AMD's own app or Windows Update, and install from there.") 52
$btnDRefresh = New-Btn 'Refresh' 100; $btnDAmd = New-Btn 'Open AMD software' 170; $btnDWU = New-Btn 'Windows optional updates' 200
foreach ($b in @($btnDRefresh, $btnDAmd, $btnDWU)) { $pgD.Flow.Controls.Add($b) }
$lvD = New-Lv @(@('Device', 380), @('Maker', 200), @('Driver version', 140), @('Driver date', 120)) $false
Set-Body $pgD $lvD
[void]$tabs.TabPages.Add($pgD.Page)

# ---------- 7. Tools ----------
$tpT = New-Object System.Windows.Forms.TabPage
$tpT.Text = 'Tools'; $tpT.Padding = New-Object System.Windows.Forms.Padding(4)
$tools = New-Object System.Windows.Forms.TabControl
$tools.Dock = 'Fill'
$tpT.Controls.Add($tools)
[void]$tabs.TabPages.Add($tpT)

# 7a Uninstaller
$pgX = New-Page 'Uninstaller' 'Programs installed on this PC. Pick one and press Uninstall; the program''s own uninstaller opens (after you confirm).' 30
$btnXRefresh = New-Btn 'Refresh' 100; $btnXGo = New-Btn 'Uninstall selected' 160
$lblFilter = New-InfoLabel 'Search:'
$txtFilter = New-Object System.Windows.Forms.TextBox
$txtFilter.Width = 220; $txtFilter.Margin = New-Object System.Windows.Forms.Padding(4, 10, 0, 0)
foreach ($b in @($btnXRefresh, $btnXGo, $lblFilter, $txtFilter)) { $pgX.Flow.Controls.Add($b) }
$lvX = New-Lv @(@('Program', 330), @('Publisher', 230), @('Size', 90), @('Version', 130)) $false
Set-Body $pgX $lvX
[void]$tools.TabPages.Add($pgX.Page)

# 7b Disk Analyzer
$pgK = New-Page 'Disk Analyzer' 'See what is eating your space. Read-only: nothing is deleted here. Double-click a row to open it in Explorer.' 30
$btnKPick = New-Btn 'Pick drive/folder...' 170; $btnKGo = New-Btn 'Analyze' 100; $btnKStop = New-Btn 'Stop' 80
$lblKPath = New-InfoLabel 'C:\'
foreach ($b in @($btnKPick, $btnKGo, $btnKStop, $lblKPath)) { $pgK.Flow.Controls.Add($b) }
$kTl = New-Object System.Windows.Forms.TableLayoutPanel
$kTl.ColumnCount = 1; $kTl.RowCount = 4
[void]$kTl.ColumnStyles.Add((New-Object System.Windows.Forms.ColumnStyle('Percent', 100)))
[void]$kTl.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Absolute', 24)))
[void]$kTl.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 50)))
[void]$kTl.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Absolute', 24)))
[void]$kTl.RowStyles.Add((New-Object System.Windows.Forms.RowStyle('Percent', 50)))
$k1 = New-Object System.Windows.Forms.Label; $k1.Text = 'Top 30 folders by the files sitting directly inside them:'; $k1.Dock = 'Fill'
$k2 = New-Object System.Windows.Forms.Label; $k2.Text = 'Top 30 biggest files:'; $k2.Dock = 'Fill'
$lvKF = New-Lv @(@('Size', 100), @('Folder', 700)) $false
$lvKX = New-Lv @(@('Size', 100), @('File', 700)) $false
$kTl.Controls.Add($k1, 0, 0); $kTl.Controls.Add($lvKF, 0, 1); $kTl.Controls.Add($k2, 0, 2); $kTl.Controls.Add($lvKX, 0, 3)
Set-Body $pgK $kTl
[void]$tools.TabPages.Add($pgK.Page)

# 7c Duplicate Finder
$pgP = New-Page 'Duplicate Finder' 'Finds files that are exact copies (same size and same SHA256 fingerprint). Deleting sends files to the Recycle Bin, so you can get them back. At least one copy in each set always stays.' 68
$btnPPick = New-Btn 'Pick folder...' 130; $btnPGo = New-Btn 'Find duplicates' 140; $btnPTick = New-Btn 'Tick extra copies' 150; $btnPDel = New-Btn 'Delete ticked' 120
$lblPath = New-InfoLabel ''
$lblMin = New-InfoLabel 'Ignore files under (MB):'
$numMin = New-Object System.Windows.Forms.NumericUpDown
$numMin.Minimum = 0; $numMin.Maximum = 10000; $numMin.Value = 1; $numMin.Width = 60; $numMin.Margin = New-Object System.Windows.Forms.Padding(4, 8, 0, 0)
foreach ($b in @($btnPPick, $btnPGo, $btnPTick, $btnPDel, $lblMin, $numMin)) { $pgP.Flow.Controls.Add($b) }
$lvP = New-Lv @(@('Set', 50), @('Size', 90), @('Modified', 130), @('File', 600)) $true
Set-Body $pgP $lvP
[void]$tools.TabPages.Add($pgP.Page)
$script:dupFolder = [Environment]::GetFolderPath('MyDocuments')
$lblPath.Text = $script:dupFolder
$pgP.Flow.Controls.Add($lblPath)
$script:diskFolder = 'C:\'

# ---------- 8. Schedule ----------
$tpSch = New-Object System.Windows.Forms.TabPage
$tpSch.Text = 'Schedule'; $tpSch.Padding = New-Object System.Windows.Forms.Padding(12)
$lblSch = New-Object System.Windows.Forms.Label
$lblSch.Text = "Let Silo Cleaner tidy up on its own. It only cleans the safe junk (temp files, old Windows Update downloads, crash reports). It never touches browsers, cookies or games. The Recycle Bin is only emptied if you tick that box below."
$lblSch.AutoSize = $false
$lblSch.Location = New-Object System.Drawing.Point(12, 12); $lblSch.Size = New-Object System.Drawing.Size(850, 48)
$lblSch.Anchor = 'Top,Left,Right'
$chkSch = New-Object System.Windows.Forms.CheckBox
$chkSch.Text = 'Clean safe junk automatically'; $chkSch.AutoSize = $true; $chkSch.Location = New-Object System.Drawing.Point(14, 70)
$chkSchBin = New-Object System.Windows.Forms.CheckBox
$chkSchBin.Text = 'Also empty the Recycle Bin (can''t undo!)'; $chkSchBin.AutoSize = $true; $chkSchBin.Location = New-Object System.Drawing.Point(330, 106)
$cmbSch = New-Object System.Windows.Forms.ComboBox
$cmbSch.DropDownStyle = 'DropDownList'; [void]$cmbSch.Items.AddRange(@('Daily', 'Weekly (Sundays)')); $cmbSch.SelectedIndex = 1
$cmbSch.Location = New-Object System.Drawing.Point(14, 104); $cmbSch.Width = 160
$dtpSch = New-Object System.Windows.Forms.DateTimePicker
$dtpSch.Format = 'Time'; $dtpSch.ShowUpDown = $true; $dtpSch.Value = [datetime]::Today.AddHours(12)
$dtpSch.Location = New-Object System.Drawing.Point(190, 104); $dtpSch.Width = 120
$btnSchSave = New-Btn 'Save schedule' 150; $btnSchSave.Location = New-Object System.Drawing.Point(14, 144)
$lblSchState = New-Object System.Windows.Forms.Label
$lblSchState.AutoSize = $false
$lblSchState.Location = New-Object System.Drawing.Point(14, 190); $lblSchState.Size = New-Object System.Drawing.Size(850, 24)
$lblSchState.Anchor = 'Top,Left,Right'
$lblSchLog = New-Object System.Windows.Forms.Label
$lblSchLog.Text = 'Latest automatic clean log:'; $lblSchLog.Location = New-Object System.Drawing.Point(14, 222); $lblSchLog.AutoSize = $true
$btnSchLog = New-Btn 'Refresh log' 110; $btnSchLog.Location = New-Object System.Drawing.Point(200, 214)
$txtSchLog = New-Object System.Windows.Forms.TextBox
$txtSchLog.Multiline = $true; $txtSchLog.ReadOnly = $true; $txtSchLog.ScrollBars = 'Vertical'
$txtSchLog.Location = New-Object System.Drawing.Point(14, 254); $txtSchLog.Size = New-Object System.Drawing.Size(800, 170)
$txtSchLog.Anchor = 'Top,Left,Right,Bottom'
$chkSchBin.Enabled = $false
$chkSch.Add_CheckedChanged({ $chkSchBin.Enabled = $chkSch.Checked; if (-not $chkSch.Checked) { $chkSchBin.Checked = $false } })
foreach ($c in @($lblSch, $chkSch, $cmbSch, $dtpSch, $chkSchBin, $btnSchSave, $lblSchState, $lblSchLog, $btnSchLog, $txtSchLog)) { $tpSch.Controls.Add($c) }
[void]$tabs.TabPages.Add($tpSch)

# ====================================================================
#  EVENTS
# ====================================================================

# ---- Health Check ----
function Get-RecycleCat {
  return @($cats | Where-Object { $_.Special -eq 'recycle' })[0]
}

function Get-JunkReport {
  $lines = @(); [int64]$tot = 0
  foreach ($c in $safeCats) {
    $s = Get-CatSize $c; $tot += $s
    $note = ''; if ($c.Admin -and -not $isAdmin) { $note = '  [needs admin]' }
    $lines += ('      {0}: {1}{2}' -f $c.Name, (Fmt $s), $note)
  }
  $binCat = Get-RecycleCat
  [int64]$binTotal = 0
  if ($binCat) { $binTotal = Get-CatSize $binCat }
  return @{ Total = $tot; Lines = $lines; BinTotal = $binTotal }
}

$btnHCheck.Add_Click({ Run-Busy {
  $btnHFix.Enabled = $false
  $txtH.Text = 'Checking your PC, please wait...'
  Say 'Health check: looking for junk...'
  $j = Get-JunkReport
  Say 'Health check: looking at startup programs...'
  $si = @(Get-StartupItems)
  $on = @($si | Where-Object { $_.Enabled }).Count
  Say 'Health check: looking for app updates (can take up to a minute)...'
  $up = Get-WingetUpdates
  $t = @()
  $t += ('JUNK FILES: about {0} can be safely cleaned.' -f (Fmt $j.Total))
  $t += $j.Lines
  $t += ''
  $t += ('RECYCLE BIN: about {0}. Emptying it permanently deletes those files, and "Fix safe items" will ask before doing that.' -f (Fmt $j.BinTotal))
  $t += ''
  $t += ('STARTUP: {0} programs start with Windows ({1} are turned on).' -f $si.Count, $on)
  if ($on -gt 10) { $t += '      That is quite a few. Look at the Startup tab and turn off ones you don''t need.' }
  $t += ''
  if ($null -eq $up) { $t += 'APP UPDATES: couldn''t check, because winget (Windows'' app updater) isn''t installed on this PC.' }
  elseif (@($up).Count -eq 0) { $t += 'APP UPDATES: all your apps are up to date.' }
  else {
    $t += ('APP UPDATES: {0} apps have updates waiting (see the Software Updater tab):' -f @($up).Count)
    foreach ($u in @($up)) { $t += ('      {0}  {1} -> {2}' -f $u.Name, $u.Version, $u.Available) }
  }
  if (Test-PendingReboot) {
    $t += ''
    $t += 'Restart recommended: some updates finish after a restart. Save your stuff and restart when it''s convenient.'
  }
  $txtH.Text = ($t -join "`r`n")
  $script:healthTotal = $j.Total
  $script:healthBinTotal = $j.BinTotal
  $btnHFix.Enabled = ($j.Total -gt 0 -or $j.BinTotal -gt 0)
  Say 'Health check done.'
} })

$btnHFix.Add_Click({ Run-Busy {
  $doSafe = $false
  $doBin = $false
  if ($script:healthTotal -gt 0) {
    $names = ($safeCats | ForEach-Object { '- ' + $_.Name }) -join "`r`n"
    if (-not (Ask "Clean these safe items?`r`n`r`n$names`r`n`r`n(Browsers, cookies and game caches are NOT touched.)")) { return }
    $doSafe = $true
  }
  $binCat = Get-RecycleCat
  $binSize = [int64]0
  if ($binCat) { $binSize = Get-CatSize $binCat }
  if ($binCat -and $binSize -gt 0) {
    $doBin = Ask-No ("Empty the Recycle Bin (about {0})?`r`n`r`nThis permanently deletes everything in the Recycle Bin. You cannot undo it, including files the Duplicate Finder sent there.`r`n`r`nChoose Yes to empty the Recycle Bin, or No to skip it and leave those files in the bin." -f (Fmt $binSize))
  }
  if (-not $doSafe -and -not $doBin) {
    if ($binSize -le 0) { Tell 'There is nothing to clean right now.' }
    return
  }
  $toClean = @()
  if ($doSafe) { $toClean += $safeCats }
  if ($doBin) { $toClean += $binCat }
  $freed = Invoke-Clean $toClean
  Say ('All done! Freed about ' + (Fmt $freed) + '.')
  $txtH.AppendText("`r`n`r`nFixed! Freed about " + (Fmt $freed) + '. Press "Check my PC" to look again.')
  $btnHFix.Enabled = $false
} })

$btnHShortcut.Add_Click({
  $appDir = $PSScriptRoot
  if (-not $appDir -and $PSCommandPath) { $appDir = Split-Path -Parent $PSCommandPath }
  $creator = $null
  if ($appDir) { $creator = Join-Path $appDir 'Create Desktop Shortcut.ps1' }
  if (-not $creator -or -not (Test-Path -LiteralPath $creator)) {
    Tell 'Create Desktop Shortcut.ps1 was not found next to Silo Cleaner. Unzip the full download, then try again.'
    return
  }
  try {
    $p = Start-Process -FilePath 'powershell.exe' -ArgumentList ('-NoProfile -ExecutionPolicy Bypass -STA -File "' + $creator + '"') -Wait -PassThru
    if ($p.ExitCode -eq 0) { Say 'Desktop shortcut created.' } else { Say 'Desktop shortcut was not created.' }
  } catch {
    Tell ('Could not start the shortcut helper: ' + $_.Exception.Message)
  }
})

# ---- Custom Clean ----
function Do-Scan {
  Say 'Scanning...'
  [int64]$all = 0
  for ($k = 0; $k -lt $cats.Count; $k++) {
    $c = $cats[$k]
    $s = Get-CatSize $c; $all += $s
    $n = '{0}  -  {1}' -f $c.Name, (Fmt $s)
    if ($c.Admin -and -not $isAdmin) { $n += '  [needs admin]' }
    $was = $list.GetItemChecked($k)
    $list.Items[$k] = $n; $list.SetItemChecked($k, $was)
    Pump
  }
  $lblCTotal.Text = 'Found about ' + (Fmt $all) + ' in total.'
  Say 'Scan done.'
}
$btnCScan.Add_Click({ Run-Busy { Do-Scan } })
$btnCClean.Add_Click({ Run-Busy {
  $picked = @($list.CheckedIndices)
  if ($picked.Count -eq 0) { Tell 'Nothing is ticked.'; return }
  $names = ($picked | ForEach-Object { '- ' + $cats[$_].Name }) -join "`r`n"
  $warn = ''
  if (@($picked | Where-Object { $cats[$_].Priv }).Count -gt 0) { $warn = "`r`n`r`nPrivacy items are ticked. Cookies will log you out of websites." }
  if (-not (Ask "Clean these?`r`n`r`n$names$warn")) { return }
  $list2 = @(); foreach ($k in $picked) { $list2 += $cats[$k] }
  $freed = Invoke-Clean $list2
  Say ('All done! Freed about ' + (Fmt $freed) + '.')
  Do-Scan
} })

# ---- Registry ----
function Show-RegFindings {
  $lvR.BeginUpdate(); $lvR.Items.Clear()
  foreach ($f in $script:regFound) {
    $it = New-Object System.Windows.Forms.ListViewItem($f.What)
    [void]$it.SubItems.Add($f.Kind); [void]$it.SubItems.Add([string]$f.Missing); [void]$it.SubItems.Add($f.Hive + '\' + $f.Key)
    $it.Tag = $f
    [void]$lvR.Items.Add($it)
  }
  $lvR.EndUpdate()
}
$btnRScan.Add_Click({ Run-Busy {
  Say 'Scanning the registry (read-only)...'
  $script:regFound = @(Get-RegFindings)
  Show-RegFindings
  Say ('Registry scan done: ' + $script:regFound.Count + ' leftover entries found.')
} })
$btnRAll.Add_Click({ foreach ($it in $lvR.Items) { $it.Checked = $true } })
$btnRFix.Add_Click({ Run-Busy {
  $sel = @(); foreach ($it in $lvR.CheckedItems) { $sel += $it.Tag }
  if ($sel.Count -eq 0) { Tell 'Nothing is ticked.'; return }
  if (-not (Ask ("Remove these {0} leftover registry entries?`r`n`r`nEach one is backed up first to:`r`n{1}`r`nYou can undo with 'Restore backup...'." -f $sel.Count, $BackupDir))) { return }
  $n = Invoke-RegFix $sel
  Say ("Registry: fixed $n of " + $sel.Count + '.')
  $script:regFound = @(Get-RegFindings)
  Show-RegFindings
} })
$btnRRestore.Add_Click({ Run-Busy {
  if (-not (Test-Path -LiteralPath $BackupDir)) { New-Item -ItemType Directory -Path $BackupDir -Force | Out-Null }
  $dlg = New-Object System.Windows.Forms.OpenFileDialog
  $dlg.InitialDirectory = $BackupDir; $dlg.Filter = 'Registry backups (*.reg)|*.reg'; $dlg.Title = 'Pick a backup to put back'
  if ($dlg.ShowDialog() -ne 'OK') { return }
  if (-not (Ask ("Put this backup back into Windows?`r`n`r`n" + $dlg.FileName))) { return }
  & reg.exe import $dlg.FileName 2>&1 | Out-Null
  if ($LASTEXITCODE -eq 0) { Say ('Restored: ' + $dlg.FileName) } else { Say 'Restore failed (HKLM backups need admin).' }
} })
$btnROpen.Add_Click({
  if (-not (Test-Path -LiteralPath $BackupDir)) { New-Item -ItemType Directory -Path $BackupDir -Force | Out-Null }
  Start-Process explorer.exe -ArgumentList ('"' + $BackupDir + '"')
})

# ---- Startup ----
function Show-Startup {
  $script:startItems = @(Get-StartupItems)
  $lvS.BeginUpdate(); $lvS.Items.Clear()
  foreach ($s in $script:startItems) {
    $it = New-Object System.Windows.Forms.ListViewItem($s.Name)
    $st = 'Off'; if ($s.Enabled) { $st = 'On' }
    [void]$it.SubItems.Add($st); [void]$it.SubItems.Add($s.Where); [void]$it.SubItems.Add($s.Command)
    $it.Tag = $s
    if (-not $s.Enabled) { $it.ForeColor = [System.Drawing.Color]::Gray }
    [void]$lvS.Items.Add($it)
  }
  $lvS.EndUpdate()
}
$btnSRefresh.Add_Click({ Run-Busy { Show-Startup; Say ('Startup: ' + $script:startItems.Count + ' items.') } })
function Toggle-Startup([bool]$enable) {
  if ($lvS.SelectedItems.Count -eq 0) { Tell 'Pick a program in the list first.'; return }
  foreach ($it in @($lvS.SelectedItems)) {
    $s = $it.Tag
    if (Set-StartupState $s $enable) {
      $w = 'disabled'; if ($enable) { $w = 'enabled' }
      Say ("Startup: $w '" + $s.Name + "'.")
    } else { Say ("Startup: couldn't change '" + $s.Name + "' (needs admin?).") }
  }
  Show-Startup
}
$btnSEnable.Add_Click({ Run-Busy { Toggle-Startup $true } })
$btnSDisable.Add_Click({ Run-Busy { Toggle-Startup $false } })

# ---- Sleep ----
function Ask-No($text) {
  return ([System.Windows.Forms.MessageBox]::Show($text, 'Silo Cleaner', [System.Windows.Forms.MessageBoxButtons]::YesNo, [System.Windows.Forms.MessageBoxIcon]::Warning, [System.Windows.Forms.MessageBoxDefaultButton]::Button2) -eq [System.Windows.Forms.DialogResult]::Yes)
}
function Show-Sleep([int]$ms = 600) {
  $script:sleepGroups = @(Get-SleepGroups $ms)
  $lvSl.BeginUpdate(); $lvSl.Items.Clear()
  foreach ($g in $script:sleepGroups) {
    $it = New-Object System.Windows.Forms.ListViewItem([string]$g.Name)
    [void]$it.SubItems.Add([string]$g.Proc)
    [void]$it.SubItems.Add([string]$g.Count)
    [void]$it.SubItems.Add([string]$g.MemMB)
    [void]$it.SubItems.Add(('{0:N1}' -f $g.Cpu))
    [void]$it.SubItems.Add([string]$g.Status)
    $it.Tag = $g
    if ($g.Status -eq 'Sleeping' -or $g.Status -eq 'Partly asleep') { $it.ForeColor = [System.Drawing.Color]::SteelBlue }
    elseif ($g.Status -eq 'Eco') { $it.ForeColor = [System.Drawing.Color]::SeaGreen }
    [void]$lvSl.Items.Add($it)
  }
  $lvSl.EndUpdate()
}
function Get-TickedSleep {
  $r = @()
  foreach ($it in @($lvSl.CheckedItems)) { $r += , $it.Tag }
  if ($r.Count -eq 0) { Tell 'Tick the apps you want first.' }
  return $r
}
function Confirm-Risky($g, [string]$what) {
  $w = Get-SleepWarn $g.Proc $g.Path
  if (-not $w) { return $true }
  $q = "'" + $g.Name + "' looks like " + $w + ".`r`n`r`n$what may disconnect you from online games or voice chat, or pause downloads and sound.`r`n`r`nContinue anyway?"
  return (Ask-No $q)
}
$btnSlRefresh.Add_Click({ Run-Busy { Show-Sleep; Say ('Sleep: ' + $lvSl.Items.Count + ' apps listed (' + $script:sleepHidden + ' system/protected processes hidden).') } })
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
    Say ("Sleep: woke '" + $g.Name + "' (" + $r.Ok + ' process(es)).')
  }
  Show-Sleep 300
} })
$btnSlWakeAll.Add_Click({ Run-Busy {
  $ids = @(Get-SleepingPids)
  if ($ids.Count -eq 0) { Say 'Sleep: nothing is asleep.'; return }
  $r = Set-SleepPids $ids $false
  Say ('Sleep: woke everything (' + $r.Ok + ' process(es)).')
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
  $names = ($gs | ForEach-Object { '  - ' + $_.Name }) -join "`r`n"
  if (-not (Ask-No ("Stop these apps?`r`n`r`n" + $names + "`r`n`r`nThey are asked to close nicely first. Anything you haven't saved in them can be lost."))) { Say 'Stop: cancelled.'; return }
  foreach ($g in $gs) {
    if (-not (Confirm-Risky $g 'Stopping it')) { Say ("Stop: skipped '" + $g.Name + "'."); continue }
    $ids = @(Get-GroupPids $g.Proc)
    if ($ids.Count -eq 0) { Say ("Stop: '" + $g.Name + "' is already gone."); continue }
    Say ("Stop: asking '" + $g.Name + "' to close...")
    $left = @(Close-PidsGracefully $ids 5000)
    if ($left.Count -eq 0) { Say ("Stop: '" + $g.Name + "' closed."); continue }
    if (Ask-No ("'" + $g.Name + "' didn't close. Force stop it? Unsaved work will be lost.")) {
      $n = Stop-PidsForce $left
      Say ("Stop: force stopped '" + $g.Name + "' (" + $n + ' process(es)).')
    } else { Say ("Stop: left '" + $g.Name + "' running.") }
  }
  Show-Sleep 300
} })
$form.Add_FormClosing({
  param($sender, $e)
  if ($script:sleepState.Count -gt 0) {
    if (Ask ('Wake sleeping apps before closing?' + "`r`n`r`n" + $script:sleepState.Count + ' process(es) are asleep. Choose No to leave them asleep (Silo Cleaner will remember them next time).')) {
      try { [void](Set-SleepPids @(Get-SleepingPids) $false) } catch { }
    }
  }
})


# ---- Software Updater ----
$btnUCheck.Add_Click({ Run-Busy {
  if (-not (Get-WingetPath)) { Tell 'winget (the Windows app updater) isn''t installed on this PC. You can get it free from the Microsoft Store as "App Installer".'; Say 'winget not found.'; return }
  Say 'Checking for app updates (up to a minute)...'
  $up = Get-WingetUpdates; if ($null -eq $up) { $up = @() }
  $lvU.Items.Clear()
  foreach ($u in $up) {
    $it = New-Object System.Windows.Forms.ListViewItem([string]$u.Name)
    [void]$it.SubItems.Add($u.Id); [void]$it.SubItems.Add($u.Version); [void]$it.SubItems.Add($u.Available)
    $it.Tag = $u; [void]$lvU.Items.Add($it)
  }
  Say ('Updates found: ' + $up.Count)
} })
$btnUAll.Add_Click({ foreach ($it in $lvU.Items) { $it.Checked = $true } })
$btnUGo.Add_Click({ Run-Busy {
  if (-not (Get-WingetPath)) { Tell 'winget isn''t installed on this PC.'; return }
  $sel = @(); foreach ($it in $lvU.CheckedItems) { $sel += $it.Tag }
  if ($sel.Count -eq 0) { Tell 'Nothing is ticked.'; return }
  $names = ($sel | ForEach-Object { '- ' + $_.Name }) -join "`r`n"
  if (-not (Ask "Update these apps?`r`n`r`n$names`r`n`r`nClose them first if they are open.")) { return }
  $allLines = New-Object System.Collections.ArrayList
  $exits = New-Object System.Collections.ArrayList
  $ids = @()
  foreach ($u in $sel) {
    Say ('Updating ' + $u.Name + '...')
    $wout = @(Invoke-Winget ('upgrade --id "' + $u.Id + '" --exact --silent --accept-package-agreements --accept-source-agreements --disable-interactivity') 1800 $true)
    foreach ($ln in $wout) { [void]$allLines.Add($ln) }
    [void]$exits.Add($script:lastWingetExit)
    $ids += $u.Id
    Say ('  finished ' + $u.Name)
  }
  Say 'Updates done. Press "Check for updates" to refresh the list.'
  Show-UpdateRestartNotice (Get-UpdateRestartKind $allLines $exits $ids)
} })

# ---- Drivers ----
function Show-Drivers {
  $lvD.Items.Clear()
  foreach ($d in @(Get-DriverList)) {
    $it = New-Object System.Windows.Forms.ListViewItem([string]$d.DeviceName)
    [void]$it.SubItems.Add([string]$d.Manufacturer); [void]$it.SubItems.Add([string]$d.DriverVersion)
    $dd = ''; if ($d.DriverDate) { $dd = ([datetime]$d.DriverDate).ToString('yyyy-MM-dd') }
    [void]$it.SubItems.Add($dd)
    [void]$lvD.Items.Add($it)
  }
}
$btnDRefresh.Add_Click({ Run-Busy { Show-Drivers; Say ('Drivers listed: ' + $lvD.Items.Count) } })
$btnDAmd.Add_Click({
  $p = Join-Path $env:ProgramFiles 'AMD\CNext\CNext\RadeonSoftware.exe'
  if (Test-Path -LiteralPath $p) { Start-Process -FilePath $p; Say 'Opened AMD Software: Adrenalin Edition.' }
  else { Start-Process 'https://www.amd.com/en/support/download/drivers.html'; Say 'AMD Adrenalin not found, opened the AMD driver download page.' }
})
$btnDWU.Add_Click({ Start-Process 'ms-settings:windowsupdate-optionalupdates'; Say 'Opened Windows Update optional updates.' })

# ---- Tools: Uninstaller ----
function Show-Apps {
  $f = $txtFilter.Text.Trim()
  $lvX.BeginUpdate(); $lvX.Items.Clear()
  foreach ($a in $script:apps) {
    if ($f -and $a.Name -notlike ('*' + [WildcardPattern]::Escape($f) + '*')) { continue }
    $it = New-Object System.Windows.Forms.ListViewItem($a.Name)
    $sz = ''; if ($a.Size -gt 0) { $sz = Fmt $a.Size }
    [void]$it.SubItems.Add($a.Publisher); [void]$it.SubItems.Add($sz); [void]$it.SubItems.Add($a.Version)
    $it.Tag = $a; [void]$lvX.Items.Add($it)
  }
  $lvX.EndUpdate()
}
$btnXRefresh.Add_Click({ Run-Busy { $script:apps = @(Get-InstalledApps); Show-Apps; Say ('Installed programs: ' + $script:apps.Count) } })
$txtFilter.Add_TextChanged({ Show-Apps })
$btnXGo.Add_Click({ Run-Busy {
  if ($lvX.SelectedItems.Count -eq 0) { Tell 'Pick a program in the list first.'; return }
  $a = $lvX.SelectedItems[0].Tag
  if (-not (Ask ("Uninstall '" + $a.Name + "'?`r`n`r`nIts own uninstaller will open and may ask you more questions."))) { return }
  Say ('Starting the uninstaller for ' + $a.Name + '...')
  Start-Process -FilePath cmd.exe -ArgumentList ('/c "' + $a.Uninstall + '"') -WindowStyle Hidden
  Say 'Uninstaller started. Press Refresh when it is finished.'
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
  $lv.Items.Clear()
  foreach ($x in @($arr | Sort-Object Size -Descending)) {
    $it = New-Object System.Windows.Forms.ListViewItem((Fmt $x.Size)); [void]$it.SubItems.Add($x.Path); $it.Tag = $x.Path
    [void]$lv.Items.Add($it)
  }
}
$btnKPick.Add_Click({
  $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
  $dlg.Description = 'Pick a drive or folder to look at'; $dlg.SelectedPath = $script:diskFolder
  if ($dlg.ShowDialog() -eq 'OK') { $script:diskFolder = $dlg.SelectedPath; $lblKPath.Text = $script:diskFolder }
})
$btnKStop.Add_Click({ $script:cancelScan = $true })
$btnKGo.Add_Click({ Run-Busy {
  $script:cancelScan = $false
  $root = $script:diskFolder
  Say ('Looking through ' + $root + ' (press Stop any time)...')
  $topF = New-Object System.Collections.ArrayList
  $topD = New-Object System.Collections.ArrayList
  [int64]$minF = 0; [int64]$minD = 0
  $stack = New-Object 'System.Collections.Generic.Stack[string]'
  $stack.Push($root)
  [int64]$fileCount = 0; $dirCount = 0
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
    $dirCount++
    if (($dirCount % 200) -eq 0) { $lblKPath.Text = ('{0}   (looked at {1:N0} files...)' -f $root, $fileCount) }
    Pump
  }
  $lblKPath.Text = $root
  Fill-Top $lvKF $topD; Fill-Top $lvKX $topF
  if ($script:cancelScan) { Say ('Stopped early. Showing what was found in ' + $fileCount + ' files.') } else { Say ('Done. Looked at {0:N0} files.' -f $fileCount) }
} })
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
  $dlg = New-Object System.Windows.Forms.FolderBrowserDialog
  $dlg.Description = 'Pick a folder to look for duplicate files in'; $dlg.SelectedPath = $script:dupFolder
  if ($dlg.ShowDialog() -eq 'OK') { $script:dupFolder = $dlg.SelectedPath; $lblPath.Text = $script:dupFolder }
})
function Test-ProtectedFolder($p) {
  $x = $p.TrimEnd('\')
  foreach ($r in @($env:WINDIR, $env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData)) {
    if ($r -and ($x -ieq $r -or $x.StartsWith($r + '\', [StringComparison]::OrdinalIgnoreCase))) { return $true }
  }
  return $false
}
$btnPGo.Add_Click({ Run-Busy {
  $root = $script:dupFolder
  if (Test-ProtectedFolder $root) { Tell 'That folder belongs to Windows or your programs. Pick one of your own folders (Documents, Pictures, Downloads...).'; return }
  [int64]$minBytes = [int64]$numMin.Value * 1MB
  Say ('Looking for duplicates in ' + $root + '...')
  $bySize = @{}
  $stack = New-Object 'System.Collections.Generic.Stack[string]'
  $stack.Push($root); $n = 0
  while ($stack.Count -gt 0) {
    $d = $stack.Pop(); $di = New-Object System.IO.DirectoryInfo($d)
    try { $files = $di.GetFiles() } catch { $files = @() }
    foreach ($f in $files) {
      if ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
      if ($f.Length -le 0 -or $f.Length -lt $minBytes) { continue }
      $k = [string]$f.Length
      if (-not $bySize.ContainsKey($k)) { $bySize[$k] = New-Object System.Collections.ArrayList }
      [void]$bySize[$k].Add($f); $n++
    }
    try { $subs = $di.GetDirectories() } catch { $subs = @() }
    foreach ($s in $subs) { if (-not ($s.Attributes -band [IO.FileAttributes]::ReparsePoint)) { $stack.Push($s.FullName) } }
    Pump
  }
  $cands = @($bySize.Keys | Where-Object { $bySize[$_].Count -gt 1 })
  [int]$toHash = 0; foreach ($k in $cands) { $toHash += $bySize[$k].Count }
  Say ("Checked $n files. Fingerprinting $toHash files that share a size...")
  $sha = [System.Security.Cryptography.SHA256]::Create()
  $groups = New-Object System.Collections.ArrayList
  $done = 0
  foreach ($k in $cands) {
    $byHash = @{}
    foreach ($f in $bySize[$k]) {
      try {
        $fs = [IO.File]::Open($f.FullName, 'Open', 'Read', 'ReadWrite')
        try { $h = [BitConverter]::ToString($sha.ComputeHash($fs)) } finally { $fs.Dispose() }
        if (-not $byHash.ContainsKey($h)) { $byHash[$h] = New-Object System.Collections.ArrayList }
        [void]$byHash[$h].Add($f)
      } catch { }
      $done++
      if (($done % 5) -eq 0) { $lblPath.Text = ('{0}   (fingerprinted {1} of {2})' -f $root, $done, $toHash) }
      Pump
    }
    foreach ($h in $byHash.Keys) { if ($byHash[$h].Count -gt 1) { [void]$groups.Add($byHash[$h]) } }
  }
  $lblPath.Text = $root
  $lvP.BeginUpdate(); $lvP.Items.Clear()
  $set = 0; $script:dupInfo = @{}
  foreach ($g in $groups) {
    $set++
    $script:dupInfo[$set] = $g.Count
    foreach ($f in @($g | Sort-Object LastWriteTime, FullName)) {
      $it = New-Object System.Windows.Forms.ListViewItem([string]$set)
      [void]$it.SubItems.Add((Fmt $f.Length)); [void]$it.SubItems.Add($f.LastWriteTime.ToString('yyyy-MM-dd HH:mm')); [void]$it.SubItems.Add($f.FullName)
      $it.Tag = [pscustomobject]@{ Set = $set; Path = $f.FullName; Size = [int64]$f.Length }
      [void]$lvP.Items.Add($it)
    }
  }
  $lvP.EndUpdate()
  Say ("Found $set sets of identical files.")
} })
$btnPTick.Add_Click({
  $seen = @{}
  foreach ($it in $lvP.Items) {
    $s = $it.Tag.Set
    if (-not $seen.ContainsKey($s)) { $seen[$s] = $true; $it.Checked = $false } else { $it.Checked = $true }
  }
})
$btnPDel.Add_Click({ Run-Busy {
  $sel = @(); foreach ($it in $lvP.CheckedItems) { $sel += $it }
  if ($sel.Count -eq 0) { Tell 'Nothing is ticked.'; return }
  $cnt = @{}; foreach ($it in $sel) { $s = $it.Tag.Set; if ($cnt.ContainsKey($s)) { $cnt[$s]++ } else { $cnt[$s] = 1 } }
  $okItems = @(); $blocked = 0
  foreach ($it in $sel) { if ($cnt[$it.Tag.Set] -ge $script:dupInfo[$it.Tag.Set]) { $blocked++ } else { $okItems += $it } }
  if ($blocked -gt 0) { Tell "$blocked ticked files were left alone, because you ticked EVERY copy in their set. At least one copy must stay." }
  if ($okItems.Count -eq 0) { return }
  [int64]$bytes = 0; foreach ($it in $okItems) { $bytes += $it.Tag.Size }
  if (-not (Ask ("Move {0} files ({1}) to the Recycle Bin?`r`n`r`nYou can still restore them from there." -f $okItems.Count, (Fmt $bytes)))) { return }
  $gone = 0
  foreach ($it in $okItems) {
    try {
      [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteFile($it.Tag.Path, [Microsoft.VisualBasic.FileIO.UIOption]::AllDialogs, [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin)
      $lvP.Items.Remove($it); $gone++; $script:dupInfo[$it.Tag.Set]--
    } catch { Say ("Couldn't remove " + $it.Tag.Path + ': ' + $_.Exception.Message) }
    Pump
  }
  Say ("Moved $gone files to the Recycle Bin (" + (Fmt $bytes) + ' if all went through).')
} })

# ---- Schedule ----
function Refresh-Schedule {
  $t = Get-AutoTask
  if ($t) {
    $chkSch.Checked = $true
    try {
      $tr = $t.Triggers[0]
      if ($tr.CimClass.CimClassName -match 'Weekly') { $cmbSch.SelectedIndex = 1 } else { $cmbSch.SelectedIndex = 0 }
      $dtpSch.Value = [datetime]$tr.StartBoundary
    } catch { }
    $chkSchBin.Checked = (Test-TaskEmptiesBin $t)
    $binNote = ''; if ($chkSchBin.Checked) { $binNote = ', also empties the Recycle Bin' }
    $lblSchState.Text = 'Automatic cleaning is ON (task: ' + $TaskName + $binNote + ').'
  } else {
    $chkSch.Checked = $false
    $chkSchBin.Checked = $false
    $lblSchState.Text = 'Automatic cleaning is OFF.'
  }
  if (Test-Path -LiteralPath $AutoLog) { $txtSchLog.Text = ((Get-Content -LiteralPath $AutoLog -Tail 40) -join "`r`n") } else { $txtSchLog.Text = '(no automatic clean has run yet)' }
}
$btnSchLog.Add_Click({ Refresh-Schedule })
$btnSchSave.Add_Click({ Run-Busy {
  if ($chkSch.Checked) {
    if (-not $isAdmin) { Tell 'Scheduling needs admin. Please start Silo Cleaner with the .bat file.'; return }
    $freq = 'Daily'; if ($cmbSch.SelectedIndex -eq 1) { $freq = 'Weekly' }
    $bin = [bool]$chkSchBin.Checked
    $binMsg = ''; if ($bin) { $binMsg = "`r`n`r`nIt will ALSO empty the Recycle Bin every time. Files emptied from the bin can't be brought back, including anything the Duplicate Finder sent there." }
    if (-not (Ask ("Turn on automatic cleaning ($freq at " + $dtpSch.Value.ToString('h:mm tt') + ")?`r`n`r`nIt cleans safe junk and writes a log to:`r`n$AutoLog" + $binMsg))) { return }
    Register-AutoTask $freq $dtpSch.Value $bin
    Say "Automatic cleaning is on ($freq)."
  } else {
    if (Get-AutoTask) {
      if (-not (Ask 'Turn off automatic cleaning?')) { return }
      Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
      Say 'Automatic cleaning is off.'
    }
  }
  Refresh-Schedule
} })

# first-time fill for the quick lists
$form.Add_Shown({
  Run-Busy {
    if ($isAdmin) { Sync-ScheduledCopy }
    Show-Startup; $script:apps = @(Get-InstalledApps); Show-Apps; Show-Drivers; Refresh-Schedule
    Load-SleepState; Show-Sleep 300
    if ($script:sleepState.Count -gt 0) { Say ('Sleep: ' + $script:sleepState.Count + ' process(es) are still asleep from last time. See the Sleep tab.') }
    Say 'Welcome! Start with the Health Check tab.'
  }
})

if ($TestScan) {
  Write-Host ('GUI built OK (not shown). Tabs: ' + $tabs.TabPages.Count + ', Tools sub-tabs: ' + $tools.TabPages.Count + ', custom-clean items: ' + $list.Items.Count)
  $form.Dispose()
  exit 0
}

try { [void]$form.ShowDialog() }
catch { [System.Windows.Forms.MessageBox]::Show('Silo Cleaner hit a problem: ' + $_.Exception.Message) | Out-Null }
