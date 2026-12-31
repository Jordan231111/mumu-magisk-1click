@echo off
setlocal EnableExtensions DisableDelayedExpansion

set "SCRIPT_DIR=%~dp0"
set "HELPER=%SCRIPT_DIR%scripts\Kitsune.ps1"
set "CONFIG_HELPER=%SCRIPT_DIR%scripts\MuMuConfig.ps1"
set "GUEST_SCRIPT=%SCRIPT_DIR%scripts\mumu-guest-sanitize.sh"
set "KITSUNE_APK=%SCRIPT_DIR%Tools\app-release.apk"
set "POWERSHELL=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
rem Avoid inheriting incompatible PowerShell 7 modules through cmd.exe.
set "PSModulePath=%SystemRoot%\System32\WindowsPowerShell\v1.0\Modules"
set "EXIT_CODE=1"
set "QUIET_JSON="
set "DID_PUSHD="
set "PAUSE_ON_EXIT="
if "%~1"=="" set "PAUSE_ON_EXIT=1"
if defined MUMU_NO_PAUSE set "PAUSE_ON_EXIT="

if not exist "%POWERSHELL%" goto MissingPowerShell
if not exist "%HELPER%" goto MissingFiles
if not exist "%CONFIG_HELPER%" goto MissingFiles
if /i "%~1"=="play" goto EnterFolder
if /i "%~1"=="manager" goto EnterFolder
if /i "%~1"=="restore-ui" goto EnterFolder
if not exist "%GUEST_SCRIPT%" goto MissingFiles
if not exist "%KITSUNE_APK%" goto MissingFiles

:EnterFolder
pushd "%SCRIPT_DIR%"
if errorlevel 1 goto Finish
set "DID_PUSHD=1"

rem Never interpolate caller data into PowerShell code or reparse it with cmd.
set "MUMU_ARGC=0"
:Collect
if "%~1"=="" goto Run
set /a MUMU_ARGC+=1 >nul
set "MUMU_ARG_%MUMU_ARGC%=%~1"
if /i "%~1"=="--json" set "QUIET_JSON=1"
if /i "%~1"=="-json" set "QUIET_JSON=1"
shift /1
goto Collect

:Run
rem The same process handles downloaded markers, the admin check and normal execution.
"%POWERSHELL%" -NoProfile -ExecutionPolicy RemoteSigned -Command ^
 "$ErrorActionPreference='Stop'; try {" ^
 "$argv=@(); for($i=1;$i -le [int]$env:MUMU_ARGC;$i++){ $argv += [Environment]::GetEnvironmentVariable('MUMU_ARG_'+$i) };" ^
 "foreach($path in @($env:HELPER,$env:CONFIG_HELPER)){ if((Get-Item -LiteralPath $path -Stream Zone.Identifier -ErrorAction SilentlyContinue)){ Unblock-File -LiteralPath $path } };" ^
 "$principal=[Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent());" ^
 "if($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator) -or $argv -contains '--help' -or $argv -contains '-help' -or $argv[0] -in @('play','manager')){ & $env:HELPER @argv; exit $LASTEXITCODE };" ^
 "$q=[char]34; $line='-NoProfile -ExecutionPolicy RemoteSigned -File'; foreach($value in (@($env:HELPER)+$argv)){ if($value.Contains($q)){throw 'Invalid quote in argument.'}; $line+=' '+$q+($value -replace '(\\+)\z','$1$1')+$q };" ^
 "$child=Start-Process -FilePath $env:POWERSHELL -Verb RunAs -WorkingDirectory $PWD.Path -ArgumentList $line -PassThru; try { $child.WaitForExit(); exit $child.ExitCode } finally { $child.Dispose() }" ^
 "} catch { [Console]::Error.WriteLine($_.Exception.Message); exit 1 }"
set "EXIT_CODE=%errorlevel%"
goto Finish

:MissingFiles
echo One or more required repository files are missing.
echo Run Kitsune.bat from a complete clone or release archive; it never downloads or executes replacement code at runtime.
goto Finish

:MissingPowerShell
echo Windows PowerShell was not found. This tool requires Windows PowerShell 5.1.
goto Finish

:Finish
if defined DID_PUSHD popd
if not defined QUIET_JSON if not "%EXIT_CODE%"=="0" echo Kitsune failed with exit code %EXIT_CODE%. See the error above.
if defined PAUSE_ON_EXIT pause
exit /b %EXIT_CODE%
