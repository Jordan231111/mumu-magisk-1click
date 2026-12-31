param(
    [string]$InstallRoot,
    [ValidateSet('global', 'chinese')][string]$Edition = 'global',
    [ValidateRange(1, 5)][int]$Boots = 3,
    [switch]$KitsuneInstall,
    [switch]$DownloadInstall,
    [switch]$RepeatPrivacy,
    [switch]$TestConfiguration,
    [string]$ReportPath
)

# Opt-in only: this suite requires an installed MuMu Android 12 engine.
# It creates its own instance and removes it even if a boot assertion fails.
$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$script:RepositoryRoot = $repoRoot
$script:TitleBarStyle = Join-Path $repoRoot 'scripts\mumu-titlebar.qss'
$parseErrors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $repoRoot 'scripts\Kitsune.ps1'), [ref]$null, [ref]$parseErrors)
if ($parseErrors.Count -gt 0) { throw 'Kitsune.ps1 has parse errors.' }
. ([scriptblock]::Create((@($ast.EndBlock.Statements | Where-Object {
    $_ -is [Management.Automation.Language.FunctionDefinitionAst]
} | ForEach-Object { $_.Extent.Text }) -join "`n")))

Assert-Administrator
if ($DownloadInstall -or $RepeatPrivacy) { $KitsuneInstall = $true }
$discovery = @(
    '-NoProfile', '-ExecutionPolicy', 'RemoteSigned', '-File', (Join-Path $repoRoot 'scripts\MuMuConfig.ps1'),
    '-Action', 'FindInstall', '--edition', $Edition, '--json'
)
if ($InstallRoot) { $discovery += @('--install-root', $InstallRoot) }
$installResult = Invoke-NativeCommand -FilePath (Get-WindowsPowerShellPath) -Arguments $discovery
$installs = @($installResult.Text | ConvertFrom-Json)
if ($installs.Count -ne 1) { throw 'Expected exactly one test installation.' }
$context = [pscustomobject]@{
    Install = $installs[0]
    Manager = (Resolve-MuMuManager -InstallRoot $installs[0].install_root)
    Instance = ''
}
$vmsPath = [IO.Path]::GetFullPath($context.Install.vms_path).TrimEnd('\')
$before = @(Get-ChildItem -LiteralPath $vmsPath -Directory | Select-Object -ExpandProperty Name | Sort-Object)
$occupied = @($before | ForEach-Object { if ($_ -match '^MuMuPlayer(?:Global)?-\d+(?:\.\d+)?-(\d+)$') { [int]$Matches[1] } })
$index = 0
while ($occupied -contains $index) { $index++ }
$context.Instance = [string]$index
$prefix = if ($Edition -eq 'global') { 'MuMuPlayerGlobal' } else { 'MuMuPlayer' }
$vmName = "$prefix-12.0-$index"
$instancePath = [IO.Path]::GetFullPath((Join-Path $vmsPath $vmName))
if (-not $instancePath.StartsWith($vmsPath + '\', [StringComparison]::OrdinalIgnoreCase) -or
    (Test-Path -LiteralPath $instancePath)) { throw 'Unsafe or occupied integration-test instance path.' }
$testName = 'BootRegression-' + [Guid]::NewGuid().ToString('N')
$ownedCreation = $null
$ownedName = $null
function Get-TestIdentity {
    $result = Invoke-Manager -Context $context -Arguments @('info', '-v', $context.Instance)
    $identity = Convert-ManagerJson -Result $result -Description 'Disposable instance identity'
    foreach ($path in @($instancePath, "$instancePath\configs", "$instancePath\configs\extra_config.json")) {
        if ([IO.File]::GetAttributes($path) -band [IO.FileAttributes]::ReparsePoint) { throw "Unexpected link in disposable instance $path" }
    }
    $extra = [IO.File]::ReadAllText("$instancePath\configs\extra_config.json") | ConvertFrom-Json
    $version = [string]$identity.android_version
    if (-not $identity.PSObject.Properties['android_version']) { $version = [string]$extra.series }
    if ($identity.error_code -ne 0 -or $identity.index -ne $context.Instance -or $version -notin @('12','12.0') -or
        [int64]$identity.created_timestamp -le 0 -or [string]$identity.created_timestamp -ne [string]$extra.createTime -or
        ($ownedCreation -and $ownedCreation -ne $identity.created_timestamp) -or ($ownedName -and $ownedName -cne $extra.playerName)) {
        throw "Cannot prove ownership of index $index. Refusing further actions including deletion."
    }
    return $identity
}

function Get-PrivateDnsState {
    $result = Invoke-ManagerShell $context 'settings get global private_dns_mode; settings get global private_dns_specifier'
    if ($result.ErrorText -or $result.Output.Count -ne 2 -or $result.Output[0] -notin @('null','off','opportunistic','hostname')) {
        throw 'Could not read the Android DNS settings.'
    }
    return $result.Text
}

function Test-PrivacyState {
    [void](Get-TestIdentity)
    if ((Get-PrivateDnsState) -cne $originalDns) { throw 'The installer changed Android Private DNS.' }
    $hostsFile = (Invoke-ManagerShell $context 'cat /system/etc/hosts').Output
    if ($hostsFile -match '(?i)google|doubleclick|unityads|applovin|appsflyer') {
        throw 'The installer added an unrelated game ad or analytics rule.'
    }
    foreach ($domain in 'report-api.mumuplayer.com','store-api.mumuglobal.com') {
        if (@($hostsFile -ceq "0.0.0.0 $domain").Count -ne 1) { throw "Missing or repeated local rule for $domain." }
        $ping = Invoke-ManagerShell $context "ping -c 1 -W 1 $domain 2>&1" -AllowFailure -TimeoutSeconds 5
        if ($ping.TimedOut -or $ping.Text -cnotmatch '^PING .*\((0\.0\.0\.0|127\.0\.0\.1)\)') {
            throw "Expected a local address for $domain. Got $($ping.Text) $($ping.ErrorText)"
        }
    }
    if (-not ($hostsFile -match '^127\.0\.0\.1\s+localhost')) { throw 'Lost localhost entry.' }
    $launcher = (Invoke-ManagerShell $context 'pm path --user 0 app.lawnchair' -AllowFailure).Text
    if ($launcher -match '^package:/system/priv-app/app\.lawnchair') {
        $op = Invoke-ManagerShell $context 'cmd appops get --user 0 app.lawnchair GET_USAGE_STATS'
        if ($op.Text -notmatch '^GET_USAGE_STATS: ignore') { throw "Launcher usage restriction missing. $($op.Text)" }
        $homeApp = Invoke-ManagerShell $context 'cmd package resolve-activity --brief --user 0 -a android.intent.action.MAIN -c android.intent.category.HOME'
        if ($homeApp.Text -notmatch 'app\.lawnchair/') { throw "Missing home app. $($homeApp.Text)" }
    }
    $store = (Invoke-ManagerShell $context 'dumpsys package com.mumu.store').Text
    $factory = $store -match 'codePath=/system/priv-app/com\.mumu\.store(?:_overseas)?\s'
    if ($factory -and $store -notmatch 'User 0: [^\r\n]*installed=true [^\r\n]*enabled=[234]\b') {
        throw 'Factory MuMu Store was not disabled for Android user 0.'
    }
    $acc = (Invoke-ManagerShell $context 'dumpsys package com.mumu.acc').Text
    $hasAccelerator = $acc -match 'codePath=/system/priv-app/com\.mumu\.acc(?:_overseas)?\s'
    if ($hasAccelerator -and $acc -notmatch 'User 0: [^\r\n]*installed=true [^\r\n]*enabled=[234]\b') {
        throw 'Unused factory accelerator was not disabled on the fresh guest.'
    }
    $processes = (Invoke-ManagerShell $context 'ps -A -o NAME').Output
    if ($processes -cnotcontains 'system_server' -or ($factory -and $processes -match '^com\.mumu\.store(:|$)') -or
        ($hasAccelerator -and $processes -match '^com\.mumu\.acc(:|$)')) {
        throw 'Could not verify that disabled MuMu services stopped.'
    }
    $result = Invoke-ManagerShell $context 'sha256sum /system/etc/hosts'
    if ($result.ErrorText -or $result.Text -cnotmatch '\A([0-9a-f]{64})\s+/system/etc/hosts\z') {
        throw "Unexpected guest privacy state: $($result.Text) $($result.ErrorText)"
    }
    return [ordered]@{ dns_unchanged=$true; hosts_hash=$Matches[1]; store_disabled=$factory; accelerator_disabled=$hasAccelerator }
}
$timerTotal = [Diagnostics.Stopwatch]::StartNew()
$report = [ordered]@{
    mumu_version = (Convert-ManagerJson -Result (Invoke-Manager -Context $context -Arguments @('version')) -Description 'MuMu version').version
    instance = $index
    name = $testName
    original_directories = $before
    boots = @()
    cleaned_up = $false
}

try {
    $missing = Invoke-Manager -Context $context -Arguments @('info', '-v', $context.Instance) -AllowFailure
    if ($missing.TimedOut -or ($missing.Text | ConvertFrom-Json).errcode -ne -200 -or (Test-Path -LiteralPath $instancePath)) {
        throw "Manager could not confirm that test index $index is free."
    }
    $earliest = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds() * 1000L
    Write-Step "Creating disposable Android 12 instance $index ($testName)"
    $created = Invoke-Manager -Context $context -Arguments @('create', '-v', $context.Instance, '--version', '12') -TimeoutSeconds 180 -ShowOutput
    if (-not (Test-Path -LiteralPath $instancePath -PathType Container)) { throw "MuMu did not create the requested test instance: $($created.Text)" }
    $owner = Get-TestIdentity
    if ([long]$owner.created_timestamp -lt $earliest) { throw 'Instance predates creation request.' }
    $ownedCreation = $owner.created_timestamp
    [void](Invoke-Manager -Context $context -Arguments @('rename', '-v', $context.Instance, '-n', $testName) -ShowOutput)

    $renamed = Get-TestIdentity
    if ($renamed.name -cne $testName) { throw 'Could not verify the unique test name.' }
    $ownedName = $testName
    [void](Get-TestIdentity)
    for ($boot = 1; $boot -le $Boots; $boot++) {
        $timer = [Diagnostics.Stopwatch]::StartNew()
        $info = Invoke-ColdBoot -Context $context
        $timer.Stop()
        $sdk = Invoke-Manager -Context $context -Arguments @('sh', '-v', $context.Instance, '-c', 'getprop ro.build.version.sdk') -TimeoutSeconds 5
        if (-not $info.is_android_started -or $info.boot_probe_output.Trim() -ne '1' -or @('31', '32') -notcontains $sdk.Text.Trim()) {
            throw "Cold boot $boot did not verify the Android 12 guest: $($info | ConvertTo-Json -Compress); SDK=$($sdk.Text)"
        }
        $snapshot = Get-MuMuProcessSnapshot
        $device = @($snapshot.Devices | Where-Object { [int]$_.ProcessId -eq [int]$info.pid })
        $legacyPattern = '(?:^|\s)-v\s+"?' + [regex]::Escape($context.Instance) + '"?(?:\s|$)'
        # Exercise the issue's --vm-only process format against a real guest,
        # even on builds that still supply both -v and --vm in their command line.
        $modernDevices = @($snapshot.Devices | ForEach-Object {
            [pscustomobject]@{
                ExecutablePath = $_.ExecutablePath
                CommandLine = [regex]::Replace($_.CommandLine, '(?:^|\s)-v\s+(?:"\d+"|\d+)(?=\s|$)', '')
                ProcessId = $_.ProcessId
                CreationDate = $_.CreationDate
            }
        })
        $modernInfo = @(Get-InstanceInventoryFromDisk -Context $context -Instance $context.Instance -ProcessSnapshot ([pscustomobject]@{
            Devices = $modernDevices; Headless = $snapshot.Headless
        }))[0]
        if ($device.Count -eq 1 -and $device[0].CommandLine -match '(?:^|\s)--vm\s' -and $modernInfo.pid -ne $info.pid) {
            throw 'The --vm-only process format was not recognized for the real guest.'
        }
        $withoutProcesses = @(Get-InstanceInventoryFromDisk -Context $context -Instance $context.Instance -ProcessSnapshot ([pscustomobject]@{
            Devices = @(); Headless = @()
        }))[0]
        if (-not $modernInfo.is_android_started -or -not $withoutProcesses.is_android_started) {
            throw 'The real Android boot depended on legacy process arguments or Windows process metadata.'
        }
        $report.boots += [ordered]@{
            number = $boot
            seconds = [Math]::Round($timer.Elapsed.TotalSeconds, 2)
            boot_completed = $info.boot_probe_output.Trim()
            sdk = $sdk.Text.Trim()
            device_pid = $info.pid
            headless_pid = $info.headless_pid
            command_line = if ($device.Count -eq 1) { $device[0].CommandLine } else { '' }
            legacy_device_match = ($device.Count -eq 1 -and $device[0].CommandLine -match $legacyPattern)
            vm_name_only_pid = $modernInfo.pid
            ready_without_process_metadata = $withoutProcesses.is_android_started
        }
        # Calling Start-Instance on the running guest must preserve its process.
        $alreadyReady = Start-Instance -Context $context
        if (-not $alreadyReady.is_android_started -or $alreadyReady.headless_pid -ne $info.headless_pid) {
            throw 'An already booted guest was restarted or rejected.'
        }
        Write-Step "Live cold boot $boot of $Boots passed in $($report.boots[-1].seconds) seconds"
    }
    [void](Get-TestIdentity)
    if ((Resolve-TargetInstance -Context $context) -ne $context.Instance) { throw 'Auto-selection did not choose the running test guest.' }
    $report.auto_selected = $context.Instance
    if ($TestConfiguration) {
        Stop-Instance $context
        [void](Get-TestIdentity)
        $configModule = New-Module -ArgumentList (Join-Path $repoRoot 'scripts\MuMuConfig.ps1') -ScriptBlock {
            param($Path)
            . $Path
            $script:Options.NoKill = $true
            $script:Options.Json = $true
        }
        $configDir = Join-Path $instancePath 'configs'
        $paths = @('customer_config.json','vm_config.json','shell_config.json') | ForEach-Object { Join-Path $configDir $_ }
        $hashes = @((Get-FileHash -LiteralPath $paths).Hash)
        $watch = [Diagnostics.Stopwatch]::StartNew()
        foreach ($step in 'dry','setup','repeat','restore','restored') {
            [void](Get-TestIdentity)
            if ($step -eq 'setup') {
                # Simulate a racing writer after validation, with the second
                # target locked against replacement. Only this guest is eligible.
                $lock = [IO.File]::Open($paths[1],'Open','Read','Read')
                $failed = $false
                try {
                    & $configModule {
                        param($Install,$Id)
                        $script:Options.DryRun = $false
                        Invoke-InstallPlan -Install $Install -Instance $Id
                    } $context.Install $context.Instance | Out-Null
                } catch { $failed = $true } finally { $lock.Dispose() }
                if (-not $failed -or ($hashes -join ',') -ne (@((Get-FileHash -LiteralPath $paths).Hash) -join ',')) {
                    throw 'The locked-file recovery did not preserve the original guest.'
                }
                $report.lock_recovery = $true
            }
            $result = & $configModule {
                param($Install,$Id,$Step)
                $script:Options.DryRun = $Step -eq 'dry'
                Invoke-InstallPlan -Install $Install -Instance $Id -Restore:($Step -like 'restore*')
            } $context.Install $context.Instance $step
            if ($result.instances.Count -ne 1 -or $result.instances[0].instance -ne $vmName) { throw 'Configuration escaped the disposable instance.' }
            switch ($step) {
                'dry' {
                    if ($result.files_changed -ne 0 -or $result.files_would_change -lt 2) { throw 'Wrong preview.' }
                    $expected = $result.files_would_change
                }
                'setup' {
                    $settings = Get-InstanceSettings $context
                    Write-Step "After setup, Manager reports root=$($settings.root_permission) readonly=$($settings.system_disk_readonly)"
                    if ([string]$settings.root_permission -ne 'true' -or [string]$settings.system_disk_readonly -ne 'false') {
                        throw 'MuMuManager did not confirm the configured settings.'
                    }
                    $customer = [IO.File]::ReadAllText($paths[0]) | ConvertFrom-Json
                    $vm = [IO.File]::ReadAllText($paths[1]) | ConvertFrom-Json
                    if ($result.files_changed -ne $expected -or $customer.setting.other_setting.root_mode -ne '1' -or
                        $customer.setting.disk_share.mode.choose -ne 'disk_share.mode.writable' -or
                        ($vm.vm.system_vdi.sharable -ne 'Writable' -and $vm.system_vdi.sharable -ne 'Writable')) { throw 'Setup verification failed.' }
                }
                'repeat' { if ($result.files_changed) { throw 'Setup was not idempotent.' } }
                'restore' { if ($result.files_restored -ne $expected) { throw 'Incomplete restore.' } }
                'restored' { if ($result.files_restored) { throw 'Restore was not idempotent.' } }
            }
            if ($step -in @('dry','restore','restored') -and ($hashes -join ',') -ne (@((Get-FileHash -LiteralPath $paths).Hash) -join ',')) {
                throw "Original files do not match after $step."
            }
        }
        $report.config_seconds = [math]::Round($watch.Elapsed.TotalSeconds, 3)
        Write-Step 'Verified preview, setup, repeat and byte-for-byte restore on the disposable guest'
        # Exercise an ordinary Windows shortcut on this guest. All shell folders
        # are fixtures, and no shared engine preference is installed.
        if ([IO.File]::Exists("$($context.Install.install_root)\nx_device\12.0\shell\MuMuNxDevice.exe") -and
            [IO.File]::Exists("$($context.Install.install_root)\nx_main\MuMuNxMain.exe")) {
            [void](Get-TestIdentity)
            $fixtureDir = Join-Path $instancePath "$testName\Shortcut test"
            foreach ($folder in 'Desktop','Programs','Local') {
                [void][IO.Directory]::CreateDirectory("$fixtureDir\$folder")
            }
            $windows = @{
                Main = Get-MuMuWindowLaunch $context -ManagerWindow
                Player = Get-MuMuWindowLaunch $context
                Instance = $context.Instance
                StyleBytes = (Get-VerifiedTitleBarStyle).Bytes
                DirectLink = $true
            }
            & $configModule {
                param($Install,$Windows,$Dir)
                Set-MuMuLaunchAppearance $Install $Windows "$Dir\Desktop" "$Dir\Programs" "$Dir\Local"
            } $context.Install $windows $fixtureDir | Out-Null
            $links = [IO.Directory]::GetFiles("$fixtureDir\Desktop",'MuMu*.lnk')
            if ($links.Count -ne 1) { throw 'Expected a single test player shortcut.' }
            $shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut($links[0])
            if ($shortcut.TargetPath -ne $windows.Player.FileName -or
                -not $shortcut.Arguments.StartsWith("-v $index --vm $vmName -stylesheet ")) { throw 'Unexpected shortcut target.' }
            [void](Get-TestIdentity)
            Assert-ManagerIdentity $context
            $deadline = (Get-ClockMs) + 120000
            Start-Process -FilePath $links[0]
            do {
                Wait-UntilNextProbe $deadline 500
                $running = Get-InstanceInfo $context -Deadline $deadline
            } while (-not $running.is_android_started -and (Get-ClockMs) -lt $deadline)
            $started = Get-TestIdentity
            $player = Get-CimInstance Win32_Process -Filter "ProcessId=$([int]$started.pid)" -Property ExecutablePath,CommandLine -OperationTimeoutSec 5
            if (-not $running.is_android_started -or $running.pid -ne $started.pid -or
                $player.ExecutablePath -ne $windows.Player.FileName -or
                -not $player.CommandLine.EndsWith($shortcut.Arguments,[StringComparison]::Ordinal)) {
                throw 'Windows did not start the verified guest using the saved title bar style.'
            }
            Assert-Android12Guest $context
            $report.shortcut_boot = $true
            Write-Step 'Verified an ordinary shortcut launch on the disposable guest'
        }
        if ($KitsuneInstall) { [void](Start-Instance $context) }
    }
    if ($KitsuneInstall) {
        [void](Get-TestIdentity)
        $originalDns = Get-PrivateDnsState
        if ($TestConfiguration -and (Resolve-TargetInstance -Context $context) -ne $context.Instance) { throw 'Auto-selection did not choose our running test instance.' }
        # Pin the checked selection across interactive confirmations, even if
        # another guest starts while the user is responding to a dialog.
        # Keep Windows campaign filtering off the real shared profile. The
        # fixture lives under the owned guest and is removed with it.
        $profileRoot = Join-Path $instancePath $testName
        $fixture = Join-Path $profileRoot "Netease\$prefix\data\startupImage\imageManager.json"
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($fixture))
        $beforeCampaign = '{"info":[{"campaignId":"test","display":true,"other":123}]}'
        [IO.File]::WriteAllText($fixture,$beforeCampaign)
        $targetArgs = @('--install-root', $context.Install.install_root, '--edition', $Edition, '--instance', $context.Instance, '--boots', $Boots)
        $savedAppData = $env:APPDATA
        try {
            $env:APPDATA = $profileRoot
            $watch = [Diagnostics.Stopwatch]::StartNew()
            if ($DownloadInstall) {
                $report.launcher = 'GetKitsune.cmd'
                & (Join-Path $repoRoot 'GetKitsune.cmd') @targetArgs
            } else {
                $report.launcher = 'Kitsune.bat install'
                & (Join-Path $repoRoot 'Kitsune.bat') install @targetArgs
            }
            $code = $LASTEXITCODE
            $report.install_seconds = [math]::Round($watch.Elapsed.TotalSeconds, 3)
            $report.install_exit = $code
            if ($code -ne 0) { throw "$($report.launcher) failed on disposable instance $index with exit $code." }
            $qualified = Get-TestIdentity
            $player = Get-CimInstance -ClassName Win32_Process -Filter "ProcessId=$([int]$qualified.pid)" -Property ExecutablePath,CommandLine -OperationTimeoutSec 5
            $expectedPlayer = Join-Path $context.Install.install_root 'nx_device\12.0\shell\MuMuNxDevice.exe'
            if ([IO.File]::Exists($expectedPlayer)) {
                if (-not $player.ExecutablePath -or [IO.Path]::GetFullPath($player.ExecutablePath) -ne $expectedPlayer -or
                    $player.CommandLine -notmatch '(?:^|\s)-stylesheet\s+.+\.qss"?(?:\s|$)') {
                    throw 'The final boot did not launch the expected player with its title bar stylesheet.'
                }
                $report.styled_title_bar = $true
            }
            # A direct player launch can refresh the disposable profile with
            # real campaigns before the patch. Compare all fields to the file
            # actually backed up and require every enabled campaign to change.
            $previous = [IO.File]::ReadAllText("$fixture.bak") | ConvertFrom-Json
            $campaigns = [IO.File]::ReadAllText($fixture) | ConvertFrom-Json
            if (-not $previous.info.Count -or -not @($previous.info | Where-Object { $_.display -eq $true }).Count -or
                -not [IO.FileInfo]::new($fixture).IsReadOnly) { throw 'Missing or invalid original startup campaign data.' }
            foreach ($item in $previous.info) { $item.display = $false }
            if (($previous | ConvertTo-Json -Compress -Depth 50) -cne ($campaigns | ConvertTo-Json -Compress -Depth 50)) {
                throw 'The Windows ad cache did not match its backup with just the display flags turned off.'
            }
            $report.campaigns_checked = $previous.info.Count
            $report.privacy = Test-PrivacyState
            [void](Invoke-ColdBoot $context)
            Assert-Android12Guest $context
            $afterBoot = Test-PrivacyState
            if (($afterBoot | ConvertTo-Json -Compress) -cne ($report.privacy | ConvertTo-Json -Compress)) {
                throw 'Privacy settings did not survive an additional cold boot.'
            }
            $report.privacy_survived_boot = $true
            Write-Step 'Verified ad and privacy settings after another cold boot'
            if ($RepeatPrivacy) {
                [void](Get-TestIdentity)
                & (Join-Path $repoRoot 'Kitsune.bat') debloat @targetArgs
                if ($LASTEXITCODE -ne 0) { throw 'Repeat privacy action failed.' }
                $repeated = Test-PrivacyState
                if (($repeated | ConvertTo-Json -Compress) -cne ($report.privacy | ConvertTo-Json -Compress)) {
                    throw 'A second privacy run changed the protected state.'
                }
                $report.privacy_repeat = $true
            }
        } finally {
            $env:APPDATA = $savedAppData
            [void](Get-TestIdentity)
            if ([IO.File]::Exists($fixture) -and -not ([IO.File]::GetAttributes($fixture) -band [IO.FileAttributes]::ReparsePoint)) {
                [IO.FileInfo]::new($fixture).IsReadOnly = $false
            }
        }
    }
} finally {
    if ($ownedCreation -and (Test-Path -LiteralPath $instancePath -PathType Container)) {
        [void](Get-TestIdentity)
        Stop-Instance -Context $context
        [void](Get-TestIdentity)
        Write-Step "Deleting disposable instance $index ($testName)"
        [void](Invoke-Manager -Context $context -Arguments @('delete', '-v', $context.Instance, '--version', '12') -TimeoutSeconds 180 -ShowOutput)
        if (Test-Path -LiteralPath $instancePath) { throw "MuMu did not remove disposable instance $index." }
    }
    $after = @(Get-ChildItem -LiteralPath $vmsPath -Directory | Select-Object -ExpandProperty Name | Sort-Object)
    $report.cleaned_up = (-not (Test-Path -LiteralPath $instancePath))
    $report.remaining_directories = $after
    $report.total_seconds = [math]::Round($timerTotal.Elapsed.TotalSeconds, 3)
    if ($ReportPath) {
        $reportFile = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ReportPath)
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($reportFile))
        [IO.File]::WriteAllText($reportFile, ($report | ConvertTo-Json -Depth 10), (New-Object Text.UTF8Encoding($false)))
    }
    if (($before -join "`n") -ne ($after -join "`n")) { throw 'The MuMu directory inventory changed after test cleanup.' }
}
Write-Host "Live MuMu boot tests passed ($Boots cold boots); disposable instance deleted."
