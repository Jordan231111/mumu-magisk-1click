@echo off
setlocal EnableExtensions DisableDelayedExpansion
rem The internet-facing step finishes before Kitsune.bat can request elevation.
rem Pin raw Git bytes, including LF endings, to a single reviewed runtime commit.
set "MUMU_REVISION=5a1a7b84e0bc01293cd8fe32f339ddf40386d08d"
set "MUMU_SOURCE=https://raw.githubusercontent.com/Jordan231111/mumu-magisk-1click/%MUMU_REVISION%/"
if not defined LOCALAPPDATA (
    echo Cannot find your Local AppData folder. Use the extracted ZIP instead. 1>&2
    exit /b 1
)
set "MUMU_HOME=%LOCALAPPDATA%\MuMu-Magisk-1Click"
set "MUMU_PACKAGE=%MUMU_HOME%\%MUMU_REVISION%"
set "MUMU_WINDOW_ONLY="
for %%A in (play manager restore-ui) do if /i "%~1"=="%%A" set "MUMU_WINDOW_ONLY=1"
if defined MUMU_WINDOW_ONLY if not exist "%MUMU_PACKAGE%\" set "MUMU_PACKAGE=%MUMU_PACKAGE%-ui"
set "PSModulePath=%SystemRoot%\System32\WindowsPowerShell\v1.0\Modules"

echo Checking the MuMu Android 12 Kitsune installer...
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy RemoteSigned -Command ^
 "$ErrorActionPreference='Stop'; try {" ^
 "$files=[ordered]@{" ^
 "  'Kitsune.bat'='E9AC2DD224C8993A2E936CB898A1A383F4CDC434D2706CDEF512BDC5247BD17B';" ^
 "  'scripts/Kitsune.ps1'='01C523167574CF9FA69BC6956CBFE95F09D80FF72F08C0E8BB36C156058414D0';" ^
 "  'scripts/MuMuConfig.ps1'='A195849CF576D2FDD7FCFFD4A98C9F59C891E28001F7EC6DC1B4AE54086C51A3';" ^
 "  'scripts/mumu-guest-sanitize.sh'='BEB135ECA17B661600D2530A5618FAB90C085F87B167DEC3AF9EEF340F2B6F96';" ^
 "  'scripts/mumu-titlebar.qss'='7948AEF16C33015F8F710A4B802EB53F0767B4D1EB196E20FF65310CCE1B5B21';" ^
 "  'Tools/app-release.apk'='FAC319D2DE262FCFFF1684E13E1A5C61C486D2A773A7A8FFCFDBFE6F763A7FD4';" ^
 "};" ^
 "if($env:MUMU_WINDOW_ONLY){ $files.Remove('Tools/app-release.apk'); $files.Remove('scripts/mumu-guest-sanitize.sh') };" ^
 "function Check-Path($path) { if ([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) { throw ('Unexpected link: '+$path) } };" ^
 "function Test-Package($dir) {" ^
 "  Check-Path $dir; Check-Path ($dir+'\scripts'); if(!$env:MUMU_WINDOW_ONLY){ Check-Path ($dir+'\Tools') };" ^
 "  foreach($name in $files.Keys){" ^
 "    $path=[IO.Path]::Combine($dir,$name); Check-Path $path;" ^
 "    if((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $files[$name]){ throw ('SHA-256 mismatch: '+$name) }" ^
 "  }" ^
 "};" ^
 "$homeDir=$env:MUMU_HOME; $dest=$env:MUMU_PACKAGE;" ^
 "[void][IO.Directory]::CreateDirectory($homeDir); Check-Path $homeDir;" ^
 "if([IO.Directory]::Exists($dest)){" ^
 "  try { Test-Package $dest } catch { throw ('Cached files failed verification. Move this folder aside and retry: '+$dest+'. '+$_.Exception.Message) };" ^
 "  Write-Host 'Verified the existing installer files.'; exit 0" ^
 "};" ^
 "$stage=[IO.Path]::Combine($homeDir,[guid]::NewGuid().ToString('N'));" ^
 "[void][IO.Directory]::CreateDirectory($stage);" ^
 "try {" ^
 "  if($env:MUMU_WINDOW_ONLY){ Write-Host 'Downloading the MuMu launcher...' }else{ Write-Host 'Downloading the installer files (about 13 MB)...' };" ^
 "  $url=$env:MUMU_SOURCE+'{'+($files.Keys -join ',')+'}';" ^
 "  Push-Location -LiteralPath $stage;" ^
 "  try {" ^
 "    & ($env:SystemRoot+'\System32\curl.exe') -qfsS --proto '=https' --fail-early --create-dirs --connect-timeout 15 --max-time 120 --retry 2 -o '#1' $url;" ^
 "    if($LASTEXITCODE -ne 0){ throw ('Download failed (curl '+$LASTEXITCODE+'). Check your connection and retry.') }" ^
 "  } finally { Pop-Location };" ^
 "  Test-Package $stage;" ^
 "  [IO.Directory]::Move($stage,$dest)" ^
 "} finally {" ^
 "  if([IO.Directory]::Exists($stage)){" ^
 "    foreach($name in $files.Keys){ $path=[IO.Path]::Combine($stage,$name); if([IO.File]::Exists($path)){ [IO.File]::Delete($path) } };" ^
 "    foreach($dir in @(($stage+'\scripts'),($stage+'\Tools'),$stage)){ if([IO.Directory]::Exists($dir)){ [IO.Directory]::Delete($dir) } }" ^
 "  }" ^
 "}; exit 0" ^
 "} catch { [Console]::Error.WriteLine($_.Exception.Message); exit 1 }"
if not "%errorlevel%"=="0" exit /b 1

rem Transfer control without CALL so cmd does not expand the arguments twice.
set "MUMU_ACTION=install"
for %%A in (install prepare finalize qualify debloat play manager restore-ui) do if /i "%~1"=="%%A" set "MUMU_ACTION="
"%MUMU_PACKAGE%\Kitsune.bat" %MUMU_ACTION% %*
