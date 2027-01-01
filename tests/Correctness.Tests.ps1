$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('mumu-correctness-' + [Guid]::NewGuid().ToString('N'))
$script:Assertions = 0
$script:PausePrompt = (& $env:ComSpec /d /c 'pause <nul' | Out-String).Trim()
if ([string]::IsNullOrWhiteSpace($script:PausePrompt)) { throw 'Could not determine the native pause prompt.' }

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
    $script:Assertions++
}

function Get-ToolDefinitions {
    param([string]$Name)
    $path = Join-Path $repoRoot ('scripts\' + $Name)
    $parseErrors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile($path, [ref]$null, [ref]$parseErrors)
    Assert-True ($parseErrors.Count -eq 0) "Parse errors in $Name"
    # Load definitions in a private test scope, without executing the CLI entrypoint.
    return [scriptblock]::Create((@($ast.EndBlock.Statements | Where-Object {
        $_ -is [Management.Automation.Language.FunctionDefinitionAst]
    } | ForEach-Object { $_.Extent.Text }) -join "`n"))
}

function Invoke-Launcher {
    param([string]$Path, [string]$Arguments, [switch]$ExpectPause, [switch]$NoPause)
    $start = New-Object Diagnostics.ProcessStartInfo
    $start.FileName = $env:ComSpec
    $start.Arguments = '/d /c ""' + $Path + '" ' + $Arguments + '"'
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardInput = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.EnvironmentVariables.Remove('MUMU_ELEVATED_CHILD')
    $start.EnvironmentVariables.Remove('MUMU_NO_PAUSE')
    if ($NoPause) { $start.EnvironmentVariables['MUMU_NO_PAUSE'] = '1' }
    $process = New-Object Diagnostics.Process
    $process.StartInfo = $start
    try {
        [void]$process.Start()
        $stderr = $process.StandardError.ReadToEndAsync()
        $prefix = ''
        if ($ExpectPause) {
            # Wait for the result, not a fixed startup delay. Otherwise a slow
            # PowerShell child can consume the key intended for cmd.exe's pause.
            $deadline = [DateTime]::UtcNow.AddSeconds(30)
            $resultSeen = $false
            do {
                $lineTask = $process.StandardOutput.ReadLineAsync()
                $remaining = [Math]::Max(1, [int]($deadline - [DateTime]::UtcNow).TotalMilliseconds)
                Assert-True ($lineTask.Wait($remaining)) "Launcher did not report a result: $Path"
                $line = $lineTask.Result
                if ($null -eq $line) { break }
                $prefix += $line + "`n"
                $resultSeen = $line -match 'failed with exit code [0-9]+'
            } while (-not $resultSeen -and [DateTime]::UtcNow -lt $deadline)
            Assert-True ($resultSeen) "Launcher did not reach its result prompt: $Path"
            # Service-hosted Windows runners can return from native pause without
            # a console. Verify its localized prompt in both environments, and
            # acknowledge it only when a console actually waits for input.
            if (-not $process.WaitForExit(500)) {
                $process.StandardInput.WriteLine(' ')
                $process.StandardInput.Flush()
            }
        }
        $stdout = $process.StandardOutput.ReadToEndAsync()
        Assert-True ($process.WaitForExit(30000)) "Launcher hung: $Path"
        if ($ExpectPause) {
            Assert-True ($stdout.Result.Trim() -eq $script:PausePrompt) "Launcher did not request acknowledgement: $Path. Remaining output: $($stdout.Result)"
        }
        return [pscustomobject]@{ ExitCode = $process.ExitCode; Text = $prefix + $stdout.Result + $stderr.Result }
    } finally {
        if (-not $process.HasExited) {
            & "$env:SystemRoot\System32\taskkill.exe" /PID $process.Id /T /F 2>&1 | Out-Null
            [void]$process.WaitForExit(5000)
        }
        $process.Dispose()
    }
}

try {
    New-Item -ItemType Directory -Path $testRoot | Out-Null
    $configDefinitions = Get-ToolDefinitions 'MuMuConfig.ps1'
    $kitsuneDefinitions = Get-ToolDefinitions 'Kitsune.ps1'

    & {
        . $configDefinitions
        $script:Options = @{ DryRun=$false; NoKill=$true }
        $homeDir = Join-Path $testRoot 'Appearance & [profile]'
        $desktop = Join-Path $homeDir 'Desktop'
        $programs = Join-Path $homeDir 'Programs'
        $local = Join-Path $homeDir 'Local AppData'
        $support = Join-Path $local 'MuMu-Magisk-1Click\appearance'
        $install = @{ edition='global'; install_root="$homeDir\Player"; vms_path="$homeDir\Player\vms" }
        $windows = @{
            Main=@{FileName="$homeDir\Player\nx_main\MuMuNxMain.exe"}
            Player=@{FileName="$homeDir\Player\nx_device\12.0\shell\MuMuNxDevice.exe";Arguments='-v 7 --vm MuMuPlayerGlobal-12.0-7'}
            Instance='7'; StyleBytes=[IO.File]::ReadAllBytes("$repoRoot\scripts\mumu-titlebar.qss"); DirectLink=$true
        }
        $shell = New-Object -ComObject WScript.Shell
        foreach ($dir in $desktop,"$programs\MuMuPlayer",$local,"$homeDir\Player\nx_main","$homeDir\Player\nx_device\12.0\shell") {
            [void][IO.Directory]::CreateDirectory($dir)
        }
        $good = "$desktop\MuMuPlayer.lnk"
        $menu = "$programs\MuMuPlayer\MuMuPlayer.lnk"
        $menuRoot = "$programs\MuMuPlayer.lnk"
        $custom = "$desktop\MuMu-custom.lnk"
        $wrong = "$desktop\MuMu-other.lnk"
        $otherVm = "$desktop\MuMuPlayer 8.lnk"
        foreach ($linkPath in $good,$menu,$menuRoot,$custom,$wrong,$otherVm) {
            $lnk = $shell.CreateShortcut($linkPath)
            $lnk.TargetPath = if ($linkPath -eq $wrong) { "$homeDir\Other\MuMuNxMain.exe" } else { $windows.Main.FileName }
            $lnk.WorkingDirectory = $homeDir
            $lnk.Description = 'Preserve me'
            $lnk.Arguments = if ($linkPath -eq $custom) { '-stylesheet "my own.qss"' } elseif ($linkPath -eq $menu) { '' } else { '--from-shortcut' }
            if ($linkPath -eq $otherVm) {
                $lnk.TargetPath = $windows.Player.FileName
                $lnk.Arguments = '-v 8 --vm MuMuPlayerGlobal-12.0-8'
            }
            $lnk.Save()
        }
        $original = (Get-FileHash -LiteralPath $good).Hash
        $unrelated = (Get-FileHash -LiteralPath $custom,$wrong,$otherVm).Hash -join ','
        [void](Set-MuMuLaunchAppearance $install $windows $desktop $programs $local)
        $updated = $shell.CreateShortcut($good)
        $styleArg = '-stylesheet "' + "$support\mumu-titlebar.qss" + '"'
        Assert-True ($updated.Arguments -ceq "--from-shortcut $styleArg" -and $updated.Description -ceq 'Preserve me' -and
            $updated.WorkingDirectory -eq $homeDir -and $updated.TargetPath -eq $windows.Main.FileName -and
            $shell.CreateShortcut($menu).Arguments -ceq $styleArg -and
            $shell.CreateShortcut($menuRoot).Arguments -ceq "--from-shortcut $styleArg") 'Standard MuMu links lost their original targets or options.'
        Assert-True (((Get-FileHash -LiteralPath $custom,$wrong,$otherVm).Hash -join ',') -ceq $unrelated) 'An unrelated or customized link changed.'
        Assert-True ((Get-FileHash -LiteralPath "$support\global-desktop-MuMuPlayer.lnk.bak").Hash -ceq $original) 'The first shortcut backup was not preserved.'
        $time = [IO.File]::GetLastWriteTimeUtc($good)
        [void](Set-MuMuLaunchAppearance $install $windows $desktop $programs $local)
        Assert-True ($time -eq [IO.File]::GetLastWriteTimeUtc($good)) 'A second run rewrote a styled link.'
        $direct = "$desktop\MuMuPlayer global - Android 12 (7).lnk"
        $playerLink = $shell.CreateShortcut($direct)
        Assert-True ($playerLink.TargetPath -eq $windows.Player.FileName -and
            $playerLink.Arguments -ceq ($windows.Player.Arguments + ' ' + $styleArg)) 'The desktop link did not launch the chosen player directly.'
        [IO.Directory]::Move($support,"$support.saved")
        [void](Set-MuMuLaunchAppearance $install $windows $desktop $programs $local -Restore)
        Assert-True ($shell.CreateShortcut($direct).Arguments -ceq $windows.Player.Arguments -and
            $shell.CreateShortcut($good).Arguments -ceq '--from-shortcut' -and
            $shell.CreateShortcut($menu).Arguments -ceq '') 'Restoring after a cleared cache lost the original shortcut arguments.'
        Assert-True (((Get-FileHash -LiteralPath $custom,$wrong,$otherVm).Hash -join ',') -ceq $unrelated) 'Restore changed unrelated links.'
        Assert-True (-not (Get-LocalShortcutFolder '\\server\remote\Desktop' -WarningAction SilentlyContinue)) 'Remote shortcut folders must be skipped.'
        [IO.File]::AppendAllText("$support\mumu-titlebar.qss",'changed')
        $failed=$false
        try { [void](Set-MuMuLaunchAppearance $install $windows $desktop $programs $local) } catch { $failed=$true }
        Assert-True ($failed -and $shell.CreateShortcut($good).Arguments -ceq '--from-shortcut') 'Published a link to an untrusted stylesheet.'

        $overlay="$homeDir\Player\overlay\nx_device\12.0"
        $features="$overlay\features.json"
        $player=$windows.Player.FileName
        [void][IO.Directory]::CreateDirectory($overlay)
        foreach ($name in 'MuMuPlayerGlobal-12.0-7','MuMuPlayerGlobal-12.0-8','MuMuPlayerGlobal-15.0-0','MuMuPlayer-12.0-2') {
            $cfg = [IO.Directory]::CreateDirectory("$($install.vms_path)\$name\configs")
            $items = if ($name -like 'MuMuPlayerGlobal-12.0-*') { 'kUnknown,kKeymap,kBack' } else { 'kUnknown,kPhoneModel,kBack' }
            [IO.File]::WriteAllText("$($cfg.FullName)\customer_config.json",'{"setting":{"toolbar":{"topmost_items":"' + $items + '"}}}')
        }
        [IO.File]::WriteAllText($player,'unrecognized layout')
        Assert-True ((Set-MuMuPlayerAppearance $install $player) -eq 'unsupported' -and -not [IO.File]::Exists($features)) 'An unknown build received an incomplete feature profile.'
        $map = Get-PlayerFeatureProfile
        $schema = @($map.feature.Keys | ForEach-Object { "feature.$_.enabled" }) -join [char]0
        [IO.File]::WriteAllText($player,('x' * (256KB - 8)) + [char]0 + $schema + [char]0)
        Assert-True ((Set-MuMuPlayerAppearance $install $player) -eq 'installed' -and [IO.File]::Exists($features)) 'Normal privacy setup did not install the player preference.'
        $firstWrite = [IO.File]::GetLastWriteTimeUtc($features)
        Assert-True ((Set-MuMuPlayerAppearance $install $player) -eq 'installed' -and
            [IO.File]::GetLastWriteTimeUtc($features) -eq $firstWrite) 'A repeat install rewrote the managed profile.'
        $current=(Read-JsonFile $features).feature
        Assert-True ($current.login.enabled -ceq 'false' -and $current.user_account.enabled -ceq 'true' -and
            $current.updater.enabled -ceq 'true' -and $current.privacy_window_show.enabled -ceq 'true' -and
            $current.key_mapper.enabled -ceq 'true' -and $current.volume.enabled -ceq 'true') 'Profile disabled unrelated essential controls.'
        $originalProfile=[IO.File]::ReadAllBytes($features)
        [IO.File]::AppendAllText($features,' ')
        Assert-True ((Set-MuMuPlayerAppearance $install $player -Restore) -eq 'custom' -and [IO.File]::Exists($features)) 'Restore removed a modified feature file.'
        Assert-True ((Set-MuMuPlayerAppearance $install $player) -eq 'custom' -and
            [IO.FileInfo]::new($features).Length -eq $originalProfile.Length + 1) 'Existing custom settings were replaced.'
        [IO.File]::WriteAllBytes($features,$originalProfile)
        Assert-True ((Set-MuMuPlayerAppearance $install $player -Restore) -eq 'restored' -and -not [IO.File]::Exists($features)) 'Restore left an owned player profile active.'
        $other = "$($install.vms_path)\MuMuPlayerGlobal-12.0-8\configs\customer_config.json"
        $stock = [IO.File]::ReadAllText($other)
        foreach ($pin in 'kPhoneModel','kLineupAssistant','kGameToolCollection') {
            $pinned = $stock.Replace('kKeymap',"kKeymap,$pin")
            [IO.File]::WriteAllText($other,$pinned)
            Assert-True ((Set-MuMuPlayerAppearance $install $player) -eq 'pinned' -and
                -not [IO.File]::Exists($features) -and [IO.File]::ReadAllText($other) -ceq $pinned) "The shared profile would discard $pin on a different instance."
        }
        [IO.File]::WriteAllBytes($features,$originalProfile)
        Assert-True ((Set-MuMuPlayerAppearance $install $player) -eq 'pinned' -and -not [IO.File]::Exists($features)) 'A newly pinned tool was ignored during a repeat run.'
        [IO.File]::WriteAllText($other,$stock)
        [IO.File]::AppendAllText($player,"feature.new_ui.enabled"+[char]0)
        Assert-True ((Set-MuMuPlayerAppearance $install $player) -eq 'unsupported' -and -not [IO.File]::Exists($features)) 'A new player feature would be silently disabled.'
        [IO.File]::WriteAllBytes($features,$originalProfile)
        Assert-True ((Set-MuMuPlayerAppearance $install $player) -eq 'unsupported' -and -not [IO.File]::Exists($features)) 'An obsolete managed profile was left active after an engine change.'
    }

    & {
        . $configDefinitions
        $script:Options = @{ UserDataRoot = (Join-Path $testRoot 'profile [ads]'); DryRun = $true }
        $script:Editions = @{ global = @{ UserConfigFolder='MuMuPlayerGlobal' }; chinese = @{ UserConfigFolder='MuMuPlayer' } }
        $cache = Join-Path $script:Options.UserDataRoot 'MuMuPlayerGlobal\data\startupImage\imageManager.json'
        $other = Join-Path $script:Options.UserDataRoot 'MuMuPlayer\data\startupImage\imageManager.json'
        Assert-True ((Set-MuMuStartupPrivacy global) -eq 'absent') 'An absent campaign cache was created.'
        $original = '{"info":[{"campaignId":"active","display":true,"appName":"\u4e2d"},{"campaignId":"old","display":false}],"unrelated":7}'
        foreach ($file in $cache,$other) {
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($file))
            [IO.File]::WriteAllText($file,$original)
        }
        Assert-True ((Set-MuMuStartupPrivacy global) -eq 'would-disable' -and [IO.File]::ReadAllText($cache) -ceq $original -and
            -not [IO.File]::Exists("$cache.bak") -and -not [IO.FileInfo]::new($cache).IsReadOnly) 'Preview modified startup ads.'
        $script:Options.DryRun = $false
        foreach ($bad in @('{"info":{}}','{"info":[{"campaignId":"ok","display":true},{"display":true}]}',
            '{"info":[{"campaignId":"wrong","display":"false"}]}','{')) {
            [IO.File]::WriteAllText($cache,$bad)
            $failed = $false
            try { [void](Set-MuMuStartupPrivacy global) } catch { $failed = $true }
            Assert-True ($failed -and [IO.File]::ReadAllText($cache) -ceq $bad -and -not [IO.File]::Exists("$cache.bak")) 'Unknown campaign data was changed.'
        }
        [IO.File]::WriteAllText($cache,$original)
        Assert-True ((Set-MuMuStartupPrivacy global) -eq 'disabled') 'Campaigns were not disabled.'
        $patched = Read-JsonFile $cache
        Assert-True ($patched.info.Count -eq 2 -and $patched.info[0].display -is [bool] -and -not $patched.info[0].display -and
            -not $patched.info[1].display -and $patched.info[0].appName -ceq [string][char]0x4E2D -and $patched.unrelated -eq 7) 'Unrelated cache data changed.'
        Assert-True ((Set-MuMuStartupPrivacy global) -eq 'unchanged' -and [IO.FileInfo]::new($cache).IsReadOnly -and
            [IO.File]::ReadAllText("$cache.bak") -ceq $original -and [IO.File]::ReadAllText($other) -ceq $original -and
            -not [IO.FileInfo]::new($other).IsReadOnly) 'Repeat modified the backup or affected the other edition.'

        $messages = Join-Path $script:Options.UserDataRoot 'MuMuPlayerGlobal\data\ProgramAds\programAds.json'
        Assert-True (-not (Clear-MuMuDesktopAd global) -and -not [IO.File]::Exists($messages)) 'A missing notification cache was created.'
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($messages))
        $combined = '{"advertisement":{"id":"campaign","bannerImage":"promo"},"updates":{"id":"update","title":"Keep"},"displayedAdList":["previous"],"other":true}'
        [IO.File]::WriteAllText($messages,$combined)
        Assert-True (Clear-MuMuDesktopAd global) 'The cached Windows advertisement was not cleared.'
        $saved = Read-JsonFile $messages
        Assert-True (-not $saved.PSObject.Properties['advertisement'] -and $saved.updates.title -ceq 'Keep' -and
            $saved.displayedAdList[0] -ceq 'previous' -and $saved.other -and -not [IO.FileInfo]::new($messages).IsReadOnly) 'An update or unrelated notification field was lost or frozen.'
        Assert-True (-not (Clear-MuMuDesktopAd global) -and [IO.File]::ReadAllText("$messages.bak") -ceq $combined) 'Repeat changed the original notification backup.'
        $unknown = '{"advertisement":{"other":true},"updates":{"id":"update"}}'
        [IO.File]::WriteAllText($messages,$unknown)
        $blocked = $false
        try { [void](Clear-MuMuDesktopAd global) } catch { $blocked = $true }
        Assert-True ($blocked -and [IO.File]::ReadAllText($messages) -ceq $unknown) 'Unrecognized notification format was overwritten.'

        $globalMain = Join-Path $script:Options.UserDataRoot 'MuMuPlayerGlobal\configs\nx_main.json'
        $chineseMain = Join-Path $script:Options.UserDataRoot 'MuMuPlayer\configs\nx_main.json'
        $initial = '{"nxmain":{"setting":{"apk_association":"1"},"theme":"1","member_status":{"other":true}}}'
        foreach ($path in $globalMain,$chineseMain) {
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
            [IO.File]::WriteAllText($path,$initial)
        }
        Assert-True ((Set-MuMuMarketingGuide global) -and -not (Set-MuMuMarketingGuide chinese)) 'Unexpected marketing guide target.'
        $main = (Read-JsonFile $globalMain).nxmain
        Assert-True ($main.membership_marketing_shown_overseas -is [string] -and $main.membership_marketing_shown_overseas -ceq 'true' -and
            $main.setting.apk_association -ceq '1' -and $main.member_status.other -and $main.theme -ceq '1' -and
            [IO.File]::ReadAllText($chineseMain) -ceq $initial) 'Updated membership, other preferences or the wrong profile.'
        Assert-True (-not (Set-MuMuMarketingGuide global) -and [IO.File]::ReadAllText("$globalMain.bak") -ceq $initial) 'Marketing guide repeat changed the original.'
        [IO.File]::WriteAllText($globalMain,'{"nxmain":{"membership_marketing_shown_overseas":{}}}')
        $failed = $false
        try { [void](Set-MuMuMarketingGuide global) } catch { $failed = $true }
        Assert-True $failed 'An unknown marketing preference type was overwritten.'
    }

    & {
        . $configDefinitions
        $script:Options = @{ Json = $false; DryRun = $false; NoKill = $false; Edition = 'auto'; Action = 'Setup' }
        $script:StopIds = @()
        $script:ProcessLookups = 0
        function Write-Log { param($Message) }
        function Get-Service { throw 'Unrelated service targeted.' }
        function Stop-Service { throw 'A real service must never be stopped by this test.' }
        function Get-Process {
            param($Name, $ErrorAction)
            $script:ProcessLookups++
            foreach ($row in @(
                @(41001, 'MuMuNxMain', 'C:\MuMu'),
                @(41002, 'MuMuPlayerRemoteBackend', 'C:\MuMu'),
                @(41003, 'MuMuNxMain', 'C:\MuMuOther'),
                @(41004, 'MuMuManager', '')
            )) {
                $proc = [pscustomobject]@{ Id=$row[0]; ProcessName=$row[1]; Path="$($row[2])\nx_main\$($row[1]).exe" }
                $proc | Add-Member ScriptMethod WaitForExit { $true }
                $proc | Add-Member ScriptMethod Dispose { }
                $proc
            }
        }
        function Stop-Process { param($InputObject, [switch]$Force, $ErrorAction) $script:StopIds += $InputObject.Id }
        function Get-CimInstance {
            param($ClassName, $ErrorAction)
            if ($ClassName -eq 'Win32_Service') {
                [pscustomobject]@{ Name='MuMuPlayerService'; PathName='"C:\AnotherMuMu\service.exe"' }
            }
        }
        Stop-MuMuProcesses -Installs @([pscustomobject]@{ install_root = 'C:\MuMu' })
        Assert-True (($script:StopIds -join ',') -eq '41001,41002') 'Process stopping skipped, repeated, or targeted the wrong PID.'
        Assert-True ($script:ProcessLookups -eq 1) 'Process names should be checked in one enumeration.'

        function Find-MuMuInstall { param($Edition) [pscustomobject]@{ install_root = 'C:\fixture' } }
        function Stop-MuMuProcesses { throw 'Dry-run attempted to stop MuMu.' }
        function Invoke-SetupInstall { param($Install) [pscustomobject]@{ instances_processed = 1; files_changed = 0; files_would_change = 3; registry_changed = 0; registry_would_change = 0 } }
        function Invoke-RestoreInstall { param($Install) [pscustomobject]@{ files_restored = 0; backups_found = 3; files_would_restore = 3; registry_restored = 0 } }
        function Write-JsonResult { param($Value) }
        Assert-True ((Invoke-Main Setup --dry-run --json) -eq 0) 'Setup dry-run failed.'
        Assert-True ((Invoke-Main Restore --dry-run --json) -eq 0) 'Restore dry-run failed.'

        $originalCulture = [Threading.Thread]::CurrentThread.CurrentCulture
        try {
            [Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo('tr-TR')
            Read-Arguments InspectInstallConfigs
            Assert-True ($script:Options.Action -ceq 'inspectinstallconfigs') 'Action parsing depends on the current culture.'
        } finally { [Threading.Thread]::CurrentThread.CurrentCulture = $originalCulture }
    }

    & {
        . $configDefinitions
        $script:Options = @{ DryRun = $false; Json = $true }
        $configPath = Join-Path $testRoot 'unicode [config].json'
        $unicodeName = -join ([char]0x6D4B, [char]0x8BD5, [char]0xD83D, [char]0xDE00)
        $json = '{"name":"' + $unicodeName + '","setting":{"other_setting":{"root_mode":"0"},"disk_share":{"mode":{"choose":"disk_share.mode.readonly"}}},"customer":{"apk_associate":true},"unrelated":[1,2,3]}'
        [IO.File]::WriteAllText($configPath, $json, [Text.UTF8Encoding]::new($false))
        $beforeHash = (Get-FileHash -LiteralPath $configPath).Hash
        $result = Invoke-JsonPatchFile -Path $configPath -Patch ${function:Patch-CustomerConfig}
        $patched = Read-JsonFile -Path $configPath
        Assert-True ($result.changed) 'A valid config was not patched.'
        Assert-True ($patched.name -ceq $unicodeName) 'UTF-8 names were corrupted.'
        Assert-True ($patched.customer.apk_associate -is [bool] -and -not $patched.customer.apk_associate) 'A boolean config value changed type.'
        Assert-True (($patched.unrelated -join ',') -eq '1,2,3') 'Unrelated data changed.'
        Assert-True ((Get-FileHash -LiteralPath "$configPath.bak").Hash -eq $beforeHash) 'Backup differs from the original bytes.'
        $afterHash = (Get-FileHash -LiteralPath $configPath).Hash
        $repeat = Invoke-JsonPatchFile -Path $configPath -Patch ${function:Patch-CustomerConfig}
        Assert-True (-not $repeat.changed -and (Get-FileHash -LiteralPath $configPath).Hash -eq $afterHash) 'Repeated Setup rewrote unchanged data.'
        Assert-True ((Get-FileHash -LiteralPath "$configPath.bak").Hash -eq $beforeHash) 'Repeated Setup overwrote the original backup.'
        Assert-True (@(Get-ChildItem -LiteralPath $testRoot -Filter '*.tmp').Count -eq 0) 'Atomic write left temporary files.'

        $lock = [IO.File]::Open($configPath, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::Read)
        $failed = $false
        try { Write-JsonFile -Path $configPath -Json ([pscustomobject]@{ invalid = 'replacement' }) }
        catch { $failed = $true }
        finally { $lock.Dispose() }
        Assert-True ($failed -and (Get-FileHash -LiteralPath $configPath).Hash -eq $afterHash) 'Failed write damaged the existing config.'
        Assert-True (@(Get-ChildItem -LiteralPath $testRoot -Filter '*.tmp').Count -eq 0) 'Failed write left a temporary file.'

        $malformed = Join-Path $testRoot 'malformed.json'
        [IO.File]::WriteAllText($malformed, '{ invalid')
        $failed = $false
        try { Invoke-JsonPatchFile -Path $malformed -Patch ${function:Patch-CustomerConfig} | Out-Null }
        catch { $failed = $true }
        Assert-True ($failed -and [IO.File]::ReadAllText($malformed) -eq '{ invalid' -and -not (Test-Path -LiteralPath "$malformed.bak")) 'Malformed JSON was changed or backed up.'

        $configs = Join-Path $testRoot 'restore\vms\MuMuPlayer-12.0-0\configs'
        New-Item -ItemType Directory -Path $configs -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $configs 'customer_config.json'), 'changed')
        [IO.File]::WriteAllText((Join-Path $configs 'customer_config.json.bak'), $json)
        [IO.File]::WriteAllText((Join-Path $configs 'unrelated.json'), 'keep')
        [IO.File]::WriteAllText((Join-Path $configs 'unrelated.json.bak'), 'foreign backup')
        $script:Options.UserDataRoot = "$testRoot\user"
        $script:Options.ClassesRoot = 'HKCU:\Software\' + [IO.Path]::GetFileName($testRoot)
        $script:Editions = @{ chinese = @{UserConfigFolder = 'MuMuPlayer'} }
        $restore = Invoke-RestoreInstall -Install ([pscustomobject]@{ edition='chinese'; vms_path = (Join-Path $testRoot 'restore\vms') })
        Assert-True ($restore.files_restored -eq 1 -and [IO.File]::ReadAllText((Join-Path $configs 'customer_config.json')) -ceq $json) 'Managed backup was not restored.'
        Assert-True ([IO.File]::ReadAllText((Join-Path $configs 'unrelated.json')) -eq 'keep') 'Restore copied an unrelated backup.'
    }

    & {
        . $configDefinitions
        $script:Options = @{ Json = $true }
        function Invoke-RestMethod {
            param($Uri, $Headers, [switch]$UseBasicParsing, $TimeoutSec)
            [pscustomobject]@{ data = @([pscustomobject]@{ platform = 'win'; version = '6.8.5'; update_time = 0 }) }
        }
        function Invoke-HeadRequest {
            param($Url)
            $response = [pscustomobject]@{ StatusCode = 302; Headers = @{ Location = '/loop.exe' }; ContentLength = 1 }
            Add-Member -InputObject $response -MemberType ScriptMethod -Name Close -Value { }
            return $response
        }
        $refused = $false
        try { Resolve-MuMuDownload | Out-Null } catch { $refused = $_.Exception.Message -match 'successful final response' }
        Assert-True ($refused) 'A redirect loop was accepted as a completed download resolution.'

        $output = Join-Path $testRoot 'installer.exe'
        $metadata = Join-Path $testRoot 'installer.txt'
        [IO.File]::WriteAllText($output, 'original installer')
        [IO.File]::WriteAllText($metadata, 'original metadata')
        $script:FailTransfer = $false
        function Receive-Installer {
            param($Info, $Path)
            [IO.File]::WriteAllText($Path, 'replacement')
            if ($script:FailTransfer) { throw 'Simulated interrupted download.' }
        }
        $info = [pscustomobject]@{ content_length = 12; final_url = 'https://a11.gdl.netease.com/test.exe'; final_md5_hex = '0' * 32 }
        foreach ($failure in @('size','format','transfer','alias')) {
            if ($failure -eq 'format') { $info.content_length = 11 }
            $script:FailTransfer = $failure -eq 'transfer'
            $target = if ($failure -eq 'alias') { $output } else { $metadata }
            $refused = $false
            try { Save-MuMuInstaller -Info $info -OutputPath $output -MetadataPath $target | Out-Null } catch { $refused = $true }
            Assert-True ($refused -and [IO.File]::ReadAllText($output) -eq 'original installer' -and [IO.File]::ReadAllText($metadata) -eq 'original metadata') "Failed $failure verification overwrote an existing download."
            Assert-True (@(Get-ChildItem -LiteralPath $testRoot -Filter '*.download.exe').Count -eq 0) 'A failed download left temporary data.'
        }
    }

    & {
        . $kitsuneDefinitions
        $script:Options = @{ Instance = $null; Edition = 'auto'; Boots = 1; ApkPath = 'fixture'; GuestScript = 'fixture' }
        $installRoot = Join-Path $testRoot 'inventory'
        $vms = Join-Path $installRoot 'vms'
        foreach ($index in 1, 2) {
            New-Item -ItemType Directory -Path (Join-Path $vms "MuMuPlayerGlobal-12.0-$index\configs") -Force | Out-Null
        }
        $script:ProbedIndices = @()
        function Invoke-Manager {
            param($Context, $Arguments, $Description, $TimeoutSeconds, [switch]$AllowFailure)
            $script:ProbedIndices += $Arguments[2]
            [pscustomobject]@{ ExitCode = 0; Text = '1' }
        }
        $snapshot = [pscustomobject]@{
            Devices = @(
                [pscustomobject]@{ ExecutablePath = "$installRoot\nx_device\12.0\MuMuNxDevice.exe"; CommandLine = 'MuMuNxDevice.exe -v "1"'; ProcessId = 42001; CreationDate = [DateTime]::Now },
                [pscustomobject]@{ ExecutablePath = 'C:\AnotherMuMu\MuMuNxDevice.exe'; CommandLine = 'MuMuNxDevice.exe -v 2'; ProcessId = 42002; CreationDate = [DateTime]::Now }
            )
            Headless = @(
                [pscustomobject]@{ ExecutablePath = 'C:\Program Files\MuMuVMMVbox\Hypervisor\MuMuVMMHeadless.exe'; CommandLine = 'headless --comment "MuMuPlayerGlobal-12.0-1"'; ProcessId = 42003; CreationDate = [DateTime]::Now },
                [pscustomobject]@{ ExecutablePath = 'C:\AnotherMuMu\MuMuVMMHeadless.exe'; CommandLine = 'headless --comment MuMuPlayer-12.0-2'; ProcessId = 42004; CreationDate = [DateTime]::Now }
            )
        }
        $context = [pscustomobject]@{ Install = [pscustomobject]@{ edition = 'global'; install_root = $installRoot; vms_path = $vms }; Instance = '1' }
        $inventory = @(Get-InstanceInventoryFromDisk -Context $context -ProcessSnapshot $snapshot)
        Assert-True ($inventory.Count -eq 2 -and $inventory[0].is_android_started -and $inventory[0].pid -eq 42001) 'Quoted instance arguments were not matched.'
        Assert-True (-not $inventory[1].is_process_started -and $inventory[1].headless_pid -eq 0) 'Another MuMu edition was mistaken for this one.'
        $script:ProbedIndices = @()
        $one = @(Get-InstanceInventoryFromDisk -Context $context -ProcessSnapshot $snapshot -Instance '2')
        Assert-True ($one.Count -eq 1 -and $script:ProbedIndices.Count -eq 1 -and $script:ProbedIndices[0] -eq '2') 'Polling one instance must probe that guest without querying other running guests.'

        function Get-AllInstanceInfo {
            param($Context)
            [pscustomobject]@{ index = '1'; name = 'Android 12'; android_version = '12.0'; last_launch_timestamp = 1; is_process_started = $false; is_android_started = $false; headless_pid = 0 }
            [pscustomobject]@{ index = '2'; name = 'Android 15'; android_version = '15.0'; last_launch_timestamp = 2; is_process_started = $false; is_android_started = $false; headless_pid = 0 }
        }
        $refused = $false
        try { Resolve-TargetInstance -Context $context | Out-Null }
        catch { $refused = $_.Exception.Message -match 'Android 15' }
        Assert-True ($refused) 'The most recent unsupported Android instance was not refused.'

        $script:GuestOutput = @()
        function Invoke-ManagerShell {
            param($Context, $Command, $TimeoutSeconds, [switch]$AllowFailure)
            [pscustomobject]@{ ExitCode = 0; Output = $script:GuestOutput; Text = ($script:GuestOutput -join "`n") }
        }
        Assert-True (-not (Test-SystemModeRunning -Context $context)) 'A successful manager exit hid a failed guest system-mode check.'
        $script:GuestOutput = @('__MUMU_MAGISK_SYSTEM_MODE_OK__')
        Assert-True (Test-SystemModeRunning -Context $context) 'A confirmed system-mode check was rejected.'

        $script:GuestOutput = @('__MUMU_MAGISK_SYSTEM_MODE_OK__','unexpected')
        Assert-True (-not (Test-SystemModeRunning -Context $context)) 'Ambiguous System Mode output was accepted.'
        $script:Samples = 0
        function Invoke-RootShell {
            param($Context, $Command, $Phase)
            $script:Samples++
            if ($script:Samples -eq 2) { return @('0','1') }
            if ($script:Samples -gt 5) { throw 'Daemon sampling did not finish.' }
            return '1'
        }
        function Start-Sleep { param($Seconds) }
        Wait-ForStableMagiskDaemon -Context $context
        Assert-True ($script:Samples -eq 5) 'Invalid daemon output reused a previous successful sample.'

        $native = Invoke-NativeCommand -FilePath (Get-WindowsPowerShellPath) -Arguments @('-NoProfile', '-Command', '[Console]::Out.WriteLine("out"); [Console]::Error.WriteLine("err"); exit 7') -AllowFailure
        Assert-True ($native.ExitCode -eq 7 -and $native.Output.Count -eq 1 -and $native.Text -ceq 'out' -and $native.ErrorText -ceq 'err') 'Native command lost output or the exit code.'
        $timeout = Invoke-NativeCommand -FilePath (Get-WindowsPowerShellPath) -Arguments @('-NoProfile', '-Command', 'Start-Sleep -Seconds 30') -TimeoutSeconds 1 -AllowFailure
        Assert-True ($timeout.TimedOut -and $timeout.ExitCode -eq 124) 'Native command timeout did not terminate the child.'
    }

    & {
        . $kitsuneDefinitions
        $script:PackageName = 'io.github.huskydg.magisk'
        $context = [pscustomobject]@{ Instance = '7' }
        $script:ShellLines = @()
        function Invoke-ManagerShell {
            param($Context, $Command, $TimeoutSeconds, [switch]$AllowFailure)
            [pscustomobject]@{ ExitCode = 0; Output = $script:ShellLines; Text = ($script:ShellLines -join "`n") }
        }
        Assert-True (-not (Test-KitsuneAppRoot -Context $context)) 'Empty MuMu output was accepted as app root.'
        $script:ShellLines = @('10051 io.github.huskydg.magisk:root:0', '0 another.package:root:0')
        Assert-True (-not (Test-KitsuneAppRoot -Context $context)) 'An unprivileged or unrelated process was accepted as Kitsune root.'
        $script:ShellLines = @('    0 io.github.huskydg.magisk:root:0')
        Assert-True (Test-KitsuneAppRoot -Context $context) 'Verified Kitsune root service was rejected.'

        foreach ($lines in @(@('MUMU_SYSTEM_INSTALL_PRESENT'), @())) {
            $script:ShellLines = $lines
            $refused = $false
            try { Assert-NoExistingSystemInstall -Context $context } catch { $refused = $true }
            Assert-True ($refused) 'Existing or unverified System Mode was allowed into preparation.'
        }
        $script:ShellLines = @('MUMU_SYSTEM_INSTALL_ABSENT')
        Assert-NoExistingSystemInstall -Context $context

        $script:AdbUid = '0'
        $script:SuIdentity = 'uid=0(root) gid=0(root) context=u:r:magisk:s0'
        $script:SuExit = 0
        $script:SuRequests = 0
        function Invoke-Manager {
            param($Context, $Arguments, $Description, $TimeoutSeconds, [switch]$AllowFailure)
            if ($Arguments[0] -ne 'adb') { throw 'Authorization used the privileged vendor sh channel.' }
            if ($Arguments[-1] -eq 'shell id -u') { return [pscustomobject]@{ ExitCode = 0; Text = $script:AdbUid } }
            if ($Arguments[-1] -ne 'shell /sbin/magisk su -c id') { throw 'Unexpected authorization command.' }
            $script:SuRequests++
            [pscustomobject]@{ ExitCode = $script:SuExit; Text = $script:SuIdentity }
        }
        Assert-True (-not (Test-KitsuneShellAuthorization -Context $context) -and $script:SuRequests -eq 0) 'Root ADB bypassed the Android Shell authorization check.'
        $script:AdbUid = '2000'
        $script:SuIdentity = 'uid=0(root) gid=0(root) context=u:r:init:s0'
        Assert-True (-not (Test-KitsuneShellAuthorization -Context $context)) 'Vendor root was accepted as Magisk authorization.'
        $script:SuIdentity = 'uid=0(root) gid=0(root) context=u:r:magisk:s0'
        Assert-True (Test-KitsuneShellAuthorization -Context $context) 'Actual Android Shell Magisk root was rejected.'
        $script:SuIdentity += "`nuid=2000(shell)"
        Assert-True (-not (Test-KitsuneShellAuthorization -Context $context)) 'Conflicting identities were accepted.'
        $script:SuIdentity = 'uid=0(root) gid=0(root) context=u:r:magisk:s0'
        $script:SuExit = 13
        Assert-True (-not (Test-KitsuneShellAuthorization -Context $context)) 'A denied su request was accepted.'

        $script:ShellLines = @('versionCode=31000','versionName=31.0-kitsune','versionCode=999')
        Assert-True (-not (Get-KitsunePackageInfo $context).Installed) 'Conflicting installed package versions were accepted.'
        $script:AppLaunches = 0
        function Invoke-Manager { param($Context, $Arguments, $Description) }
        function Launch-Kitsune { param($Context) $script:AppLaunches++ }
        $script:ShellLines = @('MUMU_KITSUNE_STOPPED')
        Restart-Kitsune -Context $context
        Assert-True ($script:AppLaunches -eq 1) 'Kitsune did not relaunch after its stop was verified.'
        $script:AppLaunches = 0
        function Restart-Kitsune { param($Context) $script:AppLaunches++ }
        function Test-KitsuneAppRoot { param($Context) return ($script:AppLaunches -ge 2) }
        Ensure-KitsuneAppRoot -Context $context -RootTimeoutSeconds 1
        Assert-True ($script:AppLaunches -eq 2) 'Preparation did not restart Kitsune after its cached root failure.'
    }

    & {
        . $kitsuneDefinitions
        $script:Options = @{ Action = 'prepare' }
        $script:RemoteSanitizer = '/data/local/tmp/mumu-magisk-guest-sanitize.sh'
        $script:Events = @()
        $script:ExistingInstall = $false
        $script:GatePasses = $true
        function Assert-Administrator { }
        function Assert-ExactKitsuneApk { return 'fixture.apk' }
        function New-Context { [pscustomobject]@{ Instance = '7' } }
        function Get-InstanceInfo { param($Context) [pscustomobject]@{ is_android_started = $false } }
        function Assert-Android12Guest { $script:Events += 'sdk' }
        function Assert-ManagerIdentity { $script:Events += 'identity' }
        function Get-InstanceSettings { [pscustomobject]@{ root_permission='false'; system_disk_readonly='true' } }
        function Invoke-BasePathRepair { $script:Events += 'repair' }
        function Start-Instance { param($Context) $script:Events += 'start' }
        function Stop-Instance { param($Context) $script:Events += 'stop' }
        function Assert-NoExistingSystemInstall {
            param($Context)
            $script:Events += 'inspect'
            if ($script:ExistingInstall) { throw 'Existing installation.' }
        }
        function Set-InstanceSettings { param($Context, $VendorRootEnabled) $script:Events += "root=$VendorRootEnabled" }
        function Push-Sanitizer { param($Context) $script:Events += 'push'; return 'script-hash' }
        function Get-VendorSuSha256 { param($Context) return 'vendor-hash' }
        function Invoke-VendorRootShell {
            param($Context, $Command)
            if ($Command -match ' prepare ') {
                $script:Events += 'prepare'
                if ($script:FailDaemonOnce) {
                    $script:FailDaemonOnce = $false
                    throw 'SANITIZE_REFUSED: MuMu vendor root daemon did not start'
                }
                return 'SANITIZE_OK mode=prepare recovery=/data/local/tmp/mumu-magisk-vendor-backup'
            }
            if ($Command -match ' init-only$') {
                $script:Events += 'disable-daemon'
                return 'SANITIZE_OK mode=init-only recovery=/data/local/tmp/mumu-magisk-vendor-backup'
            }
            throw 'Unexpected vendor command.'
        }
        function Install-KitsuneApk { param($Context) $script:Events += 'apk' }
        function Ensure-KitsuneAppRoot { param($Context) $script:Events += 'app-root' }
        [void](Invoke-Prepare)
        Assert-True (($script:Events -join ',') -eq 'repair,start,sdk,inspect,stop,identity,root=True,start,sdk,inspect,push,prepare,apk,app-root') 'Preparation disabled vendor root early or omitted verified app root.'
        $script:Events = @()
        $script:FailDaemonOnce = $true
        function Invoke-ColdBoot { $script:Events += 'cold' }
        [void](Invoke-Prepare)
        Assert-True (($script:Events -join ',') -eq 'repair,start,sdk,inspect,stop,identity,root=True,start,sdk,inspect,push,prepare,identity,cold,sdk,inspect,push,prepare,apk,app-root') 'A failed daemon was retried without revalidating the guest.'
        $script:Events = @()
        $script:ExistingInstall = $true
        $refused = $false
        try { Invoke-Prepare } catch { $refused = $true }
        Assert-True ($refused -and ($script:Events -join ',') -eq 'repair,start,sdk,inspect') 'Preparation changed root settings on an existing installation.'

        function Assert-SystemInstallComplete {
            param($Context)
            $script:Events += 'gate'
            if (-not $script:GatePasses) { throw 'System files are incomplete.' }
        }
        function Launch-Kitsune { param($Context) $script:Events += 'app' }
        function Ensure-KitsuneShellAuthorization { param($Context) $script:Events += 'shell-grant' }
        function Invoke-QualificationBoots {
            param($Context)
            $script:Events += 'qualify'
            if ($script:FailQualification) { throw 'Qualification failed.' }
        }
        function Invoke-PrivacySetup {
            param($Context)
            if ($Context.Instance -cne '7') { throw 'Privacy used the wrong instance.' }
            $script:Events += 'privacy'
        }
        $script:Events = @()
        Invoke-Finalize
        $finalize = 'start,sdk,push,gate,disable-daemon,shell-grant,stop,root=False,qualify'
        Assert-True (($script:Events -join ',') -eq "$finalize,privacy") 'Finalization must verify root and cold boot before privacy changes.'
        $script:Events = @()
        $script:Options.NoDebloat = $true
        Invoke-Finalize
        Assert-True (($script:Events -join ',') -eq $finalize) 'Opting out changed the root workflow or still applied privacy changes.'
        $script:Options.NoDebloat = $false
        $script:FailQualification = $true
        $script:Events = @()
        $refused = $false
        try { Invoke-Finalize } catch { $refused = $true }
        Assert-True ($refused -and ($script:Events -join ',') -eq $finalize) 'Privacy ran after a failed qualification.'
        $script:FailQualification = $false
        $script:Events = @()
        $script:GatePasses = $false
        $refused = $false
        try { Invoke-Finalize } catch { $refused = $true }
        Assert-True ($refused -and ($script:Events -join ',') -eq 'start,sdk,push,gate,app') 'A failed install gate disabled the vendor daemon.'
    }

    & {
        . $kitsuneDefinitions
        # Route Direct Install through the actual profile code. Stub Windows
        # shortcut access and all guest actions, keeping writes in the fixture.
        $script:Options = @{ Action='install'; NoDebloat=$false; Edition='global' }
        $root = Join-Path $testRoot 'confirmation'
        $source = @{edition='global'; install_root=$root; vms_path="$root\vms"}
        [void][IO.Directory]::CreateDirectory("$root\vms\MuMuPlayerGlobal-12.0-7\configs")
        $target = [pscustomobject]@{Instance='7'; Install=$source}
        $player = "$root\nx_device\12.0\shell\MuMuNxDevice.exe"
        $features = "$root\overlay\nx_device\12.0\features.json"
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($features))
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($player))
        $map = & { . $configDefinitions; Get-PlayerFeatureProfile }
        $schema = @($map.feature.Keys | ForEach-Object { "feature.$_.enabled" }) -join [char]0
        [IO.File]::WriteAllText($player,([string][char]0 + $schema + [char]0))
        $script:ConfigHelper = Join-Path $testRoot 'isolated-appearance.ps1'
        $helper = '$script:Options = @{}' + [Environment]::NewLine + $configDefinitions.ToString() + [Environment]::NewLine + @'
function Set-MuMuLaunchAppearance {
    param($Install,$Windows,[switch]$Restore)
    return "Direct=$($Windows.DirectLink) Restore=$($Restore.IsPresent)"
}
'@
        [IO.File]::WriteAllText($script:ConfigHelper,$helper)
        $windows = @{ Player=@{FileName=$player}; Restore=$false }
        function Invoke-Prepare { return $target }
        function Read-Host { $script:PromptCount++; return $script:Response }
        function Invoke-Finalize {
            param($Context)
            if ($Context -ne $target) { throw 'Installation lost the selected instance.' }
            $script:FinishCount++
            if (-not $script:Options.NoDebloat) { Invoke-ConfigHelper TitleBar $Context.Install $windows }
        }
        foreach ($case in @(
            @{ Reply='' }, @{ Reply='  hide ' }, @{ Reply=''; Skip=$true }, @{ Reply='HIDE'; Skip=$true }
        )) {
            $script:PromptCount = $script:FinishCount = 0
            $script:Response = $case.Reply
            $script:Options.NoDebloat = [bool]$case.Skip
            $result = Invoke-Install
            Assert-True ($script:PromptCount -eq 1 -and $script:FinishCount -eq 1) 'The single Direct Install confirmation changed.'
            Assert-True ([IO.File]::Exists($features) -eq (-not $case.Skip)) 'The ordinary install did not apply the profile or ignored --no-debloat.'
            if (-not $case.Skip) {
                Assert-True ($result -match 'Direct=False Restore=False') 'The persistent profile also created an unnecessary desktop link.'
                $windows.Restore = $true
                $restored = Invoke-ConfigHelper TitleBar $source $windows
                Assert-True ($restored -match 'restored.+Restore=True' -and -not [IO.File]::Exists($features)) 'Restore did not reach both appearance helpers.'
                $windows.Restore = $false
            }
        }
        $script:Options.NoDebloat = $false
        $script:Response = $null
        $script:FinishCount = 0
        $refused = $false
        try { Invoke-Install } catch { $refused = $_.Exception.Message -match 'No interactive confirmation' }
        Assert-True ($refused -and -not $script:FinishCount -and -not [IO.File]::Exists($features)) 'Missing Direct Install confirmation was accepted as Enter.'
        [IO.File]::WriteAllText($features,'{"custom":true}')
        $fallback = Invoke-ConfigHelper TitleBar $source $windows
        Assert-True ($fallback -match 'Direct=True Restore=False' -and [IO.File]::ReadAllText($features) -ceq '{"custom":true}') 'Custom profile did not fall back to a direct player shortcut.'
    }

    & {
        . $kitsuneDefinitions
        $ctx = [pscustomobject]@{ Instance='7'; Install=@{edition='global'} }
        $script:RemoteSanitizer = '/data/local/tmp/mumu-magisk-test.sh'
        $script:Upload = @{ Context=$ctx; Path=$script:RemoteSanitizer; Hash=('a' * 64) }
        $script:Calls = $script:Desktop = $script:Appearance = 0
        function Get-VerifiedTitleBarStyle { @{Bytes=[byte[]]@(1,2)} }
        function Get-MuMuWindowLaunch { param($Context,[switch]$ManagerWindow,$VerifiedStyle) @{FileName='test'} }
        function Assert-ManagerIdentity { param($Context) if ($Context -ne $ctx) { throw 'Wrong instance' } }
        function Invoke-ManagerShell {
            param($Context,$Command,$TimeoutSeconds,[switch]$AllowFailure)
            $script:Calls++
            if ($Context -ne $ctx -or $TimeoutSeconds -gt 60) { throw 'Wrong target or missing deadline.' }
            return $script:Reply
        }
        function Invoke-ConfigHelper {
            param($Action,$Install,$Windows)
            if ($Action -eq 'StartupPrivacy' -and $Install -eq $ctx.Install) { $script:Desktop++ }
            if ($Action -eq 'TitleBar' -and $Install -eq $ctx.Install -and $Windows.Instance -ceq '7') { $script:Appearance++ }
            return 'disabled'
        }
        $marker = 'PRIVACY_OK hosts=filtered store=disabled accelerator=disabled usage=restricted'
        foreach ($case in 'extra','duplicate','failed','timeout','stderr','empty') {
            $script:Reply = @{ ExitCode=0; TimedOut=$false; Text=$marker; ErrorText='' }
            switch ($case) {
                'extra' { $script:Reply.Text = "unexpected`n$marker" }
                'duplicate' { $script:Reply.Text += "`n$marker" }
                'failed' { $script:Reply.ExitCode = 1 }
                'timeout' { $script:Reply.TimedOut = $true }
                'stderr' { $script:Reply.ErrorText = 'error' }
                'empty' { $script:Reply.Text = '' }
            }
            $before = $script:Calls
            $refused = $false
            try { Invoke-PrivacySetup $ctx } catch { $refused = $_.Exception.Message -match 'Kitsune passed qualification' }
            Assert-True ($refused -and $script:Calls -eq $before+1 -and $script:Desktop -eq 0 -and $script:Appearance -eq 0) "Invalid privacy result accepted or retried: $case"
        }
        $script:Reply.Text = $marker
        Invoke-PrivacySetup $ctx
        Assert-True ($script:Desktop -eq 1 -and $script:Appearance -eq 1) 'Windows privacy did not follow a verified guest result.'
        $originalAppData = $env:APPDATA
        try {
            $env:APPDATA = $testRoot
            Invoke-PrivacySetup $ctx
            Assert-True ($script:Desktop -eq 2 -and $script:Appearance -eq 1) 'A redirected integration run touched the shared player or Windows links.'
        } finally { $env:APPDATA = $originalAppData }
    }

    $emptyRegistry = 'Registry::HKEY_CURRENT_USER\Software\mumu-correctness-no-install-' + [Guid]::NewGuid().ToString('N')
    $emptyJson = & powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File (Join-Path $repoRoot 'scripts\MuMuConfig.ps1') FindInstall --registry-root $emptyRegistry --json
    Assert-True ($LASTEXITCODE -eq 1 -and ($emptyJson -join '').Trim() -eq '[]') 'Empty discovery did not return valid JSON and a failure status.'

    # No real MuMu state is touched by launcher tests: only the help action and stub helpers run.
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        $launcherRoot = Join-Path $testRoot "Downloaded & extracted (test) [brackets]! 'apostrophe'"
        New-Item -ItemType Directory -Path (Join-Path $launcherRoot 'scripts'), (Join-Path $launcherRoot 'Tools') -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $repoRoot 'scripts\mumu-guest-sanitize.sh') -Destination (Join-Path $launcherRoot 'scripts')
        [IO.File]::WriteAllText((Join-Path $launcherRoot 'Tools\app-release.apk'), 'help-only fixture')
        foreach ($launcher in @('Setup.bat', 'RestoreMuMuConfig.bat', 'Kitsune.bat')) {
            $launcherPath = Join-Path $launcherRoot $launcher
            Copy-Item -LiteralPath (Join-Path $repoRoot $launcher) -Destination $launcherPath
            foreach ($helper in @('MuMuConfig.ps1', 'Kitsune.ps1')) {
                $destination = Join-Path $launcherRoot "scripts\$helper"
                Copy-Item -LiteralPath (Join-Path $repoRoot "scripts\$helper") -Destination $destination
                Set-Content -LiteralPath $destination -Stream Zone.Identifier -Value "[ZoneTransfer]`r`nZoneId=3" -Encoding ASCII
            }
            $help = Invoke-Launcher -Path $launcherPath -Arguments '--help'
            Assert-True ($help.ExitCode -eq 0 -and $help.Text -match 'Usage:') "Downloaded helper or special-character path failed for $launcher`: $($help.Text)"
            if ($launcher -ne 'Kitsune.bat') {
                $absent = Join-Path $launcherRoot ('missing ' + [char]0x6D4B + [char]0x8BD5)
                $failureJson = Invoke-Launcher -Path $launcherPath -Arguments ('--dry-run --json --install-root "' + $absent + '"')
                $parsedError = $failureJson.Text | ConvertFrom-Json
                Assert-True ($failureJson.ExitCode -eq 1 -and $parsedError.error.Contains($absent)) 'Launcher corrupted machine output or a Unicode argument.'
            }
            if ($launcher -eq 'Kitsune.bat') {
                $invalidApk = Invoke-Launcher -Path $launcherPath -Arguments ('prepare --install-root "' + (Join-Path $launcherRoot 'missing-install') + '"')
                Assert-True ($invalidApk.ExitCode -eq 1 -and $invalidApk.Text -match 'Wrong Kitsune APK') 'The actual Kitsune launcher could not run its hash preflight (check inherited PowerShell module paths).'
            }
            $helperName = if ($launcher -eq 'Kitsune.bat') { 'Kitsune.ps1' } else { 'MuMuConfig.ps1' }
            $helperPath = Join-Path $launcherRoot "scripts\$helperName"
            [IO.File]::WriteAllText($helperPath, '$ErrorActionPreference = ''Stop''; $null = Get-FileHash -LiteralPath $PSCommandPath; Write-Host "FIXTURE_RESULT"; exit 7')
            $failed = Invoke-Launcher -Path $launcherPath -ExpectPause
            Assert-True ($failed.ExitCode -eq 7 -and $failed.Text -match 'FIXTURE_RESULT') "Launcher lost the helper's failure status: $launcher"
            $automatic = Invoke-Launcher -Path $launcherPath -NoPause
            Assert-True ($automatic.ExitCode -eq 7) "MUMU_NO_PAUSE did not preserve the failure status: $launcher"
            Remove-Item -LiteralPath $helperPath
            $missing = Invoke-Launcher -Path $launcherPath -ExpectPause
            Assert-True ($missing.ExitCode -eq 1 -and $missing.Text -match 'missing') "Missing-file startup failure was not visible: $launcher"
        }
    } else {
        Write-Host 'Launcher elevation tests skipped: run as administrator to avoid an interactive UAC prompt.'
    }
    Write-Host "Correctness tests passed ($script:Assertions assertions)."
} finally {
    $resolved = [IO.Path]::GetFullPath($testRoot)
    $tempPrefix = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
    if (-not $resolved.StartsWith($tempPrefix, [StringComparison]::OrdinalIgnoreCase) -or
        (Split-Path -Leaf $resolved) -notmatch '^mumu-correctness-[a-f0-9]{32}$') { throw 'Unsafe test cleanup path.' }
    for ($attempt = 1; (Test-Path -LiteralPath $resolved) -and $attempt -le 5; $attempt++) {
        try { Remove-Item -LiteralPath $resolved -Recurse -Force; break }
        catch { if ($attempt -eq 5) { throw }; Start-Sleep -Milliseconds 500 }
    }
}
