@echo off
chcp 65001 >nul
title 护眼提醒 - 安装
echo.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0install.ps1"
if errorlevel 1 (
    echo.
    echo  安装过程出错了。请把上面的内容截图发给我。
)
echo.
pause
