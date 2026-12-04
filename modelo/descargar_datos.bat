@echo off
chcp 65001 >nul
setlocal
cd /d "%~dp0"
title Descargando datos del entrenamiento
set "BASE=https://github.com/adrianmc0408/teclado-ipad/releases/download/datos-entrenamiento"
if not exist datos mkdir datos
if not exist salida mkdir salida
echo Descargando texto preparado (unos 300 MB)...
curl -L --fail -o datos\tokens_train.bin "%BASE%/tokens_train.bin" || goto error
curl -L --fail -o datos\tokens_val.bin "%BASE%/tokens_val.bin" || goto error
curl -L --fail -o datos\vocab_es.tsv "%BASE%/vocab_es.tsv" || goto error
echo Descargando punto de guardado y modelo...
curl -L --fail -o salida\checkpoint.pt "%BASE%/checkpoint.pt" || goto error
curl -L --fail -o salida\modelo_es.bin "%BASE%/modelo_es.bin" || goto error
copy /y datos\vocab_es.tsv salida\vocab_es.tsv >nul
echo.
echo Listo. Para seguir entrenando:
echo     entrenar.bat --seguir --minutos 90 --batch 128
pause
exit /b 0
:error
echo No se pudo descargar. Revisa la conexion.
pause
exit /b 1
