param(
    [ValidateRange(3, 21)][int]$Runs = 5,
    [int[]]$Sizes = @(1, 10, 50, 100),
    [string]$Root = (Split-Path -Parent $PSScriptRoot)
)

# Warm in-process measurements. Never search real installs, stop processes or
# invoke a manager. Point -Root at another checkout to compare the same fixture.
$ErrorActionPreference = 'Stop'
$fixture = Join-Path ([IO.Path]::GetTempPath()) ('mumu-bench-' + [guid]::NewGuid().ToString('N'))
function Get-BenchmarkCode([string]$Name, [switch]$FunctionsOnly) {
    $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $Root "scripts\$Name.ps1"), [ref]$null, [ref]$errors)
    if ($errors.Count) { throw $errors[0] }
    $parts = foreach ($statement in $ast.EndBlock.Statements) {
        if ($statement -is [Management.Automation.Language.FunctionDefinitionAst] -or
            (-not $FunctionsOnly -and $statement -is [Management.Automation.Language.AssignmentStatementAst])) {
            $statement.Extent.Text
        }
    }
    [scriptblock]::Create(($parts -join [Environment]::NewLine))
}
function Get-Median($Values) {
    $sorted = @($Values | Sort-Object)
    $mid = [int][math]::Floor($sorted.Count / 2)
    [math]::Round(($sorted[$mid] + $sorted[$sorted.Count - $mid - 1]) / 2, 3)
}

try {
    . (Get-BenchmarkCode MuMuConfig)
    . (Get-BenchmarkCode Kitsune -FunctionsOnly)
    $script:Options.Json = $true
    $script:Options.NoKill = $true
    $script:Options.UserDataRoot = "$fixture\user"
    $script:Options.ClassesRoot = 'HKCU:\Software\' + [IO.Path]::GetFileName($fixture)
    function Get-MuMuProcessSnapshot {
        $script:snapshots++
        [pscustomobject]@{ Devices = @(); Headless = @() }
    }
    function Invoke-Manager {
        $script:probes++
        [pscustomobject]@{ ExitCode = 0; TimedOut = $false; Text = '1' }
    }

    foreach ($count in $Sizes) {
        if ($count -lt 1) { throw 'Instance counts must be positive.' }
        $installRoot = "$fixture\MuMuPlayerGlobal-12.0-$count"
        $script:Options.InstallRoot = $installRoot
        for ($i = 0; $i -lt $count; $i++) {
            $dir = "$installRoot\vms\MuMuPlayerGlobal-12.0-$i\configs"
            [void][IO.Directory]::CreateDirectory($dir)
            [IO.File]::WriteAllText("$dir\customer_config.json", '{"customer":{"app_keptlive":"true"},"setting":{"other_setting":{"root_mode":"0"},"disk_share":{"mode":{"choose":"disk_share.mode.readonly"}}},"padding":"' + ('x' * 5000) + '"}')
            [IO.File]::WriteAllText("$dir\vm_config.json", '{"vm":{"system_vdi":{"sharable":"Readonly"}}}')
            [IO.File]::WriteAllText("$dir\shell_config.json", '{"player":{"uu_remote":{"should_show":true}}}')
            [IO.File]::WriteAllText("$dir\extra_config.json", '{"series":"12.0","createTime":100,"playerName":"Fixture"}')
        }
        $rows = for ($run = 0; $run -le $Runs; $run++) {
            $watch = [Diagnostics.Stopwatch]::StartNew()
            $installs = @(Find-MuMuInstall -Edition global)
            $discovery = $watch.Elapsed.TotalMilliseconds
            if ($installs.Count -ne 1 -or $installs[0].install_root -ne $installRoot) { throw 'Unexpected benchmark installation.' }
            $install = $installs[0]
            $context = [pscustomobject]@{ Install = $install; Instance = '0' }
            $watch.Restart()
            $inventory = @(Get-AllInstanceInfo -Context $context)
            $indexTime = $watch.Elapsed.TotalMilliseconds
            if ($inventory.Count -ne $count) { throw 'Wrong inventory size.' }
            [void](Get-InstanceInfo -Context $context)
            $script:snapshots = $script:probes = 0
            $watch.Restart()
            for ($p = 0; $p -lt 20; $p++) { $polled = Get-InstanceInfo -Context $context }
            $poll = $watch.Elapsed.TotalMilliseconds / 20
            if (-not $polled.is_android_started -or $script:snapshots -ne 20 -or $script:probes -ne 20) { throw 'Polling lost a fresh runtime check.' }
            $script:Options.DryRun = $true
            $watch.Restart()
            $dry = Invoke-SetupInstall -Install $install
            $dryTime = $watch.Elapsed.TotalMilliseconds
            $script:Options.DryRun = $false
            $watch.Restart()
            $applied = Invoke-SetupInstall -Install $install
            $setup = $watch.Elapsed.TotalMilliseconds
            $watch.Restart()
            $same = Invoke-SetupInstall -Install $install
            $noop = $watch.Elapsed.TotalMilliseconds
            $watch.Restart()
            $restored = Invoke-RestoreInstall -Install $install
            $restore = $watch.Elapsed.TotalMilliseconds
            if ($dry.files_would_change -ne 3*$count -or $applied.files_changed -ne 3*$count -or
                $same.files_changed -ne 0 -or $restored.files_restored -ne 3*$count) { throw 'Benchmark fixture changed unexpectedly.' }
            if ($run) {
                [pscustomobject]@{ discovery=$discovery; inventory=$indexTime; poll=$poll; dry=$dryTime; setup=$setup; noop=$noop; restore=$restore }
            }
        }
        $row = [ordered]@{ instances=$count; runs=$Runs }
        foreach ($field in $rows[0].PSObject.Properties.Name) { $row[$field + '_ms'] = Get-Median $rows.$field }
        [pscustomobject]$row
    }
    $principal = [Security.Principal.WindowsPrincipal]::new([Security.Principal.WindowsIdentity]::GetCurrent())
    if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        # Run a fixture copy to leave downloaded markers in the checkout intact.
        [void][IO.Directory]::CreateDirectory("$fixture\scripts")
        [IO.File]::Copy("$Root\Setup.bat", "$fixture\Setup.bat")
        [IO.File]::Copy("$Root\scripts\MuMuConfig.ps1", "$fixture\scripts\MuMuConfig.ps1")
        $startup = foreach ($run in 1..$Runs) {
            $watch.Restart()
            $null = & "$fixture\Setup.bat" --help
            if ($LASTEXITCODE) { throw 'Launcher benchmark failed.' }
            $watch.Elapsed.TotalMilliseconds
        }
        Write-Host "Fresh Setup.bat --help process median $(Get-Median $startup) ms"
    }
} finally {
    if ([IO.Path]::GetDirectoryName($fixture) -eq [IO.Path]::GetTempPath().TrimEnd('\') -and
        [IO.Path]::GetFileName($fixture) -match '^mumu-bench-[a-f0-9]{32}$' -and [IO.Directory]::Exists($fixture)) {
        Remove-Item -LiteralPath $fixture -Recurse -Force
    }
}
