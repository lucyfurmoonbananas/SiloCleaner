@echo off
rem Opens Silo Cleaner as admin (Windows will ask Yes/No once).
powershell -NoProfile -ExecutionPolicy Bypass -Command "Start-Process powershell -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""%~dp0SiloCleaner.ps1""'"
