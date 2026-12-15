@echo off
rem ==========================================================================
rem  PSI Tops - generar la app Android (APK)
rem
rem  Uso (desde la carpeta del proyecto):
rem      empaquetar_apk.bat
rem      empaquetar_apk.bat http://IP-DEL-SERVIDOR:8000
rem
rem  La URL es la del backend (API). Si no se indica, usa la guardada en
rem  deploy\api_base.txt (la misma de empaquetar_web.bat) y, si no hay
rem  ninguna, la que trae la app por defecto.
rem
rem  Resultado: dist\psi_tops.apk  (se copia al celular y se instala)
rem  El celular tiene que estar en una red desde la que se llegue al servidor.
rem ==========================================================================
setlocal
cd /d "%~dp0"

set "CFG=deploy\api_base.txt"
set "API_BASE=%~1"
if "%API_BASE%"=="" if exist "%CFG%" set /p API_BASE=<"%CFG%"

set "DEFINE="
if not "%API_BASE%"=="" set "DEFINE=--dart-define=API_BASE=%API_BASE%"

echo.
echo === 1/3 Dependencias ===
call flutter pub get
if errorlevel 1 goto :error

echo.
echo === 2/3 Compilando el APK ===
if not "%API_BASE%"=="" echo     API: %API_BASE%
call flutter build apk --release %DEFINE%
if errorlevel 1 goto :error

echo.
echo === 3/3 Copiando ===
if not exist "build\app\outputs\flutter-apk\app-release.apk" goto :error
if not exist "dist" mkdir "dist"
copy /y "build\app\outputs\flutter-apk\app-release.apk" "dist\psi_tops.apk" >nul
if errorlevel 1 goto :error

echo.
echo LISTO: dist\psi_tops.apk
if not "%API_BASE%"=="" echo   API configurada: %API_BASE%
exit /b 0

:error
echo.
echo ERROR: no se pudo generar el APK. Revisa el mensaje de arriba.
echo Si dice "Building with plugins requires symlink support", activa el
echo Modo de desarrollador de Windows:  start ms-settings:developers
exit /b 1
