@echo off
rem ===========================================================================
rem  CarPlay Activator for Camry 70 (bez JBL) - zapusk
rem  Pervyy zapusk otkryvaet svernutoe okno-posrednik i srazu zakryvaet sebya,
rem  chtoby chernaya konsol ne visela ryadom s programmoy.
rem ===========================================================================
cd /d "%~dp0"

if not "%~1"=="run" (
    start "CarPlay Activator" /min cmd /c ""%~f0" run"
    exit /b 0
)

rem Polnyy put: PATH u polzovatelya mozhet byt isporchen.
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%PS%" set "PS=powershell.exe"

rem Stendovye peremennye (vse nachinayutsya s CPA_) ne dolzhny popast v rabochiy zapusk.
for /f "tokens=1 delims==" %%v in ('set CPA_ 2^>nul') do set "%%v="

"%PS%" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0app\CarPlayActivator.ps1"
set "RC=%ERRORLEVEL%"
rem 0 - normalnyy vykhod; 2 - programma sama pokazala prichinu oshibki.
if "%RC%"=="0" exit /b 0
if "%RC%"=="2" exit /b 0
goto FAIL

:FAIL
rem PowerShell ne zapustilsya voobshche - programma pro eto soobshchit sama ne mozhet.
"%PS%" -NoProfile -ExecutionPolicy Bypass -Command ^
 "Add-Type -AssemblyName System.Windows.Forms; [void][Windows.Forms.MessageBox]::Show('Ne udalos zapustit CarPlay Activator (kod %RC%).' + [char]13 + [char]10 + [char]13 + [char]10 + 'Otkroy papku app i zapusti CarPlayActivator.ps1 vruchnuyu: pravyy klik -> Vypolnit s pomoshchyu PowerShell.','CarPlay Activator','OK','Error')"
exit /b 1
