@echo off
setlocal
"%~dp0runtime\node.exe" "%~dp0windows-launcher.mjs" %*
set "RESULT=%ERRORLEVEL%"
if not "%RESULT%"=="0" pause
exit /b %RESULT%
