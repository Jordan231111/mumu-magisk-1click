@echo off
setlocal EnableExtensions DisableDelayedExpansion
rem The internet-facing step finishes before Kitsune.bat can request elevation.
rem Pin raw Git bytes, including LF endings, to a single reviewed runtime commit.
set "MUMU_REVISION=c56010986452afa5eaf1a66db98148d3455ecefa"
set "MUMU_SOURCE=https://raw.githubusercontent.com/Jordan231111/mumu-magisk-1click/%MUMU_REVISION%/"
if not defined LOCALAPPDATA (
    echo Cannot find your Local AppData folder. Use the extracted ZIP instead. 1>&2
    exit /b 1
)
set "MUMU_HOME=%LOCALAPPDATA%\MuMu-Magisk-1Click"
set "MUMU_PACKAGE=%MUMU_HOME%\%MUMU_REVISION%"
set "PSModulePath=%SystemRoot%\System32\WindowsPowerShell\v1.0\Modules"

echo Checking the MuMu Android 12 Kitsune installer...
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy RemoteSigned -Command ^
 "$ErrorActionPreference='Stop'; try {" ^
 "$files=[ordered]@{" ^
 "  'Kitsune.bat'='482C6D3F555FB322D5910F394B75C336C1C0009454DDAFB9DC42EAAD6581F547';" ^
 "  'scripts/Kitsune.ps1'='C5B683E646C35088323899088D0F612990B7311CD4A3C8175CA943C73F3CBE8E';" ^
 "  'scripts/MuMuConfig.ps1'='84BA11AF1C1A6DBF8FE4D2AA3FB270C92DD60C29DBB37FD135AA00A5EEA9D3A2';" ^
 "  'scripts/mumu-guest-sanitize.sh'='EC4C663B3600F39CE7926688F73E1D32ED152232C4C3C514DB8B853DD390D3B4';" ^
 "  'Tools/app-release.apk'='FAC319D2DE262FCFFF1684E13E1A5C61C486D2A773A7A8FFCFDBFE6F763A7FD4';" ^
 "};" ^
 "function Check-Path($path) { if ([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) { throw ('Unexpected link: '+$path) } };" ^
 "function Test-Package($dir) {" ^
 "  foreach($folder in @($dir,($dir+'\scripts'),($dir+'\Tools'))){ Check-Path $folder };" ^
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
 "  Write-Host 'Downloading the five required files (about 13 MB)...';" ^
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
for %%A in (install prepare finalize qualify debloat) do if /i "%~1"=="%%A" set "MUMU_ACTION="
"%MUMU_PACKAGE%\Kitsune.bat" %MUMU_ACTION% %*
