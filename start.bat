@echo off
cd /d "%~dp0"
where py >nul 2>&1
if %errorlevel%==0 (
    py -3 "%~dp0dingdong_setup.py" %*
) else (
    python "%~dp0dingdong_setup.py" %*
)
pause
