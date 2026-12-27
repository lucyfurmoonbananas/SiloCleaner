@echo off
rem Opens Silo Cleaner as admin (Windows will ask Yes/No once).
set "SC_DIR=%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process powershell -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""%SC_DIR:'=''%SiloCleaner.ps1""'"
