@echo off
setlocal
cd /d "%~dp0"
py -3.12 -V >nul 2>&1
if errorlevel 1 (
  echo Instala Python 3.12 con Python Launcher desde python.org y vuelve a abrir Iniciar.cmd
  pause
  exit /b 1
)
if not exist ".venv\Scripts\python.exe" (
  py -3.12 -m venv .venv || goto failed
)
".venv\Scripts\python.exe" -m pip install -r requirements.txt || goto failed
".venv\Scripts\python.exe" jarvis_local.py openai
pause
exit /b
:failed
echo No se pudo preparar el entorno Python.
pause
exit /b 1
