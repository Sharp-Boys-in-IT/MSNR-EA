@echo off
cd /d "%~dp0"
set PY="C:\Users\Local_Account\AppData\Local\Programs\Python\Python312\python.exe"
%PY% -m pip install -r requirements.txt

curl.exe --noproxy "*" --silent --fail --max-time 2 http://127.0.0.1:8787/ >nul 2>&1
if not errorlevel 1 (
    echo Alchemist Mobile Bridge is already running at http://127.0.0.1:8787
    start "" http://127.0.0.1:8787/
    timeout /t 3 /nobreak >nul
    exit /b 0
)

%PY% server.py
pause
