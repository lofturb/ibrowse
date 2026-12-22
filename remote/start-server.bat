@echo off
setlocal
cd /d "%~dp0"

where node >nul 2>nul
if errorlevel 1 (
  echo Node.js 18 o superior no esta instalado.
  echo Descargalo de https://nodejs.org y vuelve a ejecutar este archivo.
  pause
  exit /b 1
)

if not exist node_modules (
  echo Instalando dependencias de IBrowse Remote...
  call npm install --no-audit --no-fund
  if errorlevel 1 (
    echo No se pudieron instalar las dependencias.
    pause
    exit /b 1
  )
)

echo.
echo Iniciando IBrowse Remote.
echo Deja esta ventana abierta mientras uses el iPad.
echo Si Windows pregunta por el firewall, permite la red privada.
echo.
node server.js
echo.
echo El servidor remoto se ha detenido.
pause
