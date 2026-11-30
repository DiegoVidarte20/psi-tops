@echo off
rem ==========================================================================
rem  PSI Tops - empaquetar la web para el servidor
rem
rem  Uso (desde la carpeta del proyecto):
rem      empaquetar_web.bat http://IP-DEL-SERVIDOR:8000
rem
rem  La URL es la del backend (API). Queda guardada en deploy\api_base.txt,
rem  asi que las siguientes veces basta con:
rem      empaquetar_web.bat
rem
rem  Resultado: dist\psi_tops_web.tgz  (web compilada + nginx + docker compose)
rem  Como subirlo y levantarlo en el servidor: deploy\web\LEEME.txt
rem ==========================================================================
setlocal
cd /d "%~dp0"

set "CFG=deploy\api_base.txt"
set "API_BASE=%~1"
if "%API_BASE%"=="" if exist "%CFG%" set /p API_BASE=<"%CFG%"
if "%API_BASE%"=="" goto :sin_url

>"%CFG%" echo %API_BASE%

echo.
echo === 1/3 Dependencias ===
call flutter pub get
if errorlevel 1 goto :error

echo.
echo === 2/3 Compilando la web - API: %API_BASE% ===
rem --no-web-resources-cdn: el motor grafico (CanvasKit) va dentro del paquete
rem en vez de bajarse de Internet; necesario en una red de planta sin salida.
call flutter build web --release --no-web-resources-cdn --dart-define=API_BASE=%API_BASE%
if errorlevel 1 goto :error

echo.
echo === 3/3 Armando el paquete ===
if exist "dist\psi_tops_web" rmdir /s /q "dist\psi_tops_web"
mkdir "dist\psi_tops_web\web"
xcopy "build\web" "dist\psi_tops_web\web" /e /i /q /y >nul
if errorlevel 1 goto :error
copy /y "deploy\web\nginx.conf" "dist\psi_tops_web\" >nul
if errorlevel 1 goto :error
copy /y "deploy\web\docker-compose.yml" "dist\psi_tops_web\" >nul
if errorlevel 1 goto :error
copy /y "deploy\web\LEEME.txt" "dist\psi_tops_web\" >nul
if errorlevel 1 goto :error
>"dist\psi_tops_web\API_BASE.txt" echo %API_BASE%
if exist "dist\psi_tops_web.tgz" del /q "dist\psi_tops_web.tgz"
tar -czf dist/psi_tops_web.tgz -C dist psi_tops_web
if errorlevel 1 goto :error

echo.
echo LISTO: dist\psi_tops_web.tgz
echo   API configurada: %API_BASE%
echo   Siguiente paso:  deploy\web\LEEME.txt
exit /b 0

:sin_url
echo.
echo Falta la URL del backend. Ejemplo:
echo     empaquetar_web.bat http://192.168.1.50:8000
exit /b 1

:error
echo.
echo ERROR: el empaquetado fallo. Revisa el mensaje de arriba.
exit /b 1
