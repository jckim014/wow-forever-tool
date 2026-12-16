@echo off
title Apply EllesmereUI patch
cd /d "%~dp0..\.."
echo BavvbBuffOrder: your reminder icon order in EllesmereUI
echo.
set FAILED=
"C:\nvm4w\nodejs\node.exe" tools\ellesmere-patch\apply.mjs
if errorlevel 1 set FAILED=1
echo.
if defined FAILED (
  echo FAILED - tell Claude what it says above.
) else (
  echo Done. Type /reload in game.
)
echo.
pause
