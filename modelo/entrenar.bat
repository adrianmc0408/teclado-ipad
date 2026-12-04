@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
title Entrenando el modelo del teclado

rem ---- Python
set "PY="
where py >nul 2>nul && set "PY=py -3"
if not defined PY ( where python >nul 2>nul && set "PY=python" )
if not defined PY (
  echo No encuentro Python. Instala Python 3.11 o 3.12 desde https://www.python.org/downloads/
  echo y marca "Add python.exe to PATH" durante la instalacion.
  pause & exit /b 1
)

rem ---- Pagina de progreso en el navegador
if not exist "progreso.js" (
  > progreso.js echo window.PROGRESO = {"fase":"datos","datos_hecho":0,"datos_total":0,"fuente":"Instalando PyTorch y preparando el entorno..."};
)
start "" "%~dp0progreso.html"

rem ---- Entorno virtual con PyTorch para CUDA
if not exist ".venv\Scripts\python.exe" (
  echo Creando entorno virtual...
  %PY% -m venv .venv || ( echo No se pudo crear el entorno. & pause & exit /b 1 )
)
set "VPY=.venv\Scripts\python.exe"

"%VPY%" -c "import torch,sys; sys.exit(0 if torch.cuda.is_available() else 1)" >nul 2>nul
if errorlevel 1 (
  echo Instalando PyTorch con soporte para la GPU NVIDIA, unos 3 GB. Tarda un rato...
  "%VPY%" -m pip install --upgrade pip
  "%VPY%" -m pip install torch --index-url https://download.pytorch.org/whl/cu128 || "%VPY%" -m pip install torch --index-url https://download.pytorch.org/whl/cu126
)
"%VPY%" -m pip install -q -r requirements.txt

"%VPY%" -c "import torch; print('GPU detectada:', torch.cuda.get_device_name(0) if torch.cuda.is_available() else 'NINGUNA')"

rem ---- Paso 1: datos (solo la primera vez)
if not exist "datos\tokens_train.bin" (
  echo.
  echo === Paso 1/2: descargando y preparando texto en espanol ===
  "%VPY%" preparar_datos.py || ( echo Fallo al preparar los datos. & pause & exit /b 1 )
)

rem ---- Paso 2: entrenamiento (por defecto 60 minutos; cambia con: entrenar.bat --minutos 120)
echo.
echo === Paso 2/2: entrenando en la GPU ===
"%VPY%" entrenar.py %* || ( echo Fallo el entrenamiento. & pause & exit /b 1 )

echo.
"%VPY%" probar.py --demo
pause
