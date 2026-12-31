$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$testRoot = Join-Path ([IO.Path]::GetTempPath()) ('mumu-boot-' + [Guid]::NewGuid().ToString('N'))
$script:Assertions = 0

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
    $script:Assertions++
}

$parseErrors = $null
$ast = [Management.Automation.Language.Parser]::ParseFile((Join-Path $repoRoot 'scripts\Kitsune.ps1'), [ref]$null, [ref]$parseErrors)
Assert-True ($parseErrors.Count -eq 0) 'Kitsune.ps1 has parse errors.'
$definitions = [scriptblock]::Create((@($ast.EndBlock.Statements | Where-Object {
    $_ -is [Management.Automation.Language.FunctionDefinitionAst]
} | ForEach-Object { $_.Extent.Text }) -join "`n"))

try {
    $vms = Join-Path $testRoot 'vms'
    foreach ($name in @('MuMuPlayerGlobal-12.0-0', 'MuMuPlayerGlobal-12.0-1', 'MuMuPlayerGlobal-12.0-10', 'MuMuPlayer-12.0-0')) {
        New-Item -ItemType Directory -Path (Join-Path $vms $name) -Force | Out-Null
    }

    & {
        . $definitions
        $context = [pscustomobject]@{
            Install = [pscustomobject]@{ edition = 'global'; install_root = $testRoot; vms_path = $vms }
            Instance = '0'
        }
        $script:ProbeResult = [pscustomobject]@{ ExitCode = 0; TimedOut = $false; Text = "1`r`n" }
        $script:ProbedIndices = @()
        function Invoke-Manager {
            param($Context, $Arguments, $Description, $TimeoutSeconds, [switch]$AllowFailure)
            Assert-True ($Arguments[0] -eq 'sh' -and $Arguments[4] -eq 'getprop sys.boot_completed' -and $TimeoutSeconds -eq 5) 'Boot probe was not the bounded, instance-specific getprop command.'
            $script:ProbedIndices += $Arguments[2]
            return $script:ProbeResult
        }

        $device = [pscustomobject]@{
            ExecutablePath = (Join-Path $testRoot 'nx_device\12.0\shell\MuMuNxDevice.exe')
            CommandLine = ''; ProcessId = 41000; CreationDate = [DateTime]::Now
        }
        $snapshot = [pscustomobject]@{ Devices = @($device); Headless = @() }
        foreach ($arguments in @('-v 0', '-v "0"', '--vmindex 0', '--vmindex="0"', '--vm MuMuPlayerGlobal-12.0-0', '--vm "MuMuPlayerGlobal-12.0-0"', '--vm=MuMuPlayerGlobal-12.0-0')) {
            $device.CommandLine = '"C:\MuMu Player\MuMuNxDevice.exe" ' + $arguments
            $info = @(Get-InstanceInventoryFromDisk -Context $context -ProcessSnapshot $snapshot -Instance '0')[0]
            Assert-True ($info.is_process_started -and $info.pid -eq 41000 -and $info.is_android_started) "Running Android 12 was not recognized: $arguments"
        }

        foreach ($arguments in @('-v 10', '--vm MuMuPlayerGlobal-12.0-10', '--vm MuMuPlayer-12.0-0', '--other MuMuPlayerGlobal-12.0-0', '--vm MuMuPlayerGlobal-12.0-0-extra')) {
            $device.CommandLine = 'MuMuNxDevice.exe ' + $arguments
            $info = @(Get-InstanceInventoryFromDisk -Context $context -ProcessSnapshot $snapshot -Instance '0')[0]
            Assert-True (-not $info.is_process_started -and $info.pid -eq 0) "Unrelated process matched instance 0: $arguments"
        }
        $device.CommandLine = 'MuMuNxDevice.exe --vm MuMuPlayerGlobal-12.0-0'
        $device.ExecutablePath = $testRoot + '-other\MuMuNxDevice.exe'
        $info = @(Get-InstanceInventoryFromDisk -Context $context -ProcessSnapshot $snapshot -Instance '0')[0]
        Assert-True (-not $info.is_process_started) 'A similarly named install outside the selected root was accepted.'

        $snapshot.Devices = @()
        $snapshot.Headless = @([pscustomobject]@{
            CommandLine = 'MuMuVMMHeadless.exe --comment "MuMuPlayerGlobal-12.0-0" --startvm uuid'
            ProcessId = 41001; CreationDate = [DateTime]::Now
        })
        $info = @(Get-InstanceInventoryFromDisk -Context $context -ProcessSnapshot $snapshot -Instance '0')[0]
        Assert-True ($info.is_process_started -and $info.pid -eq 0 -and $info.headless_pid -eq 41001 -and $info.is_android_started) 'A headless guest depended on a frontend PID.'
        $snapshot.Headless[0].CommandLine = 'MuMuVMMHeadless.exe --comment MuMuPlayer-12.0-0'
        $info = @(Get-InstanceInventoryFromDisk -Context $context -ProcessSnapshot $snapshot -Instance '0')[0]
        Assert-True ($info.headless_pid -eq 0) 'A Chinese hypervisor matched a Global instance.'
        $context.Install.edition = 'chinese'
        $info = @(Get-InstanceInventoryFromDisk -Context $context -ProcessSnapshot $snapshot -Instance '0')[0]
        Assert-True ($info.headless_pid -eq 41001 -and $info.is_android_started) 'Chinese instance matching regressed.'
        $context.Install.edition = 'global'

        $snapshot.Headless = @()
        $script:ProbedIndices = @()
        $info = @(Get-InstanceInventoryFromDisk -Context $context -ProcessSnapshot $snapshot -Instance '0')[0]
        Assert-True ($info.is_android_started -and -not $info.is_process_started -and $script:ProbedIndices.Count -eq 1) 'Unavailable Windows process metadata prevented a verified Android boot.'
        $script:ProbedIndices = @()
        [void](Get-InstanceInventoryFromDisk -Context $context -ProcessSnapshot $snapshot)
        Assert-True ($script:ProbedIndices.Count -eq 0) 'Inventory queried stopped or unrelated guests.'

        foreach ($text in @('', '0', 'error code 1', '{"errcode":1}', "1`nerror", 'boot_completed=1')) {
            $script:ProbeResult.Text = $text
            $info = @(Get-InstanceInventoryFromDisk -Context $context -ProcessSnapshot $snapshot -Instance '0')[0]
            Assert-True (-not $info.is_android_started) "Invalid boot output was accepted: $text"
        }
        $script:ProbeResult.Text = '1'
        $script:ProbeResult.ExitCode = 7
        $info = @(Get-InstanceInventoryFromDisk -Context $context -ProcessSnapshot $snapshot -Instance '0')[0]
        Assert-True (-not $info.is_android_started -and $info.boot_probe_exit_code -eq 7) 'A failed shell command was accepted as boot success.'
        $script:ProbeResult.ExitCode = 0
        $script:ProbeResult.TimedOut = $true
        $info = @(Get-InstanceInventoryFromDisk -Context $context -ProcessSnapshot $snapshot -Instance '0')[0]
        Assert-True (-not $info.is_android_started -and $info.boot_probe_timed_out) 'A timed-out shell command was accepted as boot success.'
    }

    & {
        . $definitions
        $context = [pscustomobject]@{ Instance = '0' }
        $script:Polls = 0
        $script:Launches = 0
        $script:Ready = $false
        $script:NeverReady = $false
        function Invoke-Manager {
            param($Context, $Arguments, $Description, [switch]$AllowFailure, [switch]$ShowOutput)
            Assert-True (($Arguments -join ' ') -eq 'control -v 0 launch') 'Startup issued an unexpected command.'
            $script:Launches++
            [pscustomobject]@{ ExitCode = 0; Text = '{"errcode":0}' }
        }
        function Get-InstanceInfo {
            param($Context)
            $script:Polls++
            [pscustomobject]@{
                is_process_started = $false; is_android_started = ($script:Ready -or ($script:Polls -gt 1 -and -not $script:NeverReady))
                player_state = 'start_finished'; launch_err_code = 0; launch_err_msg = ''
                pid = 0; headless_pid = 0; boot_probe_exit_code = 124; boot_probe_timed_out = $true; boot_probe_output = 'probe diagnostic'
            }
        }
        function Stop-Instance { throw 'A healthy guest was unnecessarily stopped.' }

        $info = Start-Instance -Context $context -TimeoutSeconds 1 -MaxAttempts 1
        Assert-True ($info.is_android_started -and $script:Launches -eq 1 -and $script:Polls -eq 2) 'Startup restarted or rejected Android after boot without a frontend PID.'
        $script:Polls = 0
        $script:Ready = $true
        [void](Start-Instance -Context $context)
        Assert-True ($script:Launches -eq 1 -and $script:Polls -eq 1) 'An already booted guest was relaunched.'

        $script:Ready = $false
        $script:NeverReady = $true
        $message = ''
        try { Start-Instance -Context $context -TimeoutSeconds 1 -MaxAttempts 1 | Out-Null } catch { $message = $_.Exception.Message }
        Assert-True ($message -match 'boot_probe_exit=124' -and $message -match 'boot_probe_timed_out=True' -and $message -match 'probe diagnostic') 'Boot failure hid the shell probe diagnostics or accepted manager state alone.'
    }
    & {
        . $definitions
        $ctx = [pscustomobject]@{
            Install = [pscustomobject]@{ edition='global'; install_root=$testRoot; vms_path=$vms }
            Instance = '0'
        }
        $script:Probes = $script:Snapshots = 0
        function Get-MuMuProcessSnapshot {
            $script:Snapshots++
            [pscustomobject]@{ Devices=@(); Headless=@() }
        }
        function Invoke-Manager {
            param($Context,$Arguments)
            $script:Probes++
            [pscustomobject]@{ ExitCode=0; Text='1'; ErrorText=if ($script:Probes -eq 1) { 'warning' } else { '' } }
        }
        Assert-True (-not (Get-InstanceInfo $ctx).is_android_started) 'Mixed stderr/stdout boot response accepted.'
        Assert-True (Get-InstanceInfo $ctx).is_android_started 'A fresh valid probe was ignored.'
        Assert-True ($script:Snapshots -eq 2 -and $script:Probes -eq 2) 'A stale process snapshot or probe was reused.'
        $configs = "$vms\MuMuPlayerGlobal-12.0-0\configs"
        [void][IO.Directory]::CreateDirectory($configs)
        [IO.File]::WriteAllText("$configs\extra_config.json",'{"series":"15.0"}')
        $rejected = $false
        try { Get-InstanceInfo $ctx | Out-Null } catch { $rejected = $_.Exception.Message -match 'disagree' }
        Assert-True ($rejected -and $script:Probes -eq 2) 'Changed guest identity was ignored during polling.'
        $script:Guest = [pscustomobject]@{ ExitCode=1; Text='31'; TimedOut=$false }
        function Invoke-ManagerShell { $script:Guest }
        foreach ($sample in @(@(1,'31'), @(0,'35'), @(0,"31`n32"))) {
            $script:Guest.ExitCode, $script:Guest.Text = $sample
            $rejected = $false
            try { Assert-Android12Guest $ctx } catch { $rejected = $true }
            Assert-True $rejected 'Failed or unsupported guest SDK was accepted.'
        }
        $script:Guest.ExitCode = 0
        $script:Guest.Text = '32'
        Assert-Android12Guest $ctx
        $failed = $false
        try { Convert-ManagerJson ([pscustomobject]@{ExitCode=0; Text='{"errcode":-9}'}) 'test' } catch { $failed=$true }
        Assert-True $failed 'A manager error was accepted as valid JSON success.'
    }

    & {
        . $definitions
        $install = [pscustomobject]@{ edition='chinese'; install_root=$testRoot; vms_path=$vms }
        $ctx = [pscustomobject]@{ Install=$install; Instance='0' }
        $configs = "$vms\MuMuPlayer-12.0-0\configs"
        [void][IO.Directory]::CreateDirectory($configs)
        $extra = "$configs\extra_config.json"
        [IO.File]::WriteAllText($extra,'{"series":"12.0","createTime":1721180910349678}')
        function Invoke-Manager {
            param($Context,$Arguments)
            if (($Arguments -join ' ') -cne 'info -v 0') { throw 'Unexpected identity query.' }
            [pscustomobject]@{ ExitCode=0; Text=($response | ConvertTo-Json -Compress) }
        }

        # Issue #8: MuMuManager's documented info response omits android_version.
        $legacy = @{ index='0'; created_timestamp=1721180910349678L; error_code=0
                     is_process_started=$true; is_android_started=$false }
        foreach ($version in @(@{}, @{android_version='12'}, @{android_version='12.0'})) {
            $response = $legacy + $version
            Assert-ManagerIdentity $ctx
            $state = Get-ManagerRuntime $ctx
            Assert-True ($state.is_process_started -and -not $state.is_android_started) 'Lost valid Manager state during identity verification.'
        }
        foreach ($change in @(@{index='1'}, @{created_timestamp=1721180910349679L}, @{created_timestamp=$null},
                              @{android_version='15.0'}, @{android_version=$null}, @{android_version=''},
                              @{is_android_started='false'})) {
            $response = $legacy.Clone()
            foreach ($key in $change.Keys) { $response[$key] = $change[$key] }
            $rejected = $false
            try { Assert-ManagerIdentity $ctx } catch { $rejected = $_.Exception.Message -match 'Refusing' }
            Assert-True $rejected "Accepted contradictory or incomplete Manager state: $($change | ConvertTo-Json -Compress)"
        }
        $response = $legacy
        [IO.File]::WriteAllText($extra,'{"series":"12.0"}')
        $unverified = [pscustomobject]@{ Install=$install; Instance='0' }
        $rejected = $false
        try { Assert-ManagerIdentity $unverified } catch { $rejected = $_.Exception.Message -match 'Refusing' }
        Assert-True $rejected 'Accepted a missing Manager version without a verified creation timestamp.'
    }

    & {
        . $definitions
        $script:Time = 0
        $script:Stops = 0
        $script:Poll = 0
        function Get-ClockMs { $script:Time }
        function Start-Sleep { param($Milliseconds) $script:Time += $Milliseconds }
        function Get-InstanceInfo {
            $script:Poll++
            [pscustomobject]@{ is_android_started=($script:Poll -eq 3); is_process_started=$false; boot_probe_timed_out=($script:Poll -eq 1) }
        }
        function Get-ManagerRuntime { [pscustomobject]@{ is_process_started=$false; is_android_started=$false } }
        function Invoke-Manager {
            param($Context,$Arguments,$Deadline)
            Assert-True ($Arguments[-1] -eq 'shutdown' -and $Deadline -eq 90000) 'Shutdown missed the outer deadline.'
            $script:Stops++
        }
        Stop-Instance ([pscustomobject]@{ Instance='1' })
        Assert-True ($script:Stops -eq 1 -and $script:Time -ge 8500) 'Transient stop or timeout bypassed the shutdown stability window.'
    }
    & {
        . $definitions
        $folder = [IO.Directory]::CreateDirectory("$testRoot\nx_device\12.0\shell")
        [IO.File]::WriteAllText("$($folder.FullName)\adb.exe",'fixture')
        $ctx = [pscustomobject]@{ Install=[pscustomobject]@{install_root=$testRoot}; Instance='0' }
        $script:BootId = [guid]::NewGuid().ToString()
        $script:AdbId = 'wrong'
        $script:Invocations = 0
        function Get-ManagerRuntime { [pscustomobject]@{adb_host_ip='127.0.0.1'; adb_port=16000} }
        function Invoke-ManagerShell { [pscustomobject]@{ ExitCode=0; Text=$script:BootId } }
        function Invoke-NativeCommand {
            param($FilePath,$Arguments)
            if ($Arguments[0] -ne '-s' -or $Arguments[1] -ne '127.0.0.1:16000') { throw 'ADB used an unselected target.' }
            if ($Arguments[-1] -ne 'cat /proc/sys/kernel/random/boot_id') { $script:Invocations++ }
            [pscustomobject]@{ ExitCode=0; Text=$script:AdbId }
        }
        Assert-True (-not (Test-ExistingAdbTransport $ctx)) 'A different guest on a reused ADB port was accepted.'
        $script:AdbId = $script:BootId
        Assert-True (Test-ExistingAdbTransport $ctx) 'Matching boot identity rejected.'
        $script:AdbId = 'changed'
        $refused = $false
        try { Invoke-Manager $ctx @('adb','-v','0','-c','shell id -u') | Out-Null } catch { $refused = $true }
        Assert-True ($refused -and $script:Invocations -eq 0) 'A stale connection was used after another boot.'

        # Manager re-splits a nested push command at spaces on some builds.
        # Exercise a real file and the full upload, including both hash checks.
        $ctx.AdbTransport = $null
        $script:AdbId = $script:BootId
        $script:RemoteSanitizer = '/data/local/tmp/mumu-magisk-path-test.sh'
        $script:Options = @{GuestScript="$testRoot\A & B [$([char]0x4E2D)]\helper.sh"}
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($script:Options.GuestScript))
        [IO.File]::WriteAllText($script:Options.GuestScript,'test upload')
        $script:Sha = (Get-FileHash -LiteralPath $script:Options.GuestScript).Hash.ToLowerInvariant()
        function Wait-ForManagerAdb { }
        function Invoke-ManagerShell {
            param($Context,$Command)
            if ($Command -like 'if test*') { return @{Text='ABSENT'} }
            if ($Command -like 'sha256sum*') { return @{Text="$script:Sha  $script:RemoteSanitizer"} }
            if ($Command -like '*chmod 700*') { return @{Text='READY'} }
            if ($Command -eq 'cat /proc/sys/kernel/random/boot_id') { return @{ExitCode=0; Text=$script:BootId} }
            throw "Unexpected command: $Command"
        }
        function Invoke-NativeCommand {
            param($FilePath,$Arguments)
            if ($FilePath -ne "$($folder.FullName)\adb.exe" -or $Arguments[0] -ne '-s' -or
                $Arguments[1] -ne '127.0.0.1:16000') { throw 'Complex path passed through Manager or used the wrong ADB target.' }
            if ($Arguments[2] -eq 'push') {
                Assert-True ($Arguments.Count -eq 5 -and $Arguments[3] -ceq $script:Options.GuestScript -and
                    $Arguments[4] -ceq $script:RemoteSanitizer) 'Push did not preserve source and destination arguments.'
                $script:Invocations++
            }
            return @{ExitCode=0; Text=$script:AdbId}
        }
        Assert-True ((Push-Sanitizer $ctx) -ceq $script:Sha -and $script:Invocations -eq 1) 'Upload did not complete in one verified push.'
    }
    & {
        . $definitions
        $script:RepositoryRoot = "$testRoot\Launcher & [style]"
        $script:TitleBarStyle = "$script:RepositoryRoot\scripts\mumu-titlebar.qss"
        $ctx = [pscustomobject]@{
            Install = [pscustomobject]@{ edition='global'; install_root=$testRoot; vms_path=$vms }
            Manager = "$testRoot\nx_main\MuMuManager.exe"
            Instance = '10'
        }
        $device = "$testRoot\nx_device\12.0\shell\MuMuNxDevice.exe"
        $main = "$testRoot\nx_main\MuMuNxMain.exe"
        foreach ($path in $device,$main,$ctx.Manager,$script:TitleBarStyle) {
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
        }
        foreach ($exe in $device,$main,$ctx.Manager) { [IO.File]::WriteAllText($exe,'fixture') }
        [IO.File]::Copy("$repoRoot\scripts\mumu-titlebar.qss",$script:TitleBarStyle)
        $script:WindowSigner = 'MuMu'
        $script:WindowStatus = 'Valid'
        function Get-AuthenticodeSignature {
            param($LiteralPath)
            if ($LiteralPath -eq $ctx.Manager) { return @{Status='Valid'; SignerCertificate=@{Subject='MuMu'}} }
            return @{Status=$script:WindowStatus; SignerCertificate=@{Subject=$script:WindowSigner}}
        }
        $launch = Get-MuMuWindowLaunch $ctx
        Assert-True ($launch.FileName -eq $device -and -not $launch.UseShellExecute -and
            $launch.Arguments -ceq ('-v 10 --vm MuMuPlayerGlobal-12.0-10 -stylesheet "'+$script:TitleBarStyle+'"')) 'Styled player lost the validated instance or the quoted style path.'
        $managerLaunch = Get-MuMuWindowLaunch $ctx -ManagerWindow
        Assert-True ($managerLaunch.FileName -eq $main -and $managerLaunch.Arguments -ceq ('-stylesheet "'+$script:TitleBarStyle+'"')) 'Manager launch unexpectedly included player actions.'
        $script:LaunchCount = 0
        $script:Options = @{ Action='play' }
        function Start-MuMuWindow { $script:LaunchCount++ }
        function Get-InstanceInfo { @{is_process_started=($script:LaunchCount -gt 0);is_android_started=($script:LaunchCount -gt 0)} }
        function Get-ManagerRuntime { @{is_process_started=$false; is_android_started=$false} }
        function Invoke-Manager { throw 'Unexpected manager launch.' }
        function Stop-Instance { throw 'Play must never restart a guest.' }
        function Assert-ManagerIdentity { if ($script:Replaced) { throw 'Guest replaced' } }
        $script:Replaced = $true
        $blocked = $false
        try { [void](Start-Instance $ctx -StyleTitleBar -MaxAttempts 1) } catch { $blocked = $_.Exception.Message -eq 'Guest replaced' }
        Assert-True ($blocked -and $script:LaunchCount -eq 0) 'A replaced guest was launched.'
        $script:Replaced = $false
        [void](Start-Instance $ctx -StyleTitleBar -MaxAttempts 1)
        [void](Start-Instance $ctx -StyleTitleBar -MaxAttempts 1)
        Assert-True ($script:LaunchCount -eq 1) 'A running guest was restarted to change the title bar.'
        foreach ($problem in 'publisher','signature','style') {
            $script:WindowSigner = if ($problem -eq 'publisher') { 'Other' } else { 'MuMu' }
            $script:WindowStatus = if ($problem -eq 'signature') { 'HashMismatch' } else { 'Valid' }
            if ($problem -eq 'style') { [IO.File]::AppendAllText($script:TitleBarStyle,'changed') }
            $blocked = $false
            try { [void](Get-MuMuWindowLaunch $ctx) } catch { $blocked = $true }
            Assert-True $blocked "Invalid $problem was accepted for a styled launch."
        }
    }
    & {
        . $definitions
        function Invoke-ColdBoot { param($Context,[switch]$StyleTitleBar) $script:BootStyles += $StyleTitleBar.IsPresent }
        function Assert-Android12Guest { }
        function Push-Sanitizer { }
        function Assert-QualifiedBoot { $script:Verified++ }
        foreach ($action in 'install','finalize','debloat','qualify') {
            foreach ($skip in $false,$true) {
                $script:Options = @{ Action=$action; NoDebloat=$skip; Boots=2 }
                $script:BootStyles = @()
                $script:Verified = 0
                Invoke-QualificationBoots ([pscustomobject]@{Instance='10'})
                $expected = -not $skip -and $action -ne 'qualify'
                Assert-True ($script:Verified -eq 2 -and $script:BootStyles.Count -eq 2 -and
                    -not $script:BootStyles[0] -and $script:BootStyles[1] -eq $expected) "Incorrect styled boot or qualification count for $action, skip=$skip."
            }
        }
    }
    & {
        . $definitions
        $ctx = [pscustomobject]@{ Instance='' }
        $one = [pscustomobject]@{index='1';name='first';android_version='12.0';started=2;last_launch_timestamp=10;is_process_started=$true}
        $two = [pscustomobject]@{index='2';name='second';android_version='12.0';started=1;last_launch_timestamp=20;is_process_started=$true}
        $script:Candidates = @($two,$one)
        $script:LogIndex = $null
        $script:Prompts = 0
        function Get-AllInstanceInfo { $script:Candidates }
        function Get-LastLaunchedInstanceFromLogs { $script:LogIndex }
        function Read-Host { $script:Prompts++; return '2' }
        Assert-True ((Resolve-TargetInstance $ctx) -ceq '1') 'Latest running guest lost to a newer timestamp.'
        $one.is_process_started = $false
        $two.is_process_started = $false
        Assert-True ((Resolve-TargetInstance $ctx) -ceq '2') 'Last launched guest was ignored.'
        $two.last_launch_timestamp = 10
        $script:LogIndex = '1'
        Assert-True ((Resolve-TargetInstance $ctx) -ceq '1') 'Launch logs did not resolve tied timestamps.'
        $script:LogIndex = $null
        Assert-True ((Resolve-TargetInstance $ctx) -ceq '2' -and $script:Prompts -eq 1) 'Ambiguous history did not ask for a guest.'
        $script:Candidates = @($one)
        $one.last_launch_timestamp = 0
        Assert-True ((Resolve-TargetInstance $ctx) -ceq '1' -and $script:Prompts -eq 1) 'Single eligible guest required an unnecessary prompt.'
    }
    & {
        . $definitions
        $script:Reads = 0
        $script:Elapsed = 0
        $script:AlwaysClosed = $false
        function Get-ClockMs { $script:Elapsed }
        function Start-Sleep { param($Milliseconds) $script:Elapsed += $Milliseconds }
        function Invoke-Manager {
            param($Context,$Arguments,$Deadline,$TimeoutSeconds,[switch]$AllowFailure)
            if (($Arguments -join ' ') -ne 'adb -v 3 -c shell id -u' -or -not $AllowFailure -or $Deadline -ne 15000 -or $TimeoutSeconds -gt 5) {
                throw 'Unexpected identity command or deadline.'
            }
            $script:Reads++
            if ($script:Reads -gt 35) { throw 'Unbounded retries.' }
            if ($script:AlwaysClosed -or $script:Reads -eq 1) {
                return [pscustomobject]@{ExitCode=1;Text='2000';ErrorText='error: closed'}
            }
            [pscustomobject]@{ExitCode=0;Text='2000';ErrorText=''}
        }
        $ctx = [pscustomobject]@{Instance='3'}
        Assert-True ((Get-AdbIdentity $ctx) -ceq '2000' -and $script:Reads -eq 2) 'A dropped first Shell connection was accepted or not retried.'
        $script:Elapsed = 0
        $script:AlwaysClosed = $true
        $message = ''
        try { Get-AdbIdentity $ctx | Out-Null } catch { $message = $_.Exception.Message }
        Assert-True ($message -match 'error: closed' -and $script:Elapsed -eq 15000) 'Persistent transport failure did not stop with the original diagnostic.'
    }
    Write-Host "Boot regression tests passed ($script:Assertions assertions)."
} finally {
    $resolved = [IO.Path]::GetFullPath($testRoot)
    $tempPrefix = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\') + '\'
    if (-not $resolved.StartsWith($tempPrefix, [StringComparison]::OrdinalIgnoreCase) -or
        (Split-Path -Leaf $resolved) -notmatch '^mumu-boot-[a-f0-9]{32}$') { throw 'Unsafe test cleanup path.' }
    if (Test-Path -LiteralPath $resolved) { Remove-Item -LiteralPath $resolved -Recurse -Force }
}
