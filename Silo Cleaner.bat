@echo off
rem Opens Silo Cleaner as admin (Windows will ask Yes/No once).
rem If that is declined, it opens without admin rights instead.
setlocal
set "SC_DIR=%~dp0"
if not exist "%SC_DIR%SiloCleaner.ps1" (
  echo SiloCleaner.ps1 was not found. Unzip the whole download into a folder, then try again.
  pause
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -Command "$f = Join-Path $env:SC_DIR 'SiloCleaner.ps1'; $a = '-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File ' + [char]34 + $f + [char]34; try { Start-Process powershell.exe -Verb RunAs -ArgumentList $a -ErrorAction Stop } catch { try { Start-Process powershell.exe -ArgumentList $a -ErrorAction Stop } catch { Write-Host $_.Exception.Message; exit 1 } }"
if errorlevel 1 pause
