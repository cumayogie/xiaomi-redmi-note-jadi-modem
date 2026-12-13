@echo off
rem Buka Modem WebUI: lewat USB tethering (gateway tetap) kalau tersambung, kalau tidak lewat NetBird.
powershell -NoProfile -ExecutionPolicy Bypass -Command ". '%~dp0..\config.ps1'; $g=$Config.Gateway; if (-not (Test-Connection $g -Count 1 -Quiet)) { $g=$Config.NetBirdHost }; Start-Process ('http://'+$g+'/')"
