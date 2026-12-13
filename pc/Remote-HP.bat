@echo off
rem Remote layar HP. Urutan jalur: kabel USB -> jaringan USB tethering lokal -> NetBird.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Remote-HP.ps1" %*
if errorlevel 1 pause
