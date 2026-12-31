$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$identity = [Security.Principal.WindowsIdentity]::GetCurrent()
$principal = New-Object Security.Principal.WindowsPrincipal($identity)
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host 'One-command launcher tests require an elevated console to avoid an interactive UAC prompt.'
    exit 0
}
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('mumu-one-command-' + [Guid]::NewGuid().ToString('N'))
$assertions = 0

function Invoke-Recipe {
    param([string]$Recipe, [string]$Directory, [string]$CacheRoot)
    $start = New-Object Diagnostics.ProcessStartInfo
    $start.FileName = $env:ComSpec
    $start.Arguments = $Recipe.Substring('cmd.exe'.Length).TrimStart()
    $start.WorkingDirectory = $Directory
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.EnvironmentVariables['MUMU_NO_PAUSE'] = '1'
    $start.EnvironmentVariables.Remove('MUMU_ELEVATED_CHILD')
    if ($CacheRoot) { $start.EnvironmentVariables['LOCALAPPDATA'] = $CacheRoot }
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $start
    try {
        [void]$process.Start()
        $stdout = $process.StandardOutput.ReadToEndAsync()
        $stderr = $process.StandardError.ReadToEndAsync()
        if (-not $process.WaitForExit(30000)) { throw 'The README command timed out.' }
        return [pscustomobject]@{ ExitCode = $process.ExitCode; Text = $stdout.Result + $stderr.Result }
    } finally {
        if (-not $process.HasExited) {
            & "$env:SystemRoot\System32\taskkill.exe" /PID $process.Id /T /F 2>&1 | Out-Null
            [void]$process.WaitForExit(5000)
        }
        $process.Dispose()
    }
}

try {
    $sourceRoot = Join-Path $testRoot 'source'
    New-Item -ItemType Directory -Path (Join-Path $sourceRoot 'scripts') -Force | Out-Null
    foreach ($launcher in @('Setup.bat', 'RestoreMuMuConfig.bat')) {
        Copy-Item -LiteralPath (Join-Path $repoRoot $launcher) -Destination $sourceRoot
    }
    # Run the actual README command, curl and launchers. A harmless downloaded
    # helper isolates these grammar/download tests from real emulator settings.
    [IO.File]::WriteAllText((Join-Path $sourceRoot 'scripts\MuMuConfig.ps1'), '$ErrorActionPreference = ''Stop''; $null = Get-FileHash -LiteralPath $PSCommandPath; Write-Host "MUMU_ONE_COMMAND_OK"; exit 0')
    $sourceUri = ([Uri]($sourceRoot + '\')).AbsoluteUri
    $readme = [IO.File]::ReadAllText((Join-Path $repoRoot 'README.md'))
    $recipes = [regex]::Matches($readme, '(?m)^cmd\.exe /d /c "[^\r\n]+"')
    if ($recipes.Count -ne 3 -or $recipes[0].Value -notmatch 'GetKitsune\.cmd') {
        throw 'The full Kitsune download must be first, followed by Setup and Restore.'
    }
    $prefix = 'https://raw.githubusercontent.com/Jordan231111/mumu-magisk-1click/main/'
    $first = $recipes[0].Value.Replace($prefix, $sourceUri)
    if ($first -eq $recipes[0].Value -or $first -match 'https?://') { throw 'Unrecognized Kitsune download source.' }

    # Check the release pins against Git's LF bytes, even on a CRLF checkout.
    $bootstrap = [IO.File]::ReadAllText("$repoRoot\GetKitsune.cmd")
    $rev = [regex]::Match($bootstrap,'MUMU_REVISION=([0-9a-f]{40})"').Groups[1].Value
    if (-not $rev) { throw 'Missing runtime commit.' }
    $localSource = "$sourceRoot\$rev"
    $null = [IO.Directory]::CreateDirectory("$localSource\scripts")
    $null = [IO.Directory]::CreateDirectory("$localSource\Tools")
    $remote = 'https://raw.githubusercontent.com/Jordan231111/mumu-magisk-1click/'
    $bootstrap = $bootstrap.Replace($remote,$sourceUri).Replace("'=https'","'=file'")
    if ($bootstrap -match 'https?://') { throw 'Fixture must stay offline.' }
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        foreach ($file in 'Kitsune.bat','scripts/Kitsune.ps1','scripts/MuMuConfig.ps1','scripts/mumu-guest-sanitize.sh','scripts/mumu-titlebar.qss','Tools/app-release.apk') {
            $path = Join-Path $repoRoot $file
            if ($file.EndsWith('.apk')) { $bytes = [IO.File]::ReadAllBytes($path) }
            else { $bytes = [Text.Encoding]::UTF8.GetBytes([IO.File]::ReadAllText($path).Replace("`r`n","`n")) }
            $pin = [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','')
            if (-not $bootstrap.Contains("'$file'='$pin'")) { throw "Update the reviewed commit and SHA-256 in GetKitsune.cmd for $file." }
            if ($file -eq 'scripts/Kitsune.ps1') {
                $stub = 'Write-Host ("TEST_KITSUNE " + ($args -join " ")); if ($args[0] -eq "finalize") { exit 7 }; exit 0'
                $bytes = [Text.Encoding]::UTF8.GetBytes($stub)
            } elseif ($file -ne 'Kitsune.bat') {
                $bytes = [Text.Encoding]::UTF8.GetBytes("fixture $file")
            }
            $newPin = [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','')
            $bootstrap = $bootstrap.Replace($pin,$newPin)
            [IO.File]::WriteAllBytes("$localSource\$file",$bytes)
        }
    } finally { $sha.Dispose() }
    # Reproduce GitHub raw text line endings, with local fixture URLs and
    # test hashes. The actual batch launcher dispatches to the harmless stub.
    [IO.File]::WriteAllText("$sourceRoot\GetKitsune.cmd",$bootstrap.Replace("`r`n","`n"))
    $runRoot = "$testRoot\one & [paste]!"
    $cacheRoot = "$testRoot\cache & [user]!"
    $cache = "$cacheRoot\MuMu-Magisk-1Click\$rev"
    $null = [IO.Directory]::CreateDirectory($runRoot)
    $result = Invoke-Recipe $first $runRoot $cacheRoot
    if ($result.ExitCode -ne 0 -or $result.Text -notmatch 'TEST_KITSUNE install\s*$' -or
        @(Get-ChildItem -LiteralPath $cache -File -Recurse).Count -ne 6) { throw "Fresh Kitsune recipe failed. $($result.Text)" }
    $assertions++

    # No network or bundle download is possible from here.
    [IO.File]::Delete("$localSource\Tools\app-release.apk")
    [IO.File]::Delete("$localSource\scripts\mumu-guest-sanitize.sh")
    # A fresh UI launch downloads only the signed-off launcher files and QSS.
    $uiRoot = Join-Path $testRoot 'ui only'
    $uiCache = "$uiRoot\MuMu-Magisk-1Click\$rev-ui"
    $result = Invoke-Recipe ($first.TrimEnd('"') + ' play --instance 2"') $runRoot $uiRoot
    if ($result.ExitCode -ne 0 -or $result.Text -notmatch 'TEST_KITSUNE play --instance 2' -or
        @(Get-ChildItem -LiteralPath $uiCache -File -Recurse).Count -ne 4 -or
        -not [IO.File]::Exists("$uiCache\scripts\mumu-titlebar.qss") -or
        [IO.File]::Exists("$uiCache\Tools\app-release.apk")) { throw "Standalone launch fetched root assets or changed actions. $($result.Text)" }
    $assertions++
    [IO.File]::WriteAllText("$uiCache\scripts\mumu-titlebar.qss",'modified')
    $result = Invoke-Recipe ($first.TrimEnd('"') + ' manager"') $runRoot $uiRoot
    if ($result.ExitCode -eq 0 -or $result.Text -match 'TEST_KITSUNE' -or $result.Text -notmatch 'SHA-256 mismatch') {
        throw "A changed UI style was launched. $($result.Text)"
    }
    $assertions++
    [IO.File]::WriteAllText("$localSource\scripts\mumu-guest-sanitize.sh",'fixture scripts/mumu-guest-sanitize.sh')
    $result = Invoke-Recipe ($first.TrimEnd('"') + ' --instance 2 --edition chinese"') $runRoot $cacheRoot
    if ($result.ExitCode -ne 0 -or $result.Text -notmatch 'TEST_KITSUNE install --instance 2 --edition chinese') {
        throw "Cached launch or target selection failed. $($result.Text)"
    }
    $assertions++
    $result = Invoke-Recipe ($first.TrimEnd('"') + ' finalize --instance 2"') $runRoot $cacheRoot
    if ($result.ExitCode -ne 7 -or $result.Text -notmatch 'TEST_KITSUNE finalize --instance 2') { throw "Resume lost arguments or status. $($result.Text)" }
    $assertions++
    foreach ($action in 'debloat --instance 2','--no-debloat','play --instance 2','manager --edition global','restore-ui --edition global') {
        $result = Invoke-Recipe ($first.TrimEnd('"') + ' ' + $action + '"') $runRoot $cacheRoot
        $expected = if ($action -eq '--no-debloat') { 'install --no-debloat' } else { $action }
        if ($result.ExitCode -ne 0 -or -not $result.Text.Contains("TEST_KITSUNE $expected")) {
            throw "Action lost during launch. $($result.Text)"
        }
        $assertions++
    }
    [IO.File]::WriteAllText("$cache\scripts\Kitsune.ps1",'Write-Host "TEST_KITSUNE changed"')
    $result = Invoke-Recipe $first $runRoot $cacheRoot
    if ($result.ExitCode -eq 0 -or $result.Text -match 'TEST_KITSUNE' -or $result.Text -notmatch 'SHA-256 mismatch') {
        throw "Modified cache was not refused. $($result.Text)"
    }
    $assertions++
    foreach ($failure in 'missing','corrupt') {
        if ($failure -eq 'corrupt') { [IO.File]::WriteAllText("$localSource\Tools\app-release.apk",'damaged') }
        $fresh = "$testRoot\$failure"
        $result = Invoke-Recipe $first $runRoot $fresh
        if ($result.ExitCode -eq 0 -or $result.Text -match 'TEST_KITSUNE' -or
            @(Get-ChildItem -LiteralPath "$fresh\MuMu-Magisk-1Click" -Force).Count -ne 0) {
            throw "A $failure download ran or left files. $($result.Text)"
        }
        $assertions++
    }

    foreach ($entry in $recipes[1..2]) {
        $recipe = $entry.Value.Replace('https://raw.githubusercontent.com/Jordan231111/mumu-magisk-1click/main/', $sourceUri)
        if ($recipe -eq $entry.Value) { throw 'README download source was not recognized.' }
        $runRoot = Join-Path $testRoot ([Guid]::NewGuid().ToString('N') + ' & [repeat]')
        New-Item -ItemType Directory -Path $runRoot | Out-Null
        foreach ($run in 1, 2) {
            $result = Invoke-Recipe -Recipe $recipe -Directory $runRoot
            if ($result.ExitCode -ne 0 -or $result.Text -notmatch 'MUMU_ONE_COMMAND_OK') {
                throw "README command failed on run $run`: $($result.Text)"
            }
            $assertions++
        }
        $failedRecipe = $recipe.Replace('scripts/MuMuConfig.ps1', 'scripts/missing-helper.ps1')
        $failure = Invoke-Recipe -Recipe $failedRecipe -Directory $runRoot
        if ($failure.ExitCode -eq 0 -or $failure.Text -match 'MUMU_ONE_COMMAND_OK') {
            throw 'A failed download ran the previously downloaded helper.'
        }
        $assertions++
    }
    Write-Host "One-command tests passed ($assertions clean/repeat/failure scenarios)."
} finally {
    $resolved = [IO.Path]::GetFullPath($testRoot)
    $tempPrefix = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
    if (-not $resolved.StartsWith($tempPrefix, [StringComparison]::OrdinalIgnoreCase) -or
        (Split-Path -Leaf $resolved) -notmatch '^mumu-one-command-[a-f0-9]{32}$') { throw 'Unsafe one-command test cleanup path.' }
    if (Test-Path -LiteralPath $resolved) { Remove-Item -LiteralPath $resolved -Recurse -Force }
}
