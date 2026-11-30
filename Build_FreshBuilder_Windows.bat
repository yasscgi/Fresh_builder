@echo off
setlocal
cd /d "%~dp0"
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\build_windows.ps1" -Configuration Release
set "BUILD_EXIT=%ERRORLEVEL%"
if not "%BUILD_EXIT%"=="0" (
  echo Build failed. Review the error above.
) else (
  echo Windows release ZIP is in the dist folder.
)
pause
exit /b %BUILD_EXIT%
