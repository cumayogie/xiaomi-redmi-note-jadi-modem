@echo off
title Xiaomi Redmi Note Jadi Modem - installer
echo.
echo  Xiaomi Redmi Note Jadi Modem - installer
echo  ----------------------------------------
echo  Pastikan: HP sudah root Magisk, USB debugging nyala, kabel data tercolok,
echo  dan komputer ini sudah diizinkan di HP.
echo.
rem Opsi diteruskan ke install.ps1, mis. install.cmd -DryRun atau install.cmd -Ask
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1" -Yes %*
echo.
pause