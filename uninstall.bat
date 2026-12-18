@echo off
chcp 65001 >nul
title 护眼提醒 - 卸载
echo.
echo  即将停掉护眼提醒并删除程序与记录数据。
echo.
choice /c YN /m "  确定卸载吗"
if errorlevel 2 goto :cancel
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0uninstall.ps1"
echo.
pause
exit /b 0
:cancel
echo.
echo  已取消，什么都没动。
timeout /t 2 >nul
exit /b 0
