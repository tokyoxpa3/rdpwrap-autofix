@echo off
rem --- Do NOT chcp here. Switching the console code page to 65001 before
rem     starting powershell makes .NET report UI culture as en-US, which
rem     breaks the language detection inside the .ps1. The script sets
rem     UTF-8 itself once it is running.
title RDP Wrapper AutoFix

rem --- require administrator, self-elevate if needed ---
net session >nul 2>&1
if errorlevel 1 (
    echo Requesting administrator privileges...
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

cd /d "%~dp0"
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0RDPWrap-AutoFix.ps1" %*
set RC=%ERRORLEVEL%

echo.
if not "%RC%"=="0" echo Exit code: %RC%
pause
