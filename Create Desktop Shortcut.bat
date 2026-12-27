@echo off
rem Creates a desktop shortcut that opens Silo Cleaner as administrator.
rem Does not need to run as admin. Windows will ask for admin when the shortcut is used.
powershell -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Create Desktop Shortcut.ps1"
if errorlevel 1 pause
