@echo off
setlocal EnableExtensions DisableDelayedExpansion
rem The internet-facing step finishes before Kitsune.bat can request elevation.
rem Pin raw Git bytes, including LF endings, to a single reviewed runtime commit.
set "MUMU_REVISION=b8ce2562aee771f7dcfc1974f1d518659fc52d93"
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
 "  'scripts/Kitsune.ps1'='0C0BE810A679CFD3C28547744C1E85BEE5E053505CFABC63EDC5CFFFDBBCCB89';" ^
 "  'scripts/MuMuConfig.ps1'='C09D9FF04ABAD3A09B008678D7EA492EEC8C6FA879219C8322468884E6003A34';" ^
 "  'scripts/mumu-guest-sanitize.sh'='D0A8D7CAF0C5FBE1FA69AF66C6268B447606F4947E3408D374D2F76094D3FF12';" ^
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
for %%A in (install prepare finalize qualify) do if /i "%~1"=="%%A" set "MUMU_ACTION="
"%MUMU_PACKAGE%\Kitsune.bat" %MUMU_ACTION% %*
