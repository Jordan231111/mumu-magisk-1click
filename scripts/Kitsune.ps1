$ErrorActionPreference = 'Stop'

$script:Options = @{
    Action      = 'Help'
    Edition     = 'auto'
    Instance    = $null
    InstallRoot = $null
    ApkPath     = $null
    GuestScript = $null
    Boots       = 1
    NoDebloat   = $false
    AllPlayerWindows = $false
}

$script:ExpectedApkSha256 = 'fac319d2de262fcfff1684e13e1a5c61c486d2a773a7a8ffcfdbfe6f763a7fd4'
$script:ExpectedVersionCode = '31000'
$script:ExpectedVersionName = '31.0-kitsune'
$script:PackageName = 'io.github.huskydg.magisk'
$script:RemoteSanitizer = '/data/local/tmp/mumu-magisk-' + [guid]::NewGuid().ToString('N') + '.sh'
$script:ScriptDirectory = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:RepositoryRoot = Split-Path -Parent $script:ScriptDirectory
$script:ConfigHelper = Join-Path $script:ScriptDirectory 'MuMuConfig.ps1'
$script:DefaultApk = Join-Path $script:RepositoryRoot 'Tools\app-release.apk'
$script:DefaultGuestScript = Join-Path $script:ScriptDirectory 'mumu-guest-sanitize.sh'
$script:TitleBarStyle = Join-Path $script:ScriptDirectory 'mumu-titlebar.qss'

function Read-Arguments {
    $seen = @{}
    $help = $false
    for ($i = 0; $i -lt $args.Count; $i++) {
        $argument = [string]$args[$i]
        $option = ([string]$args[$i]).TrimStart('-').ToLowerInvariant()
        if (-not ([string]$args[$i]).StartsWith('-')) { $option = 'action' }
        if ($seen[$option]) { throw "Duplicate argument: $option" }
        $seen[$option] = $true
        if ($option -in @('edition','install-root','registry-root','user-data-root','classes-root','output','metadata','instance','boots','apk','guest-script') -and
            ($i + 1 -ge $args.Count -or [string]::IsNullOrWhiteSpace([string]$args[$i + 1]) -or [string]$args[$i + 1] -match '^-')) {
            throw "Missing value for --$option."
        }
        switch -Regex ($argument) {
            '^-{1,2}action$' {
                if ($i + 1 -ge $args.Count) { throw 'Missing value for action.' }
                $i++
                $script:Options.Action = [string]$args[$i]
                continue
            }
            '^-{1,2}edition$' {
                if ($i + 1 -ge $args.Count) { throw 'Missing value for edition.' }
                $i++
                $script:Options.Edition = ([string]$args[$i]).ToLowerInvariant()
                continue
            }
            '^-{1,2}instance$' {
                if ($i + 1 -ge $args.Count) { throw 'Missing value for instance.' }
                $i++
                $script:Options.Instance = [string]$args[$i]
                continue
            }
            '^-{1,2}install-root$' {
                if ($i + 1 -ge $args.Count) { throw 'Missing value for install-root.' }
                $i++
                $script:Options.InstallRoot = [string]$args[$i]
                continue
            }
            '^-{1,2}apk$' {
                if ($i + 1 -ge $args.Count) { throw 'Missing value for apk.' }
                $i++
                $script:Options.ApkPath = [string]$args[$i]
                continue
            }
            '^-{1,2}guest-script$' {
                if ($i + 1 -ge $args.Count) { throw 'Missing value for guest-script.' }
                $i++
                $script:Options.GuestScript = [string]$args[$i]
                continue
            }
            '^-{1,2}boots$' {
                if ($i + 1 -ge $args.Count) { throw 'Missing value for boots.' }
                $i++
                if ([string]$args[$i] -notmatch '\A[1-5]\z') { throw '--boots must be between 1 and 5.' }
                $script:Options.Boots = [int]$args[$i]
                continue
            }
            '^-{1,2}no-debloat$' {
                $script:Options.NoDebloat = $true
                continue
            }
            '^-{1,2}help$' {
                $help = $true
                continue
            }
            default {
                if ($argument.StartsWith('-')) { throw "Unknown argument: $argument" }
                $script:Options.Action = $argument
            }
        }
    }

    if ($help) { $script:Options.Action = 'Help' }
    $script:Options.Action = ([string]$script:Options.Action).ToLowerInvariant()
    if ($script:Options.NoDebloat -and $script:Options.Action -notin @('install','finalize','help')) {
        throw '--no-debloat applies only to install or finalize.'
    }
    if ($script:Options.Action -in @('manager','restore-ui') -and $seen.instance) { throw 'This action applies to the selected MuMu edition.' }
    switch ($script:Options.Edition) {
        'g' { $script:Options.Edition = 'global' }
        'cn' { $script:Options.Edition = 'chinese' }
    }
    if (@('auto', 'global', 'chinese') -notcontains $script:Options.Edition) {
        throw "Invalid edition '$($script:Options.Edition)'. Use auto, global, or chinese."
    }
    if (-not [string]::IsNullOrWhiteSpace([string]$script:Options.Instance) -and
        ([string]$script:Options.Instance -notmatch '\A(?:0|[1-9][0-9]{0,9})\z' -or [long]$script:Options.Instance -gt [int]::MaxValue)) {
        throw '--instance must be a numeric MuMu instance index.'
    }
    if ($script:Options.Boots -lt 1 -or $script:Options.Boots -gt 5) {
        throw '--boots must be between 1 and 5.'
    }
    if (-not $script:Options.ApkPath) { $script:Options.ApkPath = $script:DefaultApk }
    if (-not $script:Options.GuestScript) { $script:Options.GuestScript = $script:DefaultGuestScript }
    if ($script:Options.Action -notin @('help','play','manager','restore-ui') -and -not [IO.File]::Exists($script:Options.GuestScript)) {
        throw "Missing guest script: $($script:Options.GuestScript)"
    }
}

function Write-Step {
    param([string]$Message)
    Write-Host "[MuMu/Kitsune] $Message"
}

function Test-IsAdministrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Assert-Administrator {
    if (-not (Test-IsAdministrator)) {
        throw 'Administrator rights are required. Run Kitsune.bat so Windows can show the normal UAC prompt.'
    }
}

function ConvertTo-WindowsProcessArgument {
    param([AllowEmptyString()][string]$Value)

    if ($null -eq $Value -or $Value.Length -eq 0) { return '""' }
    if ($Value -notmatch '[\s"]') { return $Value }

    # Follow CommandLineToArgvW/C-runtime quoting rules: escape quotes and
    # double any backslashes immediately before a quote or the closing quote.
    $escaped = [regex]::Replace($Value, '(\\*)"', '$1$1\"')
    $escaped = [regex]::Replace($escaped, '(\\+)$', '$1$1')
    return '"' + $escaped + '"'
}

function Get-ClockMs {
    return [long]([Diagnostics.Stopwatch]::GetTimestamp() * 1000.0 / [Diagnostics.Stopwatch]::Frequency)
}

function Wait-UntilNextProbe {
    param([long]$Deadline, [int]$Milliseconds)
    $remaining = $Deadline - (Get-ClockMs)
    if ($remaining -gt 0) { Start-Sleep -Milliseconds ([int][Math]::Min($remaining, [long]$Milliseconds)) }
}

function Stop-NativeProcessTree {
    param([Diagnostics.Process]$Process)
    if ($Process.HasExited) { return }
    # Do not enumerate and kill arbitrary descendants of a stale PID. The
    # PowerShell 7 runtime has native tree support. On 5.1 only reap verified
    # children created after this still-live command, never a player or VM.
    try {
        if ($PSVersionTable.PSVersion.Major -ge 7 -and $Process.ProcessName -ne 'MuMuManager') {
            $Process.Kill($true)
            return
        }
        $start = $Process.StartTime
        $children = Get-CimInstance Win32_Process -Filter "ParentProcessId=$($Process.Id)" -Property ProcessId,CreationDate,Name,CommandLine -OperationTimeoutSec 1 -ErrorAction Stop
        foreach ($child in $children) {
            if ($Process.HasExited -or -not $child.CreationDate -or $child.CreationDate -lt $start -or
                $child.Name -match '^(MuMuNxDevice|MuMuVMMHeadless|MuMuNxMain)\.exe$' -or
                ($child.Name -eq 'adb.exe' -and (-not $child.CommandLine -or $child.CommandLine -match '\bfork-server\b'))) { continue }
            $handle = Get-Process -Id $child.ProcessId -ErrorAction SilentlyContinue
            if (-not $handle) { continue }
            try {
                if ([math]::Abs(($handle.StartTime - $child.CreationDate).TotalMilliseconds) -lt 1) { $handle.Kill() }
            } finally { $handle.Dispose() }
        }
    } catch { Write-Verbose "Child cleanup unavailable: $_" }
    if (-not $Process.HasExited) { $Process.Kill() }
}

function Invoke-NativeCommand {
    param(
        [Parameter(Mandatory = $true)][string]$FilePath,
        [Parameter(Mandatory = $true)][string[]]$Arguments,
        [string]$Description = $FilePath,
        [ValidateRange(1,600)][int]$TimeoutSeconds = 45,
        [long]$Deadline,
        [switch]$AllowFailure,
        [switch]$ShowOutput
    )
    if (-not [IO.File]::Exists($FilePath)) { throw "Executable was not found: $FilePath" }
    $end = (Get-ClockMs) + $TimeoutSeconds * 1000
    if ($Deadline -and $Deadline -lt $end) { $end = $Deadline }
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = $FilePath
    $start.Arguments = @(foreach ($value in $Arguments) { ConvertTo-WindowsProcessArgument $value }) -join ' '
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardOutput = $start.RedirectStandardError = $true
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $start
    $started = $false
    $timedOut = $true
    $stdout = $stderr = ''
    $code = 124
    try {
        if ((Get-ClockMs) -lt $end) {
            $started = $process.Start()
            if (-not $started) { throw "$Description did not start." }
            $outTask = $process.StandardOutput.ReadToEndAsync()
            $errTask = $process.StandardError.ReadToEndAsync()
            $remaining = [int][Math]::Max(0L, $end - (Get-ClockMs))
            if ($process.WaitForExit($remaining)) {
                $remaining = [int][Math]::Max(0L, $end - (Get-ClockMs))
                if ([Threading.Tasks.Task]::WaitAll([Threading.Tasks.Task[]]@($outTask,$errTask),$remaining)) {
                    $timedOut = $false
                    $code = $process.ExitCode
                }
            }
            if ($outTask.IsCompleted -and -not $outTask.IsFaulted) { $stdout = $outTask.Result.TrimEnd([char[]]@(13,10)) }
            if ($errTask.IsCompleted -and -not $errTask.IsFaulted) { $stderr = $errTask.Result.TrimEnd([char[]]@(13,10)) }
        }
    } finally {
        try {
            if ($started -and -not $process.HasExited) { Stop-NativeProcessTree $process }
        } finally { $process.Dispose() }
    }
    $lines = @()
    if ($stdout.Length) { $lines = [regex]::Split($stdout,'\r?\n') }
    if ($ShowOutput) {
        if ($stdout) { Write-Host $stdout }
        if ($stderr) { [Console]::Error.WriteLine($stderr) }
    }
    if (-not $AllowFailure) {
        if ($timedOut) { throw "$Description timed out within the $TimeoutSeconds second command limit or operation deadline." }
        if ($code -ne 0) { throw "$Description failed (exit $code). $stdout $stderr" }
    }
    return [pscustomobject]@{ ExitCode=$code; Output=$lines; Text=$stdout.Trim(); ErrorText=$stderr.Trim(); TimedOut=$timedOut }
}

function Test-CommandSuccess {
    param($Result)
    return ($null -ne $Result -and $Result.ExitCode -is [int] -and $Result.ExitCode -eq 0 -and -not $Result.TimedOut)
}

function Get-WindowsPowerShellPath {
    $path = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return 'powershell.exe' }
    return $path
}

function Invoke-ConfigHelper {
    param([string]$Action,$Install,$Windows)
    if (-not [IO.File]::Exists($script:ConfigHelper)) { throw "Required helper is missing: $script:ConfigHelper" }
    # Isolate the standalone CLI's functions and option state. No helper
    # subprocess, console encoding conversion or second registry scan.
    $helper = New-Module -ArgumentList $script:ConfigHelper -ScriptBlock {
        param($Path)
        . $Path
        $script:Options.NoKill = $true
        $script:Options.Json = $true
    }
    & $helper {
        param($Action,$Edition,$Root,$Install,$Windows)
        if ($Action -eq 'FindInstall') {
            $script:Options.InstallRoot = $Root
            Find-MuMuInstall $Edition
        } elseif ($Action -eq 'StartupPrivacy') {
            try {
                if (Set-MuMuMarketingGuide -Edition $Install.edition) { Write-Host 'Dismissed the MuMu startup promotion guide.' }
            } catch { Write-Warning "Could not update the MuMu promotion preference. $($_.Exception.Message)" }
            try {
                if (Clear-MuMuDesktopAd -Edition $Install.edition) { Write-Host 'Cleared the cached MuMu desktop promotion.' }
            } catch { Write-Warning "Could not clear the MuMu desktop promotion. $($_.Exception.Message)" }
            Set-MuMuStartupPrivacy -Edition $Install.edition
        } elseif ($Action -eq 'TitleBar') {
            $restore = [bool]$Windows.Restore
            try {
                $status = Set-MuMuPlayerAppearance $Install $Windows.Player.FileName -CreateProfile:([bool]$Windows.AllPlayerWindows) -Restore:$restore
            } catch {
                if ($restore) { throw }
                Write-Warning "Could not apply the player preference. $($_.Exception.Message)"
                $status = 'unavailable'
            }
            if ($status -eq 'custom') { Write-Warning 'Preserved the existing custom MuMu player configuration.' }
            if ($status -eq 'unsupported') { Write-Warning 'This MuMu layout does not support the player preference.' }
            $Windows.DirectLink = $status -ne 'installed'
            $summary = Set-MuMuLaunchAppearance -Install $Install -Windows $Windows -Restore:$restore
            if ($restore) { return "Player profile $status. $summary Restart MuMu to see the changes." }
            if ($status -eq 'installed') { return "Trial button hidden on future Android 12 player launches in this edition. $summary" }
            return "$summary Opening the player inside Multi-Instance Manager can still show the trial button."
        } elseif ($Action -eq 'RepairBasePaths') { Repair-MuMuBaseImagePaths $Install }
        else { throw "Unknown configuration action: $Action" }
    } $Action $script:Options.Edition $script:Options.InstallRoot $Install $Windows
}

function Resolve-MuMuInstall {
    $installs = @(Invoke-ConfigHelper 'FindInstall')
    if ($installs.Count -ne 1) {
        throw "Found $($installs.Count) MuMu installations for '$($script:Options.Edition)'. Specify --edition and --install-root."
    }
    return $installs[0]
}

function Get-VerifiedMuMuPath {
    param([string]$Path,[string]$Root)
    $current = $Path
    while ($current -and $current -ne $Root) {
        if ([IO.File]::GetAttributes($current) -band [IO.FileAttributes]::ReparsePoint) { throw "Unexpected link in MuMu path: $current" }
        $current = [IO.Path]::GetDirectoryName($current)
    }
    if ($current -ne $Root) { throw "MuMu path is outside $Root" }
    return $Path
}

function Resolve-MuMuManager {
    param([Parameter(Mandatory = $true)][string]$InstallRoot)

    $resolvedRoot = [System.IO.Path]::GetFullPath($InstallRoot).TrimEnd('\')
    $candidates = @(
        (Join-Path $resolvedRoot 'nx_main\MuMuManager.exe'),
        (Join-Path $resolvedRoot 'shell\MuMuManager.exe'),
        (Join-Path $resolvedRoot 'MuMuManager.exe')
    )
    foreach ($candidate in $candidates) {
        if ([IO.File]::Exists($candidate)) { return Get-VerifiedMuMuPath $candidate $resolvedRoot }
    }

    $matches = @(foreach ($engine in [IO.Directory]::GetDirectories($resolvedRoot,'nx_device')) {
        foreach ($folder in [IO.Directory]::GetDirectories($engine)) {
            $path = [IO.Path]::Combine($folder,'shell','MuMuManager.exe')
            if ([IO.File]::Exists($path)) { [IO.FileInfo]::new($path) }
        }
    })
    if ($matches.Count -ne 1) {
        throw "Could not resolve one MuMuManager.exe below $resolvedRoot (found $($matches.Count))."
    }
    return Get-VerifiedMuMuPath $matches[0].FullName $resolvedRoot
}

function Get-VerifiedTitleBarStyle {
    $path = Get-VerifiedMuMuPath $script:TitleBarStyle $script:RepositoryRoot
    $bytes = [IO.File]::ReadAllBytes($path)
    $hash = [Security.Cryptography.SHA256]::Create()
    try { $digest = [BitConverter]::ToString($hash.ComputeHash($bytes)).Replace('-','') }
    finally { $hash.Dispose() }
    if ($digest -ne '7948AEF16C33015F8F710A4B802EB53F0767B4D1EB196E20FF65310CCE1B5B21') {
        throw 'Unexpected title bar stylesheet. Download a fresh copy.'
    }
    return @{ Path=$path; Bytes=$bytes }
}

function Get-MuMuWindowLaunch {
    param($Context, [switch]$ManagerWindow, $VerifiedStyle = (Get-VerifiedTitleBarStyle))
    $root = [IO.Path]::GetFullPath($Context.Install.install_root).TrimEnd('\')
    $arguments = @()
    if ($ManagerWindow) {
        $relative = 'nx_main\MuMuNxMain.exe'
    } else {
        $item = Get-SelectedInstance $Context
        $relative = 'nx_device\12.0\shell\MuMuNxDevice.exe'
        $arguments = @('-v', $item.index, '--vm', $item.vm_name)
    }
    $exe = [IO.Path]::Combine($root,$relative)
    if (-not [IO.File]::Exists($exe)) { throw "This layout has no $relative." }
    [void](Get-VerifiedMuMuPath $exe $root)
    $signature = Get-AuthenticodeSignature -LiteralPath $exe
    $managerSignature = Get-AuthenticodeSignature -LiteralPath $Context.Manager
    if ($signature.Status -ne 'Valid' -or $managerSignature.Status -ne 'Valid' -or
        -not $signature.SignerCertificate.Subject -or
        $signature.SignerCertificate.Subject -cne $managerSignature.SignerCertificate.Subject) {
        throw 'Could not verify a common publisher for the MuMu window and MuMuManager.'
    }

    # Qt reads the stylesheet at startup. Use only the bundled local rules.
    $style = $VerifiedStyle.Path
    # Some Windows builds lose Unicode when passing argv to Qt. A Windows
    # short name refers to the same file and requires no staging or renaming.
    if ($style -cmatch '[^\x00-\x7f]') {
        $fileSystem = New-Object -ComObject Scripting.FileSystemObject
        $short = $fileSystem.GetFile($style).ShortPath
        if ($short -and $short -cnotmatch '[^\x00-\x7f]') { $style = $short }
        else { Write-Warning 'This MuMu version may ignore the title bar style in a Unicode folder.' }
    }
    $arguments += @('-stylesheet', $style)
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = $exe
    $start.WorkingDirectory = [IO.Path]::GetDirectoryName($exe)
    $start.UseShellExecute = $false
    $start.Arguments = @(foreach ($value in $arguments) { ConvertTo-WindowsProcessArgument $value }) -join ' '
    return $start
}

function Start-MuMuWindow {
    param([Diagnostics.ProcessStartInfo]$Launch)
    $window = [Diagnostics.Process]::Start($Launch)
    if (-not $window) { throw 'MuMu did not start.' }
    try { Write-Step "Started $([IO.Path]::GetFileName($Launch.FileName)) with the MuMu title bar style." }
    finally { $window.Dispose() }
}

function Invoke-Manager {
    param(
        [Parameter(Mandatory = $true)]$Context,
        [Parameter(Mandatory = $true)][string[]]$Arguments,
        [string]$Description = 'MuMuManager',
        [ValidateRange(1, 600)][int]$TimeoutSeconds = 45,
        [long]$Deadline,
        [switch]$AllowFailure,
        [switch]$ShowOutput
    )
    if ($Arguments[0] -eq 'adb' -and $Context.AdbTransport) {
        $limit = (Get-ClockMs) + $TimeoutSeconds * 1000
        if (-not $Deadline -or $Deadline -gt $limit) { $Deadline = $limit }
        if ($Arguments.Count -ne 5 -or $Arguments[2] -cne $Context.Instance) { throw 'Unexpected ADB target.' }
        $transport = $Context.AdbTransport
        $command = $Arguments[4]
        $adbArgs = @('-s',$transport.Serial)
        if ($command -in @('get-state','root','unroot')) { $adbArgs += $command }
        elseif ($command -cmatch '^shell ([a-zA-Z0-9_./ -]+)\z') { $adbArgs += @('shell',$Matches[1]) }
        elseif ($command -cmatch '^push "([^"]+)" "([^"]+)"\z' -and $Matches[2] -ceq $script:RemoteSanitizer) {
            $adbArgs += @('push',$Matches[1],$Matches[2])
        } else { throw 'Unrecognized workflow ADB command.' }
        if ($command -ne 'get-state') {
            $proofEnd = (Get-ClockMs) + 10000
            if ($Deadline -and $Deadline -lt $proofEnd) { $proofEnd = $Deadline }
            do {
                $proof = Invoke-NativeCommand $transport.Path @('-s',$transport.Serial,'shell','cat /proc/sys/kernel/random/boot_id') -TimeoutSeconds 3 -Deadline $proofEnd -AllowFailure
                if (Test-CommandSuccess $proof) {
                    if ($proof.Text -cne $transport.BootId) { throw 'ADB boot identity changed. Refusing a command on another guest.' }
                    break
                }
                Wait-UntilNextProbe $proofEnd 300
            } while ((Get-ClockMs) -lt $proofEnd)
            if (-not (Test-CommandSuccess $proof)) {
                $failure = "ADB boot identity not confirmed. Exit $($proof.ExitCode) $($proof.Text) $($proof.ErrorText)"
                if ($AllowFailure) { return [pscustomobject]@{ ExitCode=1; TimedOut=$proof.TimedOut; Text=$failure; Output=@() } }
                throw $failure
            }
        }
        return Invoke-NativeCommand -FilePath $transport.Path -Arguments $adbArgs -Description $Description -TimeoutSeconds $TimeoutSeconds -Deadline $Deadline -AllowFailure:$AllowFailure -ShowOutput:$ShowOutput
    }
    return Invoke-NativeCommand -FilePath $Context.Manager -Arguments $Arguments -Description $Description -TimeoutSeconds $TimeoutSeconds -Deadline $Deadline -AllowFailure:$AllowFailure -ShowOutput:$ShowOutput
}

function Convert-ManagerJson {
    param($Result, [string]$Description)
    if (-not (Test-CommandSuccess $Result) -or $Result.Text -notmatch '^\s*\{') {
        throw "$Description failed or returned no object. $($Result.Text) $($Result.ErrorText)"
    }
    try { $value = ConvertFrom-Json -InputObject $Result.Text }
    catch { throw "$Description returned invalid JSON: $($Result.Text)" }
    foreach ($field in 'errcode','error_code') {
        if ($value.PSObject.Properties[$field] -and [string]$value.$field -cne '0') { throw "$Description failed. $($Result.Text)" }
    }
    return $value
}

function Get-MuMuProcessSnapshot {
    param([long]$Deadline)
    $seconds = 5
    if ($Deadline) { $seconds = [int][Math]::Min(5.0, [Math]::Floor(($Deadline - (Get-ClockMs)) / 1000.0)) }
    $processes = @()
    $available = $false
    if ($seconds -gt 0) {
        try {
            $processes = @(Get-CimInstance -ClassName Win32_Process -Filter "Name='MuMuNxDevice.exe' OR Name='MuMuVMMHeadless.exe'" -Property Name,ExecutablePath,CommandLine,ProcessId,CreationDate -OperationTimeoutSec $seconds -ErrorAction Stop)
            $available = $true
        } catch { Write-Verbose "Process metadata unavailable: $_" }
    }
    return [pscustomobject]@{
        Devices = @($processes.Where({ $_.Name -eq 'MuMuNxDevice.exe' }))
        Headless = @($processes.Where({ $_.Name -eq 'MuMuVMMHeadless.exe' }))
        Available = $available
    }
}

function Get-ProcessIndex {
    param($Context,$Snapshot)
    $prefix = [IO.Path]::GetFullPath($Context.Install.install_root).TrimEnd('\') + '\'
    $map = @{}
    $deviceCount = @($Snapshot.Devices).Count
    $position = 0
    foreach ($process in @($Snapshot.Devices) + @($Snapshot.Headless)) {
        $position++
        if ($null -eq $process -or [int]$process.ProcessId -le 0) { continue }
        $line = [string]$process.CommandLine
        $key = $null
        if ($position -le $deviceCount) {
            if (-not ([string]$process.ExecutablePath).StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase)) { continue }
            $vm = [regex]::Match($line,'(?i)(?:^|\s)--vm(?:\s+|=)(?:"([^"]+)"|(\S+))(?=\s|$)')
            $idx = [regex]::Match($line,'(?i)(?:^|\s)(?:-v|--vmindex)(?:\s+|=)(?:"([0-9]+)"|([0-9]+))(?=\s|$)')
            $index = $idx.Groups[1].Value + $idx.Groups[2].Value
            if ($vm.Success) {
                $name = $vm.Groups[1].Value + $vm.Groups[2].Value
                if ($idx.Success -and -not $name.EndsWith('-' + $index)) { continue }
                $key = 'device:' + $name
            } elseif ($idx.Success) { $key = 'index:' + $index }
        } elseif ($line -match '(?:^|\s)--comment(?:\s+|=)(?:"([^"]+)"|(\S+))(?=\s|$)') {
            $key = 'headless:' + $Matches[1] + $Matches[2]
        }
        if ($key -and (-not $map[$key] -or $process.CreationDate -gt $map[$key].CreationDate)) { $map[$key] = $process }
    }
    return $map
}

function Get-DiskInstances {
    param($Context,[string]$Instance)
    $root = [IO.Path]::GetFullPath($Context.Install.vms_path).TrimEnd('\')
    $prefix = if ($Context.Install.edition -eq 'chinese') { 'MuMuPlayer' } else { 'MuMuPlayerGlobal' }
    $pattern = '^' + $prefix + '-([0-9]+(?:\.[0-9]+)?)-(0|[1-9][0-9]*)$'
    $seen = @{}
    $filter = if ($Instance) { "$prefix-*-$Instance" } else { "$prefix-*" }
    foreach ($dir in [IO.DirectoryInfo]::new($root).GetDirectories($filter)) {
        if ($dir.Name -notmatch $pattern) { continue }
        $version = $Matches[1]
        $index = $Matches[2]
        if ($Instance -and $index -ne $Instance) { continue }
        if ($seen[$index] -or [long]$index -gt [int]::MaxValue) { throw "Invalid or ambiguous MuMu index $index in $root." }
        $seen[$index] = $true
        if ($version -notmatch '\.') { $version += '.0' }
        $displayName = $dir.Name
        $created = $last = 0L
        $configs = [IO.Path]::Combine($dir.FullName,'configs')
        $extraPath = [IO.Path]::Combine($configs,'extra_config.json')
        $customerPath = [IO.Path]::Combine($configs,'customer_config.json')
        foreach ($path in $root,$dir.FullName,$configs,$extraPath,$customerPath) {
            $attr = [IO.FileInfo]::new($path).Attributes
            if ([int]$attr -ne -1 -and ($attr -band [IO.FileAttributes]::ReparsePoint)) { throw "Unexpected link in MuMu instance: $path" }
        }
        if ([IO.File]::Exists($extraPath)) {
            try {
                $extra = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($extraPath))
                if ($extra -isnot [pscustomobject]) { throw 'Expected instance metadata.' }
                if ($extra.playerName -is [string] -and $extra.playerName.Trim()) { $displayName = $extra.playerName }
                if ($extra.series) {
                    $series = [string]$extra.series
                    if ($series -notmatch '\.') { $series += '.0' }
                    if ($series -ne $version) { throw "Folder and metadata disagree on Android $version versus $series." }
                }
                if ([string]$extra.createTime -match '^[0-9]+$') { $created = [long]$extra.createTime }
            } catch { throw "Invalid instance metadata $extraPath. $_" }
        }
        if ([IO.File]::Exists($customerPath)) {
            try {
                $customer = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($customerPath))
                $launch = [string]$customer.nxdevice.report.launch.last_timestamp
                if ($launch -match '^[0-9]+$') { $last = [long]$launch }
            } catch { throw "Invalid launch metadata $customerPath. $_" }
        }
        [pscustomobject]@{
            index=$index; name=$displayName; android_version=$version; created_timestamp=$created; last_launch_timestamp=$last
            vm_name=$dir.Name; path=$dir.FullName; extra_path=$extraPath
            extra_stamp=[IO.File]::GetLastWriteTimeUtc($extraPath); root_stamp=[IO.Directory]::GetLastWriteTimeUtc($root)
        }
    }
}

function Get-SelectedInstance {
    param($Context,[switch]$Refresh)
    $cached = $Context.Selected
    $root = $Context.Install.vms_path
    if ($cached -and $cached.index -eq [string]$Context.Instance -and -not $Refresh -and
        $cached.root_stamp -eq [IO.Directory]::GetLastWriteTimeUtc($root) -and
        $cached.extra_stamp -eq [IO.File]::GetLastWriteTimeUtc($cached.extra_path) -and
        [IO.Directory]::Exists($cached.path) -and -not ([IO.File]::GetAttributes($cached.path) -band [IO.FileAttributes]::ReparsePoint)) {
        return $cached
    }
    $matches = @(Get-DiskInstances $Context $Context.Instance)
    if ($matches.Count -ne 1) { throw "Expected one MuMu instance with index $($Context.Instance), found $($matches.Count) in $root." }
    $item = $matches[0]
    if ($cached -and ($cached.path -ne $item.path -or $cached.created_timestamp -ne $item.created_timestamp)) {
        throw 'The selected instance was replaced or moved. Start the command again.'
    }
    if ($item.android_version -ne '12.0') { throw "Instance $($item.index) uses Android $($item.android_version). Only Android 12 is supported." }
    if ($Context.PSObject.Properties['Selected']) { $Context.Selected = $item }
    else { Add-Member -InputObject $Context -NotePropertyName Selected -NotePropertyValue $item }
    return $item
}

function Get-RuntimeInfo {
    param($Context,$Item,$ProcessIndex,[switch]$Probe,[long]$Deadline,[switch]$SelectionOnly)
    $device = $ProcessIndex['device:' + $Item.vm_name]
    if (-not $device) { $device = $ProcessIndex['index:' + $Item.index] }
    $headless = $ProcessIndex['headless:' + $Item.vm_name]
    $active = [bool]($device -or $headless)
    $ready = $false
    $result = $null
    if ($Probe -or ($active -and -not $SelectionOnly)) {
        $result = Invoke-Manager -Context $Context -Arguments @('sh','-v',$Item.index,'-c','getprop sys.boot_completed') -Description 'Android-ready probe' -TimeoutSeconds 5 -Deadline $Deadline -AllowFailure
        $ready = (Test-CommandSuccess $result) -and -not $result.ErrorText -and ([string]$result.Text).Trim() -ceq '1'
    }
    $started = [datetime]::MinValue
    foreach ($process in $device,$headless) { if ($process.CreationDate -is [datetime] -and $process.CreationDate -gt $started) { $started = $process.CreationDate } }
    [pscustomobject]@{
        index=$Item.index; name=$Item.name; android_version=$Item.android_version; error_code=0; disk_size_bytes=0
        created_timestamp=$Item.created_timestamp; last_launch_timestamp=$Item.last_launch_timestamp
        info_source='verified-vm-metadata'; started=$started
        is_process_started=$active; is_android_started=$ready; pid=[int]$device.ProcessId; headless_pid=[int]$headless.ProcessId
        player_state=if ($ready) { 'start_finished' } elseif ($active) { 'starting' } else { 'stopped' }
        launch_err_code=0; launch_err_msg=''
        boot_probe_exit_code=$result.ExitCode; boot_probe_timed_out=[bool]$result.TimedOut
        boot_probe_output=if ($result.ErrorText) { "$($result.Text) $($result.ErrorText)" } else { [string]$result.Text }
    }
}

function Get-InstanceInventoryFromDisk {
    param($Context,$ProcessSnapshot,[string]$Instance)
    if (-not $ProcessSnapshot) { $ProcessSnapshot = Get-MuMuProcessSnapshot }
    $map = Get-ProcessIndex $Context $ProcessSnapshot
    $items = @(Get-DiskInstances $Context $Instance | Sort-Object { [int]$_.index })
    foreach ($item in $items) { Get-RuntimeInfo $Context $item $map -Probe:([bool]$Instance) }
}

function Get-InstanceInfo {
    param($Context,[long]$Deadline)
    $item = Get-SelectedInstance $Context
    $snapshot = Get-MuMuProcessSnapshot -Deadline $Deadline
    $map = Get-ProcessIndex $Context $snapshot
    return Get-RuntimeInfo $Context $item $map -Probe -Deadline $Deadline
}

function Get-InstanceSettings {
    param([Parameter(Mandatory = $true)]$Context)

    $result = Invoke-Manager -Context $Context -Arguments @(
        'setting', '-v', $Context.Instance,
        '-k', 'root_permission', '-k', 'system_disk_readonly'
    ) -Description 'MuMu settings lookup'
    return Convert-ManagerJson -Result $result -Description 'MuMu settings lookup'
}

function Set-InstanceSettings {
    param(
        [Parameter(Mandatory = $true)]$Context,
        [Parameter(Mandatory = $true)][bool]$VendorRootEnabled
    )

    $rootValue = $VendorRootEnabled.ToString().ToLowerInvariant()
    Write-Step "Setting instance $($Context.Instance): MuMu root=$rootValue, system writable=true"
    $update = Invoke-Manager -Context $Context -Arguments @(
        'setting', '-v', $Context.Instance,
        '-k', 'root_permission', '-val', $rootValue,
        '-k', 'system_disk_readonly', '-val', 'false'
    ) -Description 'MuMu settings update' -ShowOutput
    [void](Convert-ManagerJson $update 'MuMu settings update')

    $settings = Get-InstanceSettings -Context $Context
    if ([string]$settings.root_permission -ne $rootValue -or
        [string]$settings.system_disk_readonly -ne 'false') {
        throw "MuMu settings verification failed: $($settings | ConvertTo-Json -Compress)"
    }
}

function Get-ManagerRuntime {
    param($Context,[long]$Deadline)
    $result = Invoke-Manager $Context @('info','-v',$Context.Instance) -Description 'MuMu state' -TimeoutSeconds 5 -Deadline $Deadline -AllowFailure
    if (-not (Test-CommandSuccess $result)) { return $null }
    $state = Convert-ManagerJson $result 'MuMu state'
    $disk = $Context.Selected
    $version = [string]$state.android_version
    # Older Managers omit android_version. Only use the verified folder's
    # version when we can also match its creation time to the Manager record.
    if (-not $state.PSObject.Properties['android_version'] -and $disk.created_timestamp -gt 0) {
        $version = $disk.android_version
    }
    if ([string]$state.index -cne [string]$Context.Instance -or [string]$state.index -cne $disk.index -or
        $version -notin @('12','12.0') -or
        ($disk.created_timestamp -and [string]$state.created_timestamp -cne [string]$disk.created_timestamp)) {
        throw 'MuMu reported a different instance. Refusing a transition.'
    }
    if ($state.is_android_started -isnot [bool] -or $state.is_process_started -isnot [bool]) { return $null }
    return $state
}

function Stop-Instance {
    param([Parameter(Mandatory = $true)]$Context, [ValidateRange(1,180)][int]$TimeoutSeconds=90)
    if ($Context.AdbTransport) { $Context.AdbTransport = $null }
    $end = (Get-ClockMs) + $TimeoutSeconds * 1000
    $nextRequest = 0L
    $stable = $null
    $requested = $false
    $last = ''
    do {
        $info = Get-InstanceInfo $Context -Deadline $end
        $active = $info.is_process_started -or $info.is_android_started
        $stopped = $false
        if (-not $active -and -not $info.boot_probe_timed_out) {
            # A transport failure is not evidence of shutdown. Verify stopped
            # state with Manager even when both PIDs have disappeared.
            $state = Get-ManagerRuntime $Context $end
            if ($state) {
                $active = $state.is_process_started -or $state.is_android_started
                $stopped = -not $active
            }
        }
        $now = Get-ClockMs
        if ($now -ge $end) { break }
        if ($stopped) {
            if ($null -eq $stable) { $stable = $now }
            # Retain the full five-second stability window plus the original
            # two-second settling interval, probing throughout both.
            $window = if ($requested) { 7000 } else { 2000 }
            if ($now - $stable -ge $window) { return }
        } else {
            $stable = $null
            if ($active -and $now -ge $nextRequest) {
                Write-Step "Stopping instance $($Context.Instance) cleanly"
                $shutdown = Invoke-Manager $Context @('control','-v',$Context.Instance,'shutdown') -Description 'MuMu shutdown' -TimeoutSeconds 15 -Deadline $end -AllowFailure -ShowOutput
                $last = "exit=$($shutdown.ExitCode) $($shutdown.Text) $($shutdown.ErrorText)"
                $requested = $true
                $nextRequest = (Get-ClockMs) + 15000
            }
        }
        Wait-UntilNextProbe $end 500
    } while ((Get-ClockMs) -lt $end)
    throw "Instance $($Context.Instance) did not remain stopped within $TimeoutSeconds seconds. No forced stop used. $last Probe: $($info.boot_probe_output)"
}

function Start-Instance {
    param(
        [Parameter(Mandatory = $true)]$Context,
        [ValidateRange(1,600)][int]$TimeoutSeconds = 120,
        [ValidateRange(1,3)][int]$MaxAttempts = 3,
        [switch]$StyleTitleBar
    )
    $end = (Get-ClockMs) + $TimeoutSeconds * 1000
    $info = Get-InstanceInfo $Context -Deadline $end
    if ($StyleTitleBar -and ($info.is_process_started -or $info.is_android_started)) {
        Write-Step 'The player is already open. Close it and run play again to apply the title bar style.'
    }
    if ($info.is_android_started) {
        Write-Step "Instance $($Context.Instance) is already Android-ready"
        return $info
    }
    $last = ''
    for ($attempt = 1; $attempt -le $MaxAttempts; $attempt++) {
        if ($attempt -gt 1) {
            Stop-Instance $Context
            $end = (Get-ClockMs) + $TimeoutSeconds * 1000
            $info = Get-InstanceInfo $Context -Deadline $end
            if ($info.is_android_started) { return $info }
        }
        $running = $info.is_process_started
        if (-not $running -and $Context.Manager) {
            $state = Get-ManagerRuntime $Context $end
            if (-not $state) { throw "Unable to confirm instance $($Context.Instance) state before launch. Retry after MuMuManager responds." }
            $running = $state.is_process_started -or $state.is_android_started
        }
        if (-not $running) {
            Write-Step "Launching instance $($Context.Instance) (attempt $attempt of $MaxAttempts)"
            $window = $null
            if ($StyleTitleBar -and $attempt -eq 1) {
                try { $window = Get-MuMuWindowLaunch $Context }
                catch {
                    if ($script:Options.Action -eq 'play') { throw }
                    Write-Warning "Title bar style unavailable. Using MuMuManager. $($_.Exception.Message)"
                }
            }
            if ($window) {
                Assert-ManagerIdentity $Context
                Start-MuMuWindow $window
            } else {
                $launch = Invoke-Manager -Context $Context -Arguments @('control','-v',$Context.Instance,'launch') -Description 'MuMu launch' -TimeoutSeconds 45 -Deadline $end -AllowFailure -ShowOutput
                $last = "exit=$($launch.ExitCode) $($launch.Text) $($launch.ErrorText)"
            }
        } else { Write-Step "Waiting for running instance $($Context.Instance)" }
        while ((Get-ClockMs) -lt $end) {
            $info = Get-InstanceInfo $Context -Deadline $end
            if ($info.is_android_started) {
                Write-Step "Instance $($Context.Instance) is Android-ready"
                return $info
            }
            if ([int]$info.launch_err_code -ne 0) { break }
            Wait-UntilNextProbe $end 1000
        }
    }
    throw "Instance $($Context.Instance) failed to boot after $MaxAttempts attempt(s). state=$($info.player_state), device_pid=$($info.pid), headless_pid=$($info.headless_pid), boot_probe_exit=$($info.boot_probe_exit_code), boot_probe_timed_out=$($info.boot_probe_timed_out), boot_probe_output=$($info.boot_probe_output), launch=$last"
}

function Invoke-ColdBoot {
    param([Parameter(Mandatory = $true)]$Context, [switch]$StyleTitleBar)
    Stop-Instance -Context $Context
    return Start-Instance -Context $Context -StyleTitleBar:$StyleTitleBar
}

function Invoke-ManagerShell {
    param(
        [Parameter(Mandatory = $true)]$Context,
        [Parameter(Mandatory = $true)][string]$Command,
        [ValidateRange(1, 600)][int]$TimeoutSeconds = 45,
        [long]$Deadline,
        [switch]$AllowFailure,
        [switch]$ShowOutput
    )
    return Invoke-Manager -Context $Context -Arguments @('sh', '-v', $Context.Instance, '-c', $Command) -Description 'MuMu guest command' -TimeoutSeconds $TimeoutSeconds -Deadline $Deadline -AllowFailure:$AllowFailure -ShowOutput:$ShowOutput
}

function ConvertTo-ShellSingleQuoted {
    param([Parameter(Mandatory = $true)][string]$Value)
    return "'" + $Value.Replace("'", "'`"'`"'") + "'"
}

function Invoke-RootShell {
    param(
        [Parameter(Mandatory = $true)]$Context,
        [Parameter(Mandatory = $true)][string]$Command,
        [string]$Phase = 'Kitsune',
        [long]$OperationDeadline
    )

    $marker = '__MUMU_MAGISK_ROOT_COMMAND_OK__'
    $payload = 'set -eu; test "$(id -u)" = 0; ' + $Command + '; echo ' + $marker
    $guestCommand = '/system/bin/su -c ' + (ConvertTo-ShellSingleQuoted -Value $payload)
    $deadline = (Get-ClockMs) + 45 * 1000
    if ($OperationDeadline -and $OperationDeadline -lt $deadline) { $deadline = $OperationDeadline }
    do {
        $result = Invoke-ManagerShell -Context $Context -Command $guestCommand -Deadline $deadline -AllowFailure
        if ((Test-CommandSuccess $result) -and $result.Output[-1] -ceq $marker -and @($result.Output -ceq $marker).Count -eq 1) {
            return @($result.Output | Where-Object { $_ -ne $marker })
        }
        Wait-UntilNextProbe $deadline 2000
    } while ((Get-ClockMs) -lt $deadline)

    $details = "$($result.Text) $($result.ErrorText)"
    if ([string]::IsNullOrWhiteSpace($details)) { $details = 'no root response after 45 seconds' }
    throw "$Phase root access was not authorized for Android Shell. Open Kitsune, enable [SharedUID] Shell on the Superuser tab (or accept and remember the MuMu root prompt during prepare), then rerun this command. Details: $details"
}

function Invoke-VendorRootShell {
    param(
        [Parameter(Mandatory = $true)]$Context,
        [Parameter(Mandatory = $true)][string]$Command
    )

    if ($Command -notmatch '^[A-Za-z0-9_./ -]+$') {
        throw 'Refusing unsafe characters in a vendor-root ADB command.'
    }
    $settings = Get-InstanceSettings -Context $Context
    if ([string]$settings.root_permission -ne 'true') {
        throw 'MuMu vendor root is not enabled for this instance.'
    }

    $deadline = (Get-ClockMs) + 45 * 1000
    $requested = $false
    do {
        $probe = Invoke-Manager -Context $Context -Arguments @('adb', '-v', $Context.Instance, '-c', 'shell id') -Description 'MuMu root ADB check' -Deadline $deadline -TimeoutSeconds 5 -AllowFailure
        if ((Test-CommandSuccess $probe) -and $probe.Text -cmatch '\Auid=0\(root\)(?: [^\r\n]+)?\z') {
            $result = Invoke-Manager -Context $Context -Arguments @('adb', '-v', $Context.Instance, '-c', "shell $Command") -Description 'MuMu root ADB command' -TimeoutSeconds 60 -AllowFailure
            if (Test-CommandSuccess $result) { return @($result.Output) }
            throw "MuMu root ADB command failed: $($result.Text) $($result.ErrorText)"
        }
        if (-not $requested) {
            # adbd can restart before the client returns. Only the subsequent
            # independent identity probe authorizes a command.
            [void](Invoke-Manager -Context $Context -Arguments @('adb', '-v', $Context.Instance, '-c', 'root') -Description 'MuMu root ADB bootstrap' -TimeoutSeconds 5 -Deadline $deadline -AllowFailure)
            $requested = $true
        }
        Wait-UntilNextProbe $deadline 1000
    } while ((Get-ClockMs) -lt $deadline)

    $details = "$($probe.Text) $($probe.ErrorText)"
    if ([string]::IsNullOrWhiteSpace($details)) { $details = 'root ADB did not become ready within 45 seconds' }
    throw "MuMu's temporary root ADB bootstrap is unavailable. Confirm Root permission is on and cold-start the instance. Details: $details"
}

function Test-ExistingAdbTransport {
    param($Context,[long]$Deadline)
    # Some releases hang in a redundant "adb connect" even when the VM is
    # already online. Never connect to a guessed port or a default device.
    $state = Get-ManagerRuntime $Context $Deadline
    if (-not $state -or $state.adb_host_ip -cne '127.0.0.1' -or [string]$state.adb_port -notmatch '\A[1-9][0-9]{0,4}\z' -or
        [int]$state.adb_port -gt 65535) { return $false }
    $root = $Context.Install.install_root
    $path = $root
    foreach ($part in 'nx_device','12.0','shell','adb.exe') {
        $path = [IO.Path]::Combine($path,$part)
        $attr = [IO.FileInfo]::new($path).Attributes
        if ([int]$attr -eq -1 -or ($attr -band [IO.FileAttributes]::ReparsePoint)) { return $false }
    }
    $serial = '127.0.0.1:' + $state.adb_port
    $boot = 'cat /proc/sys/kernel/random/boot_id'
    $manager = Invoke-ManagerShell $Context $boot -TimeoutSeconds 5 -Deadline $Deadline -AllowFailure
    if (-not (Test-CommandSuccess $manager) -or $manager.Text -notmatch '\A[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\z') { return $false }
    $device = Invoke-NativeCommand $path @('-s',$serial,'shell',$boot) -TimeoutSeconds 5 -Deadline $Deadline -AllowFailure
    if (-not (Test-CommandSuccess $device) -or $device.Text -cne $manager.Text) { return $false }
    $link = @{ Serial=$serial; Path=$path; BootId=$manager.Text }
    Add-Member -InputObject $Context -NotePropertyName AdbTransport -NotePropertyValue $link -Force
    Write-Step "Reusing the verified ADB connection for instance $($Context.Instance)"
    return $true
}

function Wait-ForManagerAdb {
    param([Parameter(Mandatory = $true)]$Context)

    $deadline = (Get-ClockMs) + 60 * 1000
    do {
        $probe = Invoke-Manager -Context $Context -Arguments @(
            'adb', '-v', $Context.Instance, '-c', 'get-state'
        ) -Description 'MuMu ADB readiness probe' -TimeoutSeconds 5 -Deadline $deadline -AllowFailure
        if ((Test-CommandSuccess $probe) -and $probe.Text -ceq 'device') { return }
        if ($probe.TimedOut -and -not $Context.AdbTransport -and (Test-ExistingAdbTransport $Context $deadline)) { continue }
        Wait-UntilNextProbe $deadline 1000
    } while ((Get-ClockMs) -lt $deadline)
    throw "Instance $($Context.Instance) Android booted, but MuMu's ADB transport did not become ready within 60 seconds. Close and reopen the target instance, then retry. Last ADB response: $($probe.ExitCode) $($probe.Text) $($probe.ErrorText)"
}

function Push-Sanitizer {
    param([Parameter(Mandatory = $true)]$Context)

    $localPath = [System.IO.Path]::GetFullPath([string]$script:Options.GuestScript)
    if (-not (Test-Path -LiteralPath $localPath -PathType Leaf)) {
        throw "Guest sanitizer is missing: $localPath"
    }
    $hostSha256 = (Get-FileHash -LiteralPath $localPath -Algorithm SHA256).Hash.ToLowerInvariant()
    $remote = $script:RemoteSanitizer
    $check = Invoke-ManagerShell $Context "if test -L $remote; then echo LINK; elif test -e $remote; then sha256sum $remote; else echo ABSENT; fi" -TimeoutSeconds 10
    if ($check.Text -cmatch ('\A' + $hostSha256 + '\s+' + [regex]::Escape($remote) + '\z')) {
        Wait-ForManagerAdb $Context
        return $hostSha256
    }
    if ($check.Text -cne 'ABSENT') { throw 'Unexpected guest upload destination or hash. Refusing to overwrite it.' }
    $pushCommand = 'push "{0}" "{1}"' -f $localPath, $script:RemoteSanitizer
    Wait-ForManagerAdb -Context $Context
    # Some Manager versions strip the inner quotes before starting adb.
    # Prefer a boot-verified connection with separate arguments for these
    # paths. Older layouts without a direct transport still use Manager.
    if (-not $Context.AdbTransport -and $localPath -cmatch '[^A-Za-z0-9_:.\\/-]') {
        [void](Test-ExistingAdbTransport $Context ((Get-ClockMs) + 10000))
    }
    Write-Step 'Uploading the guest helper to the selected Android instance'
    $pushResult = $null
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        $pushResult = Invoke-Manager -Context $Context -Arguments @(
            'adb', '-v', $Context.Instance, '-c', $pushCommand
        ) -Description 'Sanitizer upload' -TimeoutSeconds 20 -AllowFailure -ShowOutput
        if (Test-CommandSuccess $pushResult) { break }
        if ($attempt -lt 3) {
            Write-Step "ADB upload was transiently unavailable; retrying ($attempt of 3)"
            Start-Sleep -Seconds 2
            Wait-ForManagerAdb -Context $Context
        }
    }
    if (-not (Test-CommandSuccess $pushResult)) {
        throw "Sanitizer upload failed after three bounded attempts: $($pushResult.Text) $($pushResult.ErrorText)"
    }
    $verify = Invoke-ManagerShell -Context $Context -Command "sha256sum $script:RemoteSanitizer"
    $match = [regex]::Match($verify.Text, '\A([0-9a-f]{64})\s+' + [regex]::Escape($script:RemoteSanitizer) + '\z')
    if (-not $match.Success -or $match.Groups[1].Value.ToLowerInvariant() -ne $hostSha256) {
        throw 'Guest sanitizer transfer failed SHA-256 verification.'
    }
    $mode = Invoke-ManagerShell $Context "test ! -L $remote && chmod 700 $remote && test -x $remote && echo READY"
    if ($mode.Text -cne 'READY') { throw 'Could not verify sanitizer permissions.' }
    $script:Upload = @{ Context=$Context; Path=$remote; Hash=$hostSha256 }
    return $hostSha256
}

function Get-VendorSuSha256 {
    param([Parameter(Mandatory = $true)]$Context)

    $command = "$script:RemoteSanitizer vendor-hash"
    $output = @(Invoke-VendorRootShell -Context $Context -Command $command)
    $entries = [Collections.Generic.List[object]]::new()
    foreach ($line in $output) {
        $match = [regex]::Match([string]$line, '^([0-9a-fA-F]{64})\s+(/system/(?:bin|xbin)/su)$')
        if ($match.Success) {
            $entries.Add([pscustomobject]@{ Hash = $match.Groups[1].Value.ToLowerInvariant(); Path = $match.Groups[2].Value })
        }
    }
    if ($output[-1] -cne "VENDOR_HASH_SCAN_OK count=$($entries.Count)" -or $output.Count -ne $entries.Count + 1) { throw 'Incomplete vendor scan.' }
    if ($entries.Count -lt 1) { throw 'Could not capture a visible MuMu vendor su binary.' }
    $hashes = @($entries | Select-Object -ExpandProperty Hash -Unique)
    if ($hashes.Count -ne 1) { throw 'MuMu vendor su clients do not have one matching SHA-256; refusing to continue.' }
    return $hashes[0]
}

function Assert-ExactKitsuneApk {
    $apkPath = [System.IO.Path]::GetFullPath([string]$script:Options.ApkPath)
    if (-not (Test-Path -LiteralPath $apkPath -PathType Leaf)) { throw "Kitsune APK is missing: $apkPath" }
    $actual = (Get-FileHash -LiteralPath $apkPath -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($actual -ne $script:ExpectedApkSha256) {
        throw "Wrong Kitsune APK. Expected v31.0-25fa2159 SHA-256 $script:ExpectedApkSha256, got $actual."
    }
    return $apkPath
}

function Get-KitsunePackageInfo {
    param($Context,[long]$Deadline)
    $command = "dumpsys package $script:PackageName 2>/dev/null | grep -E 'versionCode=|versionName='"
    $result = Invoke-ManagerShell -Context $Context -Command $command -Deadline $Deadline -TimeoutSeconds 10 -AllowFailure
    $codes = [regex]::Matches($result.Text,'(?m)^\s*versionCode=([0-9]+)(?=\s|$)')
    $names = [regex]::Matches($result.Text,'(?m)^\s*versionName=(\S+)')
    $valid = (Test-CommandSuccess $result) -and $codes.Count -eq 1 -and $names.Count -eq 1
    [pscustomobject]@{
        Installed=$valid
        VersionCode=if ($valid) { $codes[0].Groups[1].Value } else { $null }
        VersionName=if ($valid) { $names[0].Groups[1].Value } else { $null }
        Text="$($result.Text) $($result.ErrorText)"
    }
}

function Assert-ExactKitsunePackage {
    param([Parameter(Mandatory = $true)]$Context)
    $package = Get-KitsunePackageInfo -Context $Context
    if (-not $package.Installed -or $package.VersionCode -ne $script:ExpectedVersionCode -or
        $package.VersionName -cne $script:ExpectedVersionName) {
        throw "Expected Kitsune $script:ExpectedVersionName ($script:ExpectedVersionCode), but package state was: $($package.Text)"
    }
}

function Install-KitsuneApk {
    param([Parameter(Mandatory = $true)]$Context)

    $apkPath = Assert-ExactKitsuneApk
    Write-Step "Installing verified Kitsune $script:ExpectedVersionName ($script:ExpectedVersionCode)"
    $result = Invoke-Manager -Context $Context -Arguments @(
        'control', '-v', $Context.Instance, 'app', 'install', '-apk', $apkPath
    ) -Description 'Kitsune APK install' -ShowOutput
    $installed = Convert-ManagerJson $result 'Kitsune APK install'
    if ($installed.package -and $installed.package -cne $script:PackageName) { throw 'Manager reported a different package.' }

    $deadline = (Get-ClockMs) + 60 * 1000
    do {
        $package = Get-KitsunePackageInfo -Context $Context -Deadline $deadline
        if ($package.Installed -and $package.VersionCode -eq $script:ExpectedVersionCode -and
            $package.VersionName -ceq $script:ExpectedVersionName) { return }
        Wait-UntilNextProbe $deadline 1000
    } while ((Get-ClockMs) -lt $deadline)
    throw "Kitsune package did not become $script:ExpectedVersionName ($script:ExpectedVersionCode) after installation."
}

function Launch-Kitsune {
    param([Parameter(Mandatory = $true)]$Context)
    [void](Invoke-Manager -Context $Context -Arguments @(
        'control', '-v', $Context.Instance, 'app', 'launch', '-pkg', $script:PackageName
    ) -Description 'Kitsune app launch' -ShowOutput)
}

function Test-KitsuneAppRoot {
    param([Parameter(Mandatory = $true)]$Context,[long]$Deadline)

    # The pinned manager starts this libsu service only after obtaining real root.
    # MuMu's root setting and root ADB do not prove that the app was authorized.
    $result = Invoke-ManagerShell -Context $Context -Command 'ps -A -o UID,NAME' -TimeoutSeconds 5 -Deadline $Deadline -AllowFailure
    $pattern = '^\s*0\s+' + [regex]::Escape($script:PackageName + ':root:0') + '\s*$'
    return ((Test-CommandSuccess $result) -and @($result.Output -cmatch $pattern).Count -eq 1)
}

function Restart-Kitsune {
    param([Parameter(Mandatory = $true)]$Context)

    $command = "am force-stop $script:PackageName && if pidof $script:PackageName >/dev/null; then echo MUMU_KITSUNE_STILL_RUNNING; else echo MUMU_KITSUNE_STOPPED; fi"
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        $result = Invoke-ManagerShell -Context $Context -Command $command -TimeoutSeconds 10 -AllowFailure
        if ((Test-CommandSuccess $result) -and $result.Text -ceq 'MUMU_KITSUNE_STOPPED') {
            Launch-Kitsune -Context $Context
            return
        }
        Start-Sleep -Seconds 1
    }
    throw 'Kitsune could not be fully closed to refresh its root state. Close its MuMu app tab and rerun prepare.'
}

function Ensure-KitsuneAppRoot {
    param(
        [Parameter(Mandatory = $true)]$Context,
        [ValidateRange(1, 60)][int]$RootTimeoutSeconds = 30
    )

    Write-Host ''
    Write-Host 'In MuMu''s root dialog, select Remember choice forever, then Allow.' -ForegroundColor Yellow
    Write-Host 'Keep this console open. Kitsune will reopen if its first root request times out.'
    for ($attempt = 1; $attempt -le 3; $attempt++) {
        Write-Step "Opening Kitsune and verifying its root access (attempt $attempt of 3)"
        Restart-Kitsune -Context $Context
        $deadline = (Get-ClockMs) + $RootTimeoutSeconds * 1000
        do {
            if (Test-KitsuneAppRoot -Context $Context -Deadline $deadline) {
                Write-Step 'Verified Kitsune app root access'
                return
            }
            Wait-UntilNextProbe $deadline 1000
        } while ((Get-ClockMs) -lt $deadline)
    }
    throw 'MuMu did not grant Kitsune app root access. Choose Remember choice forever and Allow in its root dialog, then rerun prepare. MuMu vendor root remains enabled; Direct Install cannot be offered until the app itself has root.'
}

function Assert-SystemInstallComplete {
    param([Parameter(Mandatory = $true)]$Context)

    Assert-ExactKitsunePackage -Context $Context
    $command = "$script:RemoteSanitizer system-gate"
    try {
        $output = @(Invoke-VendorRootShell -Context $Context -Command $command)
    } catch {
        $output = @(Invoke-RootShell -Context $Context -Command $command -Phase 'Kitsune finalize')
    }
    if ($output -notcontains 'SYSTEM_INSTALL_GATE_OK') {
        throw 'Kitsune direct-system files did not pass the pre-disable safety gate.'
    }
}

function Test-SystemModeRunning {
    param([Parameter(Mandatory = $true)]$Context)

    $marker = '__MUMU_MAGISK_SYSTEM_MODE_OK__'
    $command = 'test "$(/sbin/magisk -V 2>/dev/null)" = 31000 && test "$(pidof magiskd | wc -w)" = 1 && echo ' + $marker
    $result = Invoke-ManagerShell -Context $Context -Command $command -TimeoutSeconds 15 -AllowFailure
    # MuMuManager can return exit code 0 even when the guest command failed.
    return ((Test-CommandSuccess $result) -and $result.Text -ceq $marker)
}

function Get-AdbIdentity {
    param([Parameter(Mandatory = $true)]$Context)

    # On the first System Mode boot, get-state can return "device" before
    # adbd has finished restarting. Retry only the read-only identity probe.
    $deadline = (Get-ClockMs) + 15000
    do {
        $identity = Invoke-Manager -Context $Context -Arguments @(
            'adb', '-v', $Context.Instance, '-c', 'shell id -u'
        ) -Description 'Android Shell identity check' -TimeoutSeconds 5 -Deadline $deadline -AllowFailure
        if ((Test-CommandSuccess $identity) -and -not $identity.ErrorText) {
            if ($identity.Text -cin @('0','2000')) { return $identity.Text }
            throw "Unexpected ADB identity on instance $($Context.Instance): $($identity.Text)"
        }
        if ($identity.TimedOut -and -not $Context.AdbTransport -and (Test-ExistingAdbTransport $Context $deadline)) { continue }
        Wait-UntilNextProbe $deadline 500
    } while ((Get-ClockMs) -lt $deadline)
    throw "Could not verify Android Shell identity on instance $($Context.Instance) within 15 seconds. Exit $($identity.ExitCode). $($identity.Text) $($identity.ErrorText)"
}

function Test-KitsuneShellAuthorization {
    param([Parameter(Mandatory = $true)]$Context)

    if ((Get-AdbIdentity $Context) -cne '2000') { return $false }
    # A cold boot returns ADB to UID 2000, even with MuMu root enabled. Request
    # that UID's actual Magisk grant. MuMuManager sh is a privileged vendor channel
    # and cannot establish that ordinary Android Shell is authorized.
    $result = Invoke-Manager -Context $Context -Arguments @(
        'adb', '-v', $Context.Instance, '-c', 'shell /sbin/magisk su -c id'
    ) -Description 'Kitsune Android Shell authorization' -TimeoutSeconds 15 -AllowFailure
    return ((Test-CommandSuccess $result) -and $result.Text -cmatch '\Auid=0\(root\) [^\r\n]*\bcontext=u:r:magisk:s0\z')
}

function Ensure-KitsuneShellAuthorization {
    param([Parameter(Mandatory = $true)]$Context)

    if (-not (Test-SystemModeRunning -Context $Context)) {
        Write-Step 'Starting the first System Mode boot; the MuMu su daemon is already disabled'
        [void](Invoke-ColdBoot -Context $Context)
        Assert-Android12Guest $Context
        Wait-ForManagerAdb $Context
    } else {
        Write-Step 'Kitsune System Mode is already running on this boot'
    }
    # A resumed finalize can still have root ADB from its system-file gate.
    # Verify the real shell user's grant, never root's unconditional access.
    if ((Get-AdbIdentity $Context) -ceq '0') {
        [void](Invoke-Manager $Context @('adb','-v',$Context.Instance,'-c','unroot') -Description 'Restore Android Shell identity' -TimeoutSeconds 5 -AllowFailure)
        Wait-ForManagerAdb $Context
    }
    Launch-Kitsune -Context $Context

    Write-Host 'If Kitsune asks for Shell superuser access, choose Grant.'

    if (-not (Test-KitsuneShellAuthorization -Context $Context)) {
        Launch-Kitsune -Context $Context
        Write-Host ''
        Write-Host 'Kitsune is now running in System Mode.' -ForegroundColor Green
        Write-Host 'Open its Superuser tab and enable [SharedUID] Shell.'
        [void](Read-Host 'After the Shell switch is ON, press Enter')
        if (-not (Test-KitsuneShellAuthorization -Context $Context)) {
            throw 'Kitsune did not authorize [SharedUID] Shell. Enable the switch and rerun finalize.'
        }
    }
    Write-Step 'Verified Kitsune authorization for [SharedUID] Shell'
}

function Wait-ForStableMagiskDaemon {
    param([Parameter(Mandatory = $true)]$Context)

    $deadline = (Get-ClockMs) + 30 * 1000
    $consecutive = 0
    $lastCount = $null
    do {
        $daemonCountCommand = 'pidof magiskd | wc -w'
        $output = @(Invoke-RootShell -Context $Context -Command $daemonCountCommand -Phase 'Kitsune qualification' -OperationDeadline $deadline)
        $lastCount = $null
        if ($output.Count -eq 1 -and [string]$output[0] -match '\A\s*([0-9]+)\s*\z') { $lastCount = [int]$Matches[1] }
        if ($lastCount -eq 1) {
            $consecutive++
            if ($consecutive -ge 3) { return }
        } else {
            $consecutive = 0
        }
        Wait-UntilNextProbe $deadline 2000
    } while ((Get-ClockMs) -lt $deadline)
    throw "Kitsune daemon did not settle at exactly one magiskd process (last count: $lastCount)."
}

function Assert-QualifiedBoot {
    param(
        [Parameter(Mandatory = $true)]$Context,
        [Parameter(Mandatory = $true)][int]$BootNumber
    )

    $settings = Get-InstanceSettings -Context $Context
    if ([string]$settings.root_permission -ne 'false' -or
        [string]$settings.system_disk_readonly -ne 'false') {
        throw "Qualification requires MuMu vendor root off and system writable. Settings: $($settings | ConvertTo-Json -Compress)"
    }
    Assert-ExactKitsunePackage -Context $Context
    if (-not (Test-KitsuneShellAuthorization -Context $Context)) {
        throw "Android Shell could not obtain Magisk root on qualification boot $BootNumber."
    }

    $sanitizeOutput = @(Invoke-RootShell -Context $Context -Command "$script:RemoteSanitizer all" -Phase 'Kitsune qualification')
    if ($sanitizeOutput -cnotcontains 'SANITIZE_OK mode=all recovery=/data/local/tmp/mumu-magisk-vendor-backup') {
        throw 'The collision sanitizer did not report a successful all-mode result.'
    }

    $command = 'test "$(/sbin/magisk -V)" = 31000; test "$(readlink /system/bin/su)" = ./magisk; test ! -e /system/xbin/su; test "$(id -Z)" = u:r:magisk:s0; if ps -A | awk ''$NF == "mu_bak" { found=1 } END { exit found ? 0 : 1 }''; then exit 71; fi; if dmesg 2>/dev/null | grep -q ''hit do_open_execat''; then exit 72; fi; echo QUALIFICATION_GUEST_OK'
    $output = @(Invoke-RootShell -Context $Context -Command $command -Phase 'Kitsune qualification')
    if ($output -notcontains 'QUALIFICATION_GUEST_OK') {
        throw "Guest qualification failed on boot $BootNumber."
    }
    Wait-ForStableMagiskDaemon -Context $Context
    Write-Step "Qualification boot $BootNumber passed"
}

function Get-AllInstanceInfo {
    param([Parameter(Mandatory = $true)]$Context)
    $map = Get-ProcessIndex $Context (Get-MuMuProcessSnapshot)
    $byIndex = @{}
    # One read-only manager inventory can resolve missing/stale process
    # metadata without issuing shell commands to any unselected guest.
    if ($Context.Manager) {
        $query = Invoke-Manager $Context @('info','-v','all') -TimeoutSeconds 8 -AllowFailure
        if (Test-CommandSuccess $query) {
            $state = Convert-ManagerJson $query 'MuMu inventory'
            $rows = if ($state.PSObject.Properties['index']) { $state } else { $state.PSObject.Properties.Value }
            foreach ($row in $rows) {
                if ([string]$row.index -notmatch '^[0-9]+$') { continue }
                if ($byIndex.ContainsKey([string]$row.index)) { throw "Ambiguous Manager index $($row.index)" }
                $byIndex[[string]$row.index] = $row
            }
        }
    }
    foreach ($item in (Get-DiskInstances $Context | Sort-Object { [int]$_.index })) {
        $info = Get-RuntimeInfo $Context $item $map -SelectionOnly
        $row = $byIndex[$item.index]
        if ($row -and $row.is_process_started -is [bool] -and $row.is_android_started -is [bool]) {
            if ($row.is_process_started -or $row.is_android_started) {
                $info.is_process_started = $true
            } elseif ($row.info_source -eq 'rpc') {
                $info.is_process_started = $false
                $info.headless_pid = $info.pid = 0
            }
            $byIndex.Remove($item.index)
        }
        $info
    }
    foreach ($row in $byIndex.Values) {
        if ($row.is_process_started -or $row.is_android_started) {
            throw "Running index $($row.index) has no matching instance folder. Select --instance explicitly."
        }
    }
}

function Get-LastLaunchedInstanceFromLogs {
    param([Parameter(Mandatory = $true)]$Context)

    if ([string]::IsNullOrWhiteSpace($env:APPDATA)) { return $null }
    $userFolder = if ([string]$Context.Install.edition -eq 'chinese') { 'MuMuPlayer' } else { 'MuMuPlayerGlobal' }
    $logRoot = Join-Path (Join-Path $env:APPDATA 'Netease') "$userFolder\logs"
    if (-not (Test-Path -LiteralPath $logRoot -PathType Container)) { return $null }

    $logs = @(Get-ChildItem -LiteralPath $logRoot -Filter 'nx_main*.log' -File -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTimeUtc, Name -Descending)
    foreach ($log in $logs) {
        $lines = @(Get-Content -LiteralPath $log.FullName -Tail 10000 -ErrorAction SilentlyContinue)
        for ($lineIndex = $lines.Count - 1; $lineIndex -ge 0; $lineIndex--) {
            if ([string]$lines[$lineIndex] -match 'Launch player, cmd:.*index:\s*(\d+)') {
                return $Matches[1]
            }
        }
    }
    return $null
}

function Resolve-TargetInstance {
    param([Parameter(Mandatory = $true)]$Context)

    $instances = @(Get-AllInstanceInfo -Context $Context)
    $android12 = @($instances | Where-Object { [string]$_.android_version -eq '12.0' })
    if ($android12.Count -eq 0) { throw 'No MuMu Android 12 instance was found.' }

    $active = @($instances | Where-Object {
        [bool]$_.is_process_started -or [bool]$_.is_android_started -or [int]$_.headless_pid -gt 0
    })
    if ($active.Count -gt 0) {
        $ranked = @($active | Sort-Object started, last_launch_timestamp, created_timestamp, @{Expression={ [int]$_.index }} -Descending)
        $selected = $ranked[0]
        if ([string]$selected.android_version -ne '12.0') {
            throw "The most recently started MuMu instance is $($selected.name) (index $($selected.index)), but it uses Android $($selected.android_version). This workflow currently supports Android 12 only."
        }
        Write-Step "Auto-selected most recently started instance $($selected.index): $($selected.name)"
        return [string]$selected.index
    }

    $timestamped = @($instances | Where-Object { [int64]$_.last_launch_timestamp -gt 0 } |
        Sort-Object last_launch_timestamp, created_timestamp, @{Expression={ [int]$_.index }} -Descending)
    if ($timestamped.Count -gt 0 -and ($timestamped.Count -eq 1 -or $timestamped[0].last_launch_timestamp -ne $timestamped[1].last_launch_timestamp)) {
        $selected = $timestamped[0]
        if ([string]$selected.android_version -ne '12.0') {
            throw "The most recently launched MuMu instance is $($selected.name) (index $($selected.index)), but it uses Android $($selected.android_version). This workflow currently supports Android 12 only."
        }
        Write-Step "Auto-selected most recently launched instance $($selected.index): $($selected.name)"
        return [string]$selected.index
    }

    $lastLaunched = Get-LastLaunchedInstanceFromLogs -Context $Context
    if ($lastLaunched) {
        $selected = @($instances | Where-Object { [string]$_.index -eq [string]$lastLaunched }) | Select-Object -First 1
        if ($selected -and [string]$selected.android_version -ne '12.0') {
            throw "The most recently launched MuMu instance is $($selected.name) (index $($selected.index)), but it uses Android $($selected.android_version). This workflow currently supports Android 12 only."
        }
        if ($selected) {
            Write-Step "Auto-selected most recently launched instance $($selected.index): $($selected.name)"
            return [string]$selected.index
        }
    }

    if ($android12.Count -eq 1) {
        Write-Step "Auto-selected the only Android 12 instance $($android12[0].index): $($android12[0].name)"
        return [string]$android12[0].index
    }

    Write-Host 'Choose the Android 12 instance to modify:'
    foreach ($candidate in $android12 | Sort-Object { [int]$_.index }) {
        Write-Host "  $($candidate.index): $($candidate.name)"
    }
    $choice = (Read-Host 'Instance number').Trim()
    if ($choice -notmatch '^\d+$' -or -not @($android12 | Where-Object { [string]$_.index -eq $choice })) {
        throw "'$choice' is not one of the listed Android 12 instances."
    }
    return $choice
}

function Assert-ManagerIdentity {
    param($Context)
    [void](Get-SelectedInstance $Context -Refresh)
    if (-not (Get-ManagerRuntime $Context)) {
        throw "Manager and disk disagree for instance $($Context.Instance). Refusing changes."
    }
}

function New-Context {
    $install = Resolve-MuMuInstall
    $manager = Resolve-MuMuManager -InstallRoot ([string]$install.install_root)
    $context = [pscustomobject]@{
        Install  = $install
        Manager  = $manager
        Instance = [string]$script:Options.Instance
    }
    if ([string]::IsNullOrWhiteSpace($context.Instance)) {
        $context.Instance = Resolve-TargetInstance -Context $context
        $script:Options.Instance = $context.Instance
    }
    Assert-ManagerIdentity $context
    $selected = $context.Selected
    Write-Step "Target $($context.Install.install_root), index $($selected.index) ($($selected.name))"
    return $context
}

function Invoke-BasePathRepair {
    param($Context)
    Write-Step 'Checking MuMu engine/base paths before launch'
    foreach ($basePath in (Invoke-ConfigHelper 'RepairBasePaths' $Context.Install)) {
        Write-Step "Base $($basePath.base_name): $($basePath.status)"
    }
}

function Assert-Android12Guest {
    param($Context)
    $sdk = Invoke-ManagerShell $Context 'getprop ro.build.version.sdk' -TimeoutSeconds 5
    if (-not (Test-CommandSuccess $sdk) -or $sdk.Text -notin @('31','32')) {
        throw "Android 12 or 12L required. The guest SDK probe returned '$($sdk.Text)'."
    }
}

function Assert-NoExistingSystemInstall {
    param([Parameter(Mandatory = $true)]$Context)

    $command = 'if test -e /system/etc/init/magisk || test -L /system/etc/init/magisk || test -e /system/etc/init/magisk.rc || test -L /system/etc/init/magisk.rc; then echo MUMU_SYSTEM_INSTALL_PRESENT; else echo MUMU_SYSTEM_INSTALL_ABSENT; fi'
    $result = Invoke-ManagerShell -Context $Context -Command $command -TimeoutSeconds 10 -AllowFailure
    if ($result.Output -contains 'MUMU_SYSTEM_INSTALL_PRESENT') {
        throw 'System Mode files already exist. Use Kitsune.bat finalize to finish installation, or qualify to verify an existing installation. Preparation has not changed MuMu root settings.'
    }
    if (-not (Test-CommandSuccess $result) -or $result.Text -cne 'MUMU_SYSTEM_INSTALL_ABSENT') {
        throw 'Could not check for an existing System Mode installation. Preparation has not changed MuMu root settings.'
    }
}

function Invoke-Prepare {
    Assert-Administrator
    [void](Assert-ExactKitsuneApk)
    $context = New-Context

    # Inspect with the existing settings before enabling vendor root. A stopped,
    # already-rooted instance must not regain the competing MuMu root provider.
    $info = Get-InstanceInfo -Context $context
    $checkedBase = $false
    if (-not $info.is_android_started) {
        Invoke-BasePathRepair $context
        $checkedBase = $true
        [void](Start-Instance $context)
    }
    Assert-Android12Guest $context
    Assert-NoExistingSystemInstall -Context $context
    $settings = Get-InstanceSettings $context
    if ([string]$settings.root_permission -ne 'true' -or [string]$settings.system_disk_readonly -ne 'false') {
        Stop-Instance $context
        if (-not $checkedBase) { Invoke-BasePathRepair $context }
        Assert-ManagerIdentity $context
        Set-InstanceSettings -Context $context -VendorRootEnabled $true
        [void](Start-Instance $context)
        Assert-Android12Guest $context
        Assert-NoExistingSystemInstall -Context $context
    }
    $scriptHash = Push-Sanitizer -Context $context
    $vendorHash = Get-VendorSuSha256 -Context $context
    Write-Step "Captured this build's MuMu vendor su SHA-256: $vendorHash"

    for ($attempt = 1; $attempt -le 2; $attempt++) {
        try {
            $prepareOutput = @(Invoke-VendorRootShell -Context $context -Command "$script:RemoteSanitizer prepare $vendorHash")
            break
        } catch {
            # An observed first-start race can leave the vendor daemon stopped
            # even though Manager's settings already read back correctly.
            if ($attempt -ne 1 -or $_.Exception.Message -notmatch 'SANITIZE_REFUSED: MuMu vendor root daemon did not start') { throw }
            Write-Step 'Vendor daemon did not settle. Retrying once after a clean cold boot.'
            Assert-ManagerIdentity $context
            [void](Invoke-ColdBoot $context)
            Assert-Android12Guest $context
            Assert-NoExistingSystemInstall $context
            if ((Push-Sanitizer $context) -cne $scriptHash -or (Get-VendorSuSha256 $context) -cne $vendorHash) {
                throw 'Helper or vendor identity changed after restart. Refusing recovery.'
            }
        }
    }
    if ($prepareOutput -cnotcontains 'SANITIZE_OK mode=prepare recovery=/data/local/tmp/mumu-magisk-vendor-backup') {
        throw 'Guest preparation did not finish successfully.'
    }

    Install-KitsuneApk -Context $context
    Ensure-KitsuneAppRoot -Context $context
    Write-Host ''
    Write-Host 'Preparation is complete and MuMu root is intentionally still ON.' -ForegroundColor Green
    Write-Host 'In the Kitsune window:'
    Write-Host '  1. Choose Install -> Direct Install (modify /system directly), then wait for Done.'
    Write-Host '  2. Leave Reboot untouched and return to this console.'
    Write-Host '     If Android closes Kitsune during an update, reopen it and finish Direct Install.'
    if ($script:Options.Action -eq 'Install') {
        Write-Host '  3. Confirm here to start the first System Mode boot.'
    } else {
        Write-Host '  3. Run: Kitsune.bat finalize'
    }
    Write-Host ''
    Write-Host "Verified APK SHA-256: $script:ExpectedApkSha256"
    Write-Host "Transferred sanitizer SHA-256: $scriptHash"
    return $context
}

function Invoke-QualificationBoots {
    param([Parameter(Mandatory = $true)]$Context)

    for ($boot = 1; $boot -le $script:Options.Boots; $boot++) {
        $style = $boot -eq $script:Options.Boots -and -not $script:Options.NoDebloat -and
            $script:Options.Action -in @('install','finalize','debloat')
        [void](Invoke-ColdBoot -Context $Context -StyleTitleBar:$style)
        Assert-Android12Guest $Context
        [void](Push-Sanitizer -Context $Context)
        Assert-QualifiedBoot -Context $Context -BootNumber $boot
    }
}

function Invoke-PrivacySetup {
    param([Parameter(Mandatory = $true)]$Context)

    Write-Step "Filtering MuMu promotions and reporting on instance $($Context.Instance)"
    try {
        Assert-ManagerIdentity $Context
        $upload = $script:Upload
        if (-not $upload -or $upload.Context -ne $Context -or $upload.Path -cne $script:RemoteSanitizer -or
            $upload.Hash -cnotmatch '\A[a-f0-9]{64}\z') { throw 'Missing verified guest helper.' }
        # Run once. Replaying a timed-out settings change could race its rollback.
        $command = 'p=' + $upload.Path + '; test ! -L "$p" && test "$(sha256sum "$p" | cut -d " " -f1)" = ' + $upload.Hash + ' && exec "$p" privacy 2>&1'
        $result = Invoke-ManagerShell $Context ('/system/bin/su -c ' + (ConvertTo-ShellSingleQuoted $command)) -TimeoutSeconds 60 -AllowFailure
        if (-not (Test-CommandSuccess $result) -or $result.ErrorText -or
            $result.Text -cnotmatch '\APRIVACY_OK hosts=(filtered|custom) store=(disabled|unchanged) accelerator=(disabled|unchanged|preserved) usage=(restricted|unchanged)\z') {
            throw "Privacy verification failed (exit $($result.ExitCode)). $($result.Text) $($result.ErrorText)"
        }
        $hostsState, $storeState, $accState, $usageState = $Matches[1], $Matches[2], $Matches[3], $Matches[4]
        if ($hostsState -eq 'custom') { Write-Warning 'Preserved a custom Android hosts file. MuMu domain rules were skipped.' }
        Write-Step "MuMu domains $hostsState, Store $storeState, accelerator $accState, launcher usage access $usageState."
    } catch {
        throw "Kitsune passed qualification. Privacy setup was incomplete. Retry with Kitsune.bat debloat --edition $($Context.Install.edition) --instance $($Context.Instance). $($_.Exception.Message)"
    }
    try {
        $startup = Invoke-ConfigHelper 'StartupPrivacy' $Context.Install
        Write-Step "Windows startup ad cache for MuMu $($Context.Install.edition): $startup."
    } catch {
        Write-Warning "Could not update MuMu's Windows startup ad cache. $($_.Exception.Message)"
    }
    # Do not make shared changes from a redirected test profile.
    if ($env:APPDATA -ne [Environment]::GetFolderPath('ApplicationData')) {
        Write-Step 'Redirected Windows profile. Skipping shared player and shortcut settings.'
        return
    }
    try {
        $style = Get-VerifiedTitleBarStyle
        $windows = @{
            Player = Get-MuMuWindowLaunch $Context -VerifiedStyle $style
            Main = Get-MuMuWindowLaunch $Context -ManagerWindow -VerifiedStyle $style
            StyleBytes = $style.Bytes
            Instance = $Context.Instance
            AllPlayerWindows = $script:Options.AllPlayerWindows
            Restore = $false
        }
        Assert-ManagerIdentity $Context
        $appearance = Invoke-ConfigHelper 'TitleBar' $Context.Install $windows
        Write-Step "MuMu title bar: $appearance"
    } catch {
        Write-Warning "Could not save the MuMu title bar preference. $($_.Exception.Message)"
    }
}

function Invoke-Finalize {
    param($Context)
    Assert-Administrator
    if (-not $Context) { $Context = New-Context }
    else { Assert-ManagerIdentity $Context }
    [void](Start-Instance $Context)
    Assert-Android12Guest $Context
    [void](Push-Sanitizer -Context $context)

    Write-Step 'Verifying the direct-system install before disabling MuMu root'
    try {
        Assert-SystemInstallComplete -Context $context
    } catch {
        Launch-Kitsune -Context $context
        throw
    }

    # Keep the vendor daemon available throughout preparation and UI installation.
    # Disabling it earlier strands users who reboot before Direct Install completes.
    $command = "$script:RemoteSanitizer init-only"
    try {
        $disableOutput = @(Invoke-VendorRootShell -Context $context -Command $command)
    } catch {
        $disableOutput = @(Invoke-RootShell -Context $context -Command $command -Phase 'Kitsune finalize')
    }
    if ($disableOutput -cnotcontains 'SANITIZE_OK mode=init-only recovery=/data/local/tmp/mumu-magisk-vendor-backup') {
        throw 'Vendor daemon preparation did not pass verification. MuMu root has not been disabled.'
    }

    Ensure-KitsuneShellAuthorization -Context $context
    Stop-Instance -Context $context
    Set-InstanceSettings -Context $context -VendorRootEnabled $false
    Invoke-QualificationBoots -Context $context
    if (-not $script:Options.NoDebloat) { Invoke-PrivacySetup $context }
    Write-Host ''
    Write-Host "Kitsune $script:ExpectedVersionName is qualified on instance $($context.Instance)." -ForegroundColor Green
    Write-Host 'MuMu vendor root is OFF, the system disk remains writable, and the vendor collision checks passed.'
}

function Invoke-Qualify {
    Assert-Administrator
    $context = New-Context
    $settings = Get-InstanceSettings -Context $context
    if ([string]$settings.root_permission -ne 'false' -or [string]$settings.system_disk_readonly -ne 'false') {
        throw 'Qualification requires MuMu root off and system writable. Run finalize after the direct-system install.'
    }
    Invoke-QualificationBoots -Context $context
    if ($script:Options.Action -eq 'debloat') { Invoke-PrivacySetup $context }
    Write-Host "Qualified $($script:Options.Boots) cold boot(s) for instance $($context.Instance)." -ForegroundColor Green
}

function Invoke-Install {
    if (-not $script:Options.NoDebloat) {
        Write-Step 'After root verification, the installer will reduce MuMu ads and reporting, including cached startup ads for this edition.'
    }
    $target = Invoke-Prepare
    if (-not $script:Options.NoDebloat) {
        Write-Host 'Enter sets up MuMu shortcuts without the trial button.'
        Write-Host 'Type HIDE for all Android 12 launches in this edition, including Multi-Instance Manager.'
        Write-Host 'HIDE can also hide Phone Model, Lineup Assistant and Game Tool Collection in the player toolbar.'
    }
    $answer = Read-Host 'After Direct Install says Done, press Enter'
    if ($null -eq $answer) { throw 'No interactive confirmation. Run finalize after Direct Install finishes.' }
    $script:Options.AllPlayerWindows = -not $script:Options.NoDebloat -and $answer.Trim() -eq 'HIDE'
    Invoke-Finalize -Context $target
}

function Restore-MuMuAppearance {
    Assert-Administrator
    $install = Resolve-MuMuInstall
    $windows = @{
        Player = @{ FileName = [IO.Path]::Combine($install.install_root,'nx_device\12.0\shell\MuMuNxDevice.exe') }
        Main = @{ FileName = [IO.Path]::Combine($install.install_root,'nx_main\MuMuNxMain.exe') }
        AllPlayerWindows = $false
        Restore = $true
    }
    Write-Step (Invoke-ConfigHelper 'TitleBar' $install $windows)
}

function Open-MuMuManager {
    $install = Resolve-MuMuInstall
    $context = [pscustomobject]@{ Install=$install; Manager=(Resolve-MuMuManager $install.install_root) }
    $launch = Get-MuMuWindowLaunch $context -ManagerWindow
    $running = @(Get-Process -Name MuMuNxMain -ErrorAction SilentlyContinue)
    try {
        foreach ($process in $running) {
            if ($process.Path -eq $launch.FileName) {
                Write-Step 'The manager is already running. Exit it from the system tray, then run manager again.'
                return
            }
        }
    } finally { foreach ($process in $running) { $process.Dispose() } }
    Start-MuMuWindow $launch
}

function Show-Help {
    Write-Host @'
Usage:
  Kitsune.bat install  [--instance INDEX] [--edition global|chinese] [--boots 1..5]
  Kitsune.bat prepare  [--instance INDEX] [--edition global|chinese]
  Kitsune.bat finalize [--instance INDEX] [--edition global|chinese] [--boots 1..5]
  Kitsune.bat qualify  [--instance INDEX] [--edition global|chinese] [--boots 1..5]
  Kitsune.bat debloat  [--instance INDEX] [--edition global|chinese] [--boots 1..5]
  Kitsune.bat play     [--instance INDEX] [--edition global|chinese]
  Kitsune.bat manager  [--edition global|chinese]
  Kitsune.bat restore-ui [--edition global|chinese]

Actions:
  install   Run prepare and finalize from one .bat command, pausing for the in-app step.
            Enter sets up MuMu shortcuts. At that same prompt, HIDE also removes
            the trial button from Android 12 players opened by the manager.
            This can hide Phone Model, Lineup Assistant and Game Tool Collection.
  prepare   Repair verified MuMu base paths, enable MuMu root + writable system,
            capture vendor su, install the exact v31 APK, and verify the app has root.
  finalize  Verify Direct Install, authorize Shell on the first System Mode boot,
            then turn MuMu root off, qualify a clean cold boot and apply privacy settings.
  qualify   Repeat root-off cold-boot collision checks without changing root settings.
  debloat   Qualify an existing installation, then limit MuMu ads and reporting.
            Disables the bundled Store and an unused factory MuMu accelerator.
            Keeps Android DNS, custom hosts files and game ad services unchanged.
            Disables cached Windows startup campaigns across the selected edition.
            Styles matching per-user shortcuts for the manager and selected player.
  play      Open an Android 12 player with the trial button hidden for this launch.
  manager   Open the Windows manager with the same title bar style.
            Exit the target window first. These actions do not install or change root.
  restore-ui  Restore the original toolbar on the next launch without changing root.

Options:
  --instance INDEX       Optional override. By default, use the last/current MuMu instance.
  --edition VALUE        auto (default), global, or chinese.
  --install-root PATH    Use a specific MuMu install root.
  --boots N              Qualification cold boots, 1 to 5 (default: 1).
  --no-debloat           Skip privacy changes during install or finalize.
  --apk PATH             Alternate path to the exact verified v31.0-25fa2159 APK.
  --guest-script PATH    Test/development override for the checked-in guest sanitizer.

The script does not patch a Windows kernel image, add antivirus exclusions, download
code at runtime, or remove an unknown guest binary. Vendor client removal is allowed
only when it matches the SHA-256 captured from that instance during prepare.
'@
}

function Invoke-Main {
    Read-Arguments @args
    switch ($script:Options.Action) {
        'Help' { Show-Help; return }
        'Install' { Invoke-Install; return }
        'Prepare' { [void](Invoke-Prepare); return }
        'Finalize' { Invoke-Finalize; return }
        'Qualify' { Invoke-Qualify; return }
        'Debloat' { Invoke-Qualify; return }
        'Play' { [void](Start-Instance -Context (New-Context) -StyleTitleBar -MaxAttempts 1); return }
        'Manager' { Open-MuMuManager; return }
        'Restore-ui' { Restore-MuMuAppearance; return }
        default { throw "Unknown action '$($script:Options.Action)'. Use --help to list available actions." }
    }
}

try {
    try { Invoke-Main @args }
    finally {
        if ($script:Upload) {
            try {
                $upload = $script:Upload
                Assert-ManagerIdentity $upload.Context
                $cleanup = 'p=' + $upload.Path + '; test ! -L "$p" && test "$(sha256sum "$p" | cut -d " " -f1)" = ' + $upload.Hash + ' && rm "$p" && echo CLEAN'
                $cleaned = Invoke-ManagerShell $upload.Context $cleanup -TimeoutSeconds 5
                if ($cleaned.Text -cne 'CLEAN') { throw 'Removal was not confirmed.' }
            } catch { Write-Warning "Could not remove the verified helper at $($upload.Path). $_" }
        }
    }
    exit 0
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    if ($env:MUMU_DEBUG) { [Console]::Error.WriteLine($_.ScriptStackTrace) }
    exit 1
}
