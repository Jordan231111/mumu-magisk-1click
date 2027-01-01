$ErrorActionPreference = 'Stop'

$script:Options = @{
    Action       = 'Setup'
    Edition      = 'auto'
    DryRun       = $false
    NoKill       = $false
    InstallRoot  = $null
    RegistryRoot = $null
    UserDataRoot = $null
    ClassesRoot  = $null
    OutputPath   = $null
    MetadataPath = $null
    Json         = $false
}

$script:AssociationBackupValueName = 'mumu_magisk_1click_backup_default'

$script:Editions = @{
    global = [pscustomobject]@{
        Name             = 'Global'
        KeyName          = 'MuMuPlayerGlobal-12.0'
        FolderName       = 'MuMuPlayerGlobal-12.0'
        UserConfigFolder = 'MuMuPlayerGlobal'
        ClassPrefix      = 'MuMuPlayerGlobal'
    }
    chinese = [pscustomobject]@{
        Name             = 'Chinese'
        KeyName          = 'MuMuPlayer-12.0'
        FolderName       = 'MuMuPlayer-12.0'
        UserConfigFolder = 'MuMuPlayer'
        ClassPrefix      = 'MuMuPlayer'
    }
}

function Read-Arguments {
    $seen = @{}
    $help = $false
    for ($i = 0; $i -lt $args.Count; $i++) {
        $arg = [string]$args[$i]
        $option = ([string]$args[$i]).TrimStart('-').ToLowerInvariant()
        if (-not ([string]$args[$i]).StartsWith('-')) { $option = 'action' }
        if ($seen[$option]) { throw "Duplicate argument: $option" }
        $seen[$option] = $true
        if ($option -in @('edition','install-root','registry-root','user-data-root','classes-root','output','metadata','instance','boots','apk','guest-script') -and
            ($i + 1 -ge $args.Count -or [string]::IsNullOrWhiteSpace([string]$args[$i + 1]) -or [string]$args[$i + 1] -match '^-')) {
            throw "Missing value for --$option."
        }
        switch -Regex ($arg) {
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
            '^-{1,2}install-root$' {
                if ($i + 1 -ge $args.Count) { throw 'Missing value for install-root.' }
                $i++
                $script:Options.InstallRoot = [string]$args[$i]
                continue
            }
            '^-{1,2}registry-root$' {
                if ($i + 1 -ge $args.Count) { throw 'Missing value for registry-root.' }
                $i++
                $script:Options.RegistryRoot = [string]$args[$i]
                continue
            }
            '^-{1,2}user-data-root$' {
                if ($i + 1 -ge $args.Count) { throw 'Missing value for user-data-root.' }
                $i++
                $script:Options.UserDataRoot = [string]$args[$i]
                continue
            }
            '^-{1,2}classes-root$' {
                if ($i + 1 -ge $args.Count) { throw 'Missing value for classes-root.' }
                $i++
                $script:Options.ClassesRoot = [string]$args[$i]
                continue
            }
            '^-{1,2}output$' {
                if ($i + 1 -ge $args.Count) { throw 'Missing value for output.' }
                $i++
                $script:Options.OutputPath = [string]$args[$i]
                continue
            }
            '^-{1,2}metadata$' {
                if ($i + 1 -ge $args.Count) { throw 'Missing value for metadata.' }
                $i++
                $script:Options.MetadataPath = [string]$args[$i]
                continue
            }
            '^-{1,2}dry-run$' {
                $script:Options.DryRun = $true
                continue
            }
            '^-{1,2}no-kill$' {
                $script:Options.NoKill = $true
                continue
            }
            '^-{1,2}json$' {
                $script:Options.Json = $true
                continue
            }
            '^-{1,2}help$' {
                $help = $true
                continue
            }
            default {
                if ($arg.StartsWith('-')) {
                    throw "Unknown argument: $arg"
                }
                $script:Options.Action = $arg
            }
        }
    }

    if ($help) { $script:Options.Action = 'Help' }
    $script:Options.Action = ([string]$script:Options.Action).ToLowerInvariant()
    if ($script:Options.UserDataRoot) {
        $script:Options.UserDataRoot = Assert-LocalPath ($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($script:Options.UserDataRoot))
    }

    switch ($script:Options.Edition) {
        'g' { $script:Options.Edition = 'global' }
        'cn' { $script:Options.Edition = 'chinese' }
    }

    $validEditions = @('auto', 'global', 'chinese', 'all')
    if ($validEditions -notcontains $script:Options.Edition) {
        throw "Invalid edition '$($script:Options.Edition)'. Use auto, global, chinese, or all."
    }
}

function Write-Log {
    param([string]$Message)
    if (-not $script:Options.Json) {
        Write-Host $Message
    }
}

function Write-JsonResult {
    param($Value)
    $json = if ($Value -is [array] -and $Value.Count -eq 0) { '[]' } else { $Value | ConvertTo-Json -Depth 100 }
    # Windows PowerShell pipes may use an OEM code page. JSON escapes are
    # lossless for Unicode paths (including UTF-16 surrogate pairs).
    if ($json -match '[^\x00-\x7f]') {
        $json = [regex]::Replace($json, '[^\x00-\x7f]', { param($m) '\u{0:x4}' -f [int][char]$m.Value })
    }
    [Console]::Out.WriteLine($json)
}

function Get-UninstallRoots {
    if ($script:Options.RegistryRoot) {
        return @($script:Options.RegistryRoot)
    }

    return @(
        'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
        'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall'
    )
}

function Get-NeteaseRoots {
    return @(
        'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Netease',
        'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Netease'
    )
}

function Get-UserDataRoot {
    if ($script:Options.UserDataRoot) {
        return $script:Options.UserDataRoot
    }

    if ([string]::IsNullOrWhiteSpace($env:APPDATA)) {
        return $null
    }

    return Join-ChildPath -Path $env:APPDATA -Child 'Netease'
}

function Get-ClassesRoot {
    if ($script:Options.ClassesRoot) {
        return $script:Options.ClassesRoot
    }

    return 'Registry::HKEY_CURRENT_USER\Software\Classes'
}

function Join-ChildPath {
    param(
        [string]$Path,
        [string]$Child
    )
    return [System.IO.Path]::Combine($Path, $Child)
}

function Normalize-PathCandidate {
    param([string]$Candidate)

    if ([string]::IsNullOrWhiteSpace($Candidate)) {
        return $null
    }

    $expanded = [Environment]::ExpandEnvironmentVariables($Candidate.Trim())
    $expanded = $expanded.Trim('"')
    if ([string]::IsNullOrWhiteSpace($expanded)) {
        return $null
    }

    return $expanded
}

function Get-PathFragments {
    param(
        [string]$Candidate,
        $EditionInfo
    )

    $fragments = New-Object System.Collections.Generic.List[string]
    $normalized = Normalize-PathCandidate $Candidate
    if ($normalized) {
        [void]$fragments.Add($normalized)
    }

    $folderPattern = [regex]::Escape($EditionInfo.FolderName)
    $matches = [regex]::Matches($Candidate, "([A-Za-z]:\\[^`"']*?$folderPattern)", 'IgnoreCase')
    foreach ($match in $matches) {
        if ($match.Groups.Count -gt 1) {
            [void]$fragments.Add($match.Groups[1].Value)
        }
    }

    return $fragments
}

function Resolve-InstallRootCandidate {
    param(
        [string]$Candidate,
        $EditionInfo
    )

    foreach ($fragment in (Get-PathFragments -Candidate $Candidate -EditionInfo $EditionInfo)) {
        $start = Normalize-PathCandidate $fragment
        if (-not $start) { continue }

        if ($start -notmatch '^[A-Za-z]:\\') { continue }
        if ($start -match '^(.+?\.exe)(?:"|,|\s|$)') { $start = $Matches[1] }
        if ($start -match '["<>|?*]' -or (-not [IO.Directory]::Exists($start) -and -not [IO.File]::Exists($start))) { continue }
        if ([IO.File]::Exists($start)) {
            $start = [System.IO.Path]::GetDirectoryName($start)
        }

        $current = $start
        for ($i = 0; $i -lt 8 -and -not [string]::IsNullOrWhiteSpace($current); $i++) {
            if ($current.Length -le 3) { break }
            $vmsPath = Join-ChildPath -Path $current -Child 'vms'
            $nxMainPath = Join-ChildPath -Path $current -Child 'nx_main'
            $nxDevicePath = Join-ChildPath -Path $current -Child 'nx_device'
            $legacyShellPath = Join-ChildPath -Path $current -Child 'shell'
            if ((Test-Path -LiteralPath $vmsPath -PathType Container) -or
                ((Test-Path -LiteralPath $nxMainPath -PathType Container) -and
                 (Test-Path -LiteralPath $nxDevicePath -PathType Container)) -or
                ((Test-Path -LiteralPath $legacyShellPath -PathType Container) -and
                 (Test-Path -LiteralPath $nxDevicePath -PathType Container))) {
                return [System.IO.Path]::GetFullPath($current).TrimEnd('\')
            }

            $parentInfo = [System.IO.Directory]::GetParent($current)
            $parent = $null
            if ($parentInfo) {
                $parent = $parentInfo.FullName
            }
            if ($parent -eq $current) {
                break
            }
            $current = $parent
        }
    }

    return $null
}

function Get-InstallConfigCandidates {
    param([string]$InstallRoot)

    $result = New-Object System.Collections.Generic.List[string]
    foreach ($relative in @('configs\main\install_config.json', 'configs\install_config.json')) {
        $path = Join-ChildPath -Path $InstallRoot -Child $relative
        if (Test-Path -LiteralPath $path -PathType Leaf) {
            [void]$result.Add($path)
        }
    }

    $nxDeviceRoot = Join-ChildPath -Path $InstallRoot -Child 'nx_device'
    if (Test-Path -LiteralPath $nxDeviceRoot -PathType Container) {
        foreach ($engine in (Get-ChildItem -LiteralPath $nxDeviceRoot -Directory -ErrorAction SilentlyContinue)) {
            $path = Join-ChildPath -Path $engine.FullName -Child 'configs\install_config.json'
            if (Test-Path -LiteralPath $path -PathType Leaf) {
                [void]$result.Add($path)
            }
        }
    }

    return @($result | Select-Object -Unique)
}

function Assert-LocalPath {
    param([string]$Path)
    if ($Path -notmatch '^[A-Za-z]:[\\/]' -or $Path.Substring(2) -match '[:*?"<>|]' -or
        $Path -match '[. ](?:[\\/]|$)') { throw "Expected an absolute local path without ambiguous components: $Path" }
    $full = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    if ($full.Length -le 3) { throw "A drive root is not a MuMu directory: $Path" }
    return $full
}

function Assert-NoLinks {
    param([string]$Path, [string]$StopAt)
    # Inspect the entire path, including junctions in intermediate directories.
    $current = [IO.Path]::GetFullPath($Path).TrimEnd('\')
    while ($current.Length -gt 3 -and $current -ne $StopAt) {
        $item = [IO.FileInfo]::new($current)
        $attributes = $item.Attributes
        if ([int]$attributes -ne -1 -and ($attributes -band [IO.FileAttributes]::ReparsePoint)) {
            throw "Refusing to follow a link or reparse point: $current"
        }
        $current = [IO.Path]::GetDirectoryName($current)
    }
}

function Resolve-MuMuVmsPath {
    param([string]$InstallRoot)
    Assert-NoLinks $InstallRoot
    $paths = @{}
    foreach ($configPath in (Get-InstallConfigCandidates -InstallRoot $InstallRoot)) {
        Assert-NoLinks $configPath $InstallRoot
        $config = Read-JsonFile $configPath
        if ($null -eq $config.engines) { continue }
        foreach ($entry in $config.engines.PSObject.Properties) {
            $engine = $entry.Value
            if ($engine.player.android_version -and [string]$engine.player.android_version -notmatch '^12(?:\.0)?$') { continue }
            if ($null -eq $engine.vms.install_dir) { continue }
            $dir = Normalize-PathCandidate $engine.vms.install_dir
            if (-not $dir) { throw "Invalid VMS path in $configPath" }
            if (-not [IO.Path]::IsPathRooted($dir)) { $dir = [IO.Path]::Combine($InstallRoot, $dir) }
            $full = Assert-LocalPath $dir
            if (-not $full.StartsWith($InstallRoot + '\', [StringComparison]::OrdinalIgnoreCase)) {
                throw "Configured VMS directory is outside this installation: $full"
            }
            Assert-NoLinks $full $InstallRoot
            if (-not [IO.Directory]::Exists($full)) { throw "Configured VMS directory is missing: $full" }
            $paths[$full] = $true
        }
    }
    if ($paths.Count -gt 1) { throw "Ambiguous Android 12 VMS directories at $InstallRoot." }
    if ($paths.Count -eq 1) { return @($paths.Keys)[0] }
    $fallback = [IO.Path]::Combine($InstallRoot, 'vms')
    Assert-NoLinks $fallback $InstallRoot
    if ([IO.Directory]::Exists($fallback)) { return $fallback }
}

function New-InstallObject {
    param(
        [string]$Edition,
        [string]$InstallRoot,
        [string]$DisplayVersion,
        [string]$Source
    )

    if (-not $InstallRoot) { return $null }

    $vmsPath = Resolve-MuMuVmsPath -InstallRoot $InstallRoot
    if ([string]::IsNullOrWhiteSpace($vmsPath)) {
        return $null
    }

    return [pscustomobject]@{
        edition        = $Edition
        edition_name   = $script:Editions[$Edition].Name
        install_root   = $InstallRoot
        vms_path       = $vmsPath
        display_version = $DisplayVersion
        source         = $Source
    }
}

function Add-InstallCandidate {
    param(
        [System.Collections.Generic.List[object]]$List,
        [string]$Edition,
        [string]$Candidate,
        [string]$DisplayVersion,
        [string]$Source
    )

    $editionInfo = $script:Editions[$Edition]
    if ($Source -eq 'install-root argument') {
        $root = Assert-LocalPath ($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Candidate))
        if (-not [IO.Directory]::Exists($root)) { throw "MuMu install directory does not exist: $root" }
    } else {
        $root = Resolve-InstallRootCandidate -Candidate $Candidate -EditionInfo $editionInfo
    }
    if (-not $root) { return }
    $root = Assert-LocalPath $root
    $leaf = [IO.Path]::GetFileName($root)
    if (($leaf -match '^MuMuPlayerGlobal(?:-|$)' -and $Edition -ne 'global') -or
        ($leaf -match '^MuMuPlayer(?:-|$)' -and $Edition -ne 'chinese')) { return }
    foreach ($existing in $List) {
        if ([string]::Equals($existing.install_root, $root, [StringComparison]::OrdinalIgnoreCase)) { return }
    }
    $install = New-InstallObject -Edition $Edition -InstallRoot $root -DisplayVersion $DisplayVersion -Source $Source
    if ($install) {
        [void]$List.Add($install)
    }
}

function Get-UninstallEntries {
    # Enumerate each uninstall key once per operation. Fetch additional values
    # only for potential MuMu entries and release registry handles promptly.
    foreach ($path in (Get-UninstallRoots)) {
        $root = Get-Item -LiteralPath $path -ErrorAction SilentlyContinue
        if (-not $root) { continue }
        if ($root -isnot [Microsoft.Win32.RegistryKey]) { throw "Expected an uninstall registry key: $path" }
        try {
            foreach ($name in $root.GetSubKeyNames()) {
                try { $entry = $root.OpenSubKey($name) }
                catch [UnauthorizedAccessException] { continue }
                catch [Security.SecurityException] { continue }
                if (-not $entry) { continue }
                try {
                    $description = "$name $($entry.GetValue('DisplayName'))"
                    if ($description -notmatch 'MuMu') { continue }
                    [pscustomobject]@{
                        edition = if ($description -match 'MuMu.*Global') { 'global' } else { 'chinese' }
                        version = $entry.GetValue('DisplayVersion')
                        source = "uninstall registry: $path\$name"
                        paths = @($entry.GetValue('InstallLocation'), $entry.GetValue('DisplayIcon'), $entry.GetValue('UninstallString'))
                    }
                } finally { $entry.Dispose() }
            }
        } finally { $root.Dispose() }
    }
}

function Get-InstallCandidatesForEdition {
    param([string]$Edition, [object[]]$Entries)

    $candidates = New-Object System.Collections.Generic.List[object]
    $editionInfo = $script:Editions[$Edition]

    if ($script:Options.InstallRoot) {
        Add-InstallCandidate -List $candidates -Edition $Edition -Candidate $script:Options.InstallRoot -DisplayVersion $null -Source 'install-root argument'
        return $candidates
    }

    foreach ($entry in $Entries) {
        if ($entry.edition -ne $Edition) { continue }
        foreach ($value in $entry.paths) {
            if ($value -isnot [string] -or -not $value) { continue }
            Add-InstallCandidate -List $candidates -Edition $Edition -Candidate $value -DisplayVersion $entry.version -Source $entry.source
        }
    }

    if ($script:Options.RegistryRoot) {
        return $candidates
    }

    foreach ($root in (Get-NeteaseRoots)) {
        if (-not (Test-Path -LiteralPath $root)) { continue }

        $items = New-Object System.Collections.Generic.List[object]
        [void]$items.Add((Get-Item -LiteralPath $root -ErrorAction SilentlyContinue))
        foreach ($child in (Get-ChildItem -LiteralPath $root -Recurse -ErrorAction SilentlyContinue)) {
            [void]$items.Add($child)
        }

        foreach ($item in $items) {
            if ($null -eq $item) { continue }
            $props = Get-ItemProperty -LiteralPath $item.PSPath -ErrorAction SilentlyContinue
            foreach ($property in $props.PSObject.Properties) {
                if ($property.Name -match '^PS') { continue }
                $description = "$($item.Name) $($property.Value)"
                if ($property.Value -is [string] -and $description -match 'MuMu' -and
                    (($description -match 'MuMu.*Global') -eq ($Edition -eq 'global'))) {
                    Add-InstallCandidate -List $candidates -Edition $Edition -Candidate $property.Value -DisplayVersion $null -Source "Netease registry: $($item.PSPath)"
                }
            }
        }
    }

    foreach ($drive in [System.IO.DriveInfo]::GetDrives()) {
        if ($drive.DriveType -ne [System.IO.DriveType]::Fixed -or -not $drive.IsReady) {
            continue
        }

        foreach ($programFolder in @('Program Files', 'Program Files (x86)')) {
            $candidate = [System.IO.Path]::Combine($drive.RootDirectory.FullName, $programFolder, 'Netease', $editionInfo.FolderName)
            Add-InstallCandidate -List $candidates -Edition $Edition -Candidate $candidate -DisplayVersion $null -Source 'fallback Program Files\Netease path'
        }
    }

    return $candidates
}

function Select-UniqueInstalls {
    param([object[]]$Candidates)

    $seen = @{}
    $result = New-Object System.Collections.Generic.List[object]
    foreach ($candidate in $Candidates) {
        if ($null -eq $candidate) { continue }
        $key = ([string]$candidate.install_root).TrimEnd('\').ToLowerInvariant()
        if (-not $seen.ContainsKey($key)) {
            $seen[$key] = $true
            [void]$result.Add($candidate)
        }
    }

    return $result | Sort-Object @{Expression={ if ($_.edition -eq 'global') { 0 } else { 1 } }}, install_root
}

function Find-MuMuInstall {
    param([string]$Edition)

    $entries = if (-not $script:Options.InstallRoot) { @(Get-UninstallEntries) }
    if ($script:Options.InstallRoot -and $Edition -in @('auto', 'all')) {
        $leaf = [IO.Path]::GetFileName($script:Options.InstallRoot.TrimEnd('\','/'))
        if ($leaf -match '^MuMuPlayer(?:-|$)') { $Edition = 'chinese' }
        elseif ($leaf -notmatch '^MuMuPlayerGlobal(?:-|$)') {
            $resolved = Assert-LocalPath ($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($script:Options.InstallRoot))
            $vms = Resolve-MuMuVmsPath $resolved
            if ($vms -and [IO.Directory]::GetDirectories($vms,'MuMuPlayer-*').Length -and
                -not [IO.Directory]::GetDirectories($vms,'MuMuPlayerGlobal-*').Length) { $Edition = 'chinese' }
            else { $Edition = 'global' }
        }
    }
    if ($Edition -eq 'auto') {
        $globalInstalls = @(Select-UniqueInstalls -Candidates (Get-InstallCandidatesForEdition -Entries $entries -Edition 'global'))
        if ($globalInstalls.Count -gt 0) { return $globalInstalls }
        return @(Select-UniqueInstalls -Candidates (Get-InstallCandidatesForEdition -Entries $entries -Edition 'chinese'))
    }

    if ($Edition -eq 'all') {
        $all = New-Object System.Collections.Generic.List[object]
        foreach ($install in (Get-InstallCandidatesForEdition -Entries $entries -Edition 'global')) { [void]$all.Add($install) }
        foreach ($install in (Get-InstallCandidatesForEdition -Entries $entries -Edition 'chinese')) { [void]$all.Add($install) }
        return @(Select-UniqueInstalls -Candidates $all)
    }

    return @(Select-UniqueInstalls -Candidates (Get-InstallCandidatesForEdition -Entries $entries -Edition $Edition))
}

function Test-PathIsUnderRoot {
    param(
        [string]$Path,
        [string[]]$RootPrefixes
    )

    if ([string]::IsNullOrWhiteSpace($Path)) {
        return $false
    }

    foreach ($rootPrefix in $RootPrefixes) {
        if ($Path.StartsWith($rootPrefix, [System.StringComparison]::OrdinalIgnoreCase)) {
            return $true
        }
    }

    return $false
}

function Stop-MuMuProcesses {
    param([object[]]$Installs)
    $prefixes = @(foreach ($install in $Installs) { (Assert-LocalPath $install.install_root) + '\' })
    if (-not $prefixes.Count) { throw 'Cannot stop processes without a verified installation.' }
    # Use the same process object for the path check and stop. A name alone
    # never establishes ownership of another installation's player or VM.
    $processes = @(Get-Process -Name 'MuMu*','Nemu*' -ErrorAction SilentlyContinue)
    try {
        foreach ($process in $processes) {
            if (-not (Test-PathIsUnderRoot $process.Path $prefixes)) { continue }
            if ($process.ProcessName -match 'Updater|setup') { throw "Wait for $($process.ProcessName) to finish and retry." }
            if ($process.ProcessName -match 'NxDevice|Headless') {
                throw 'Shut down active MuMu guests in Multi-Instance Manager and retry. No virtual machine was force-stopped.'
            }
        }
        $services = Get-CimInstance Win32_Service -Filter "State <> 'Stopped'" -OperationTimeoutSec 10 -ErrorAction Stop
        foreach ($service in $services) {
            if ($service.Name -notmatch '^(?:MuMu|Nemu)[a-z0-9_.-]*$' -or $service.PathName -notmatch '^"?([^"]+?\.exe)(?:"|\s|$)') { continue }
            $exe = [IO.Path]::GetFullPath($Matches[1])
            if (-not (Test-PathIsUnderRoot $exe $prefixes)) { continue }
            Write-Log "Stopping service $($service.Name)"
            $controller = Get-Service -Name $service.Name -ErrorAction Stop
            try {
                if ($controller.Status -ne 'Stopped') {
                    if (@($controller.DependentServices | Where-Object Status -ne Stopped).Count) { throw "Close dependent services before stopping $($service.Name)." }
                    $controller.Stop()
                    $controller.WaitForStatus('Stopped', [TimeSpan]::FromSeconds(15))
                }
            } finally { $controller.Dispose() }
        }
        foreach ($process in $processes) {
            if (-not (Test-PathIsUnderRoot $process.Path $prefixes)) { continue }
            Write-Log "Stopping $($process.ProcessName) ($($process.Id))"
            try { Stop-Process -InputObject $process -Force -ErrorAction Stop }
            catch { if (-not $process.HasExited) { throw } }
            if (-not $process.WaitForExit(5000)) { throw "Could not stop $($process.ProcessName)." }
        }
    } finally { foreach ($process in $processes) { $process.Dispose() } }
}

function New-ChangePlan {
    return @{
        Files = [Collections.Generic.List[object]]::new()
        Registry = [Collections.Generic.List[object]]::new()
        Junctions = [Collections.Generic.List[object]]::new()
        Seen = @{}
    }
}

function Write-NewFile {
    param([string]$Path, [byte[]]$Bytes)
    $stream = [IO.File]::Open($Path, 'CreateNew', 'Write', 'None')
    try {
        $stream.Write($Bytes, 0, $Bytes.Length)
        $stream.Flush($true)
    } finally { $stream.Dispose() }
}

function Assert-FileUnchanged {
    param($Item)
    Assert-NoLinks $Item.Path
    if ($null -eq $Item.Original) {
        if ([IO.File]::Exists($Item.Path) -or [IO.Directory]::Exists($Item.Path)) { throw "Target appeared during preflight: $($Item.Path)" }
    } elseif (-not [Linq.Enumerable]::SequenceEqual([byte[]]$Item.Original, [IO.File]::ReadAllBytes($Item.Path))) {
        throw "File changed during preflight. Close MuMu and retry: $($Item.Path)"
    }
}

function Invoke-ChangePlan {
    param($Plan, [object[]]$Installs)
    if ($script:Options.DryRun -or -not ($Plan.Files.Count + $Plan.Registry.Count + $Plan.Junctions.Count)) { return }
    # Serialize commits from independent launchers in this logon session.
    # Optimistic byte checks below still detect writes by MuMu itself.
    $mutex = [Threading.Mutex]::new($false,'Local\MuMuMagisk1Click-FileCommit')
    $owned = $false
    try {
        try { $owned = $mutex.WaitOne(0) }
        catch [Threading.AbandonedMutexException] { $owned = $true }
        if (-not $owned) { throw 'Another update is writing files. Wait for completion and retry.' }
        Submit-ChangePlan $Plan $Installs
    } finally {
        if ($owned) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}

function Submit-ChangePlan {
    param($Plan,[object[]]$Installs)
    $applied = [Collections.Generic.List[object]]::new()
    $created = [Collections.Generic.List[object]]::new()
    $registry = [Collections.Generic.List[object]]::new()
    $complete = $false
    try {
        if ($Installs -and -not $script:Options.NoKill) { Stop-MuMuProcesses -Installs $Installs }
        foreach ($item in $Plan.Files) {
            Assert-FileUnchanged $item
            if ($item.Source) { continue }
            $item.Source = $item.Path + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
            Write-NewFile $item.Source $item.Bytes
            if ($item.Backup) {
                $backup = $item.Path + '.bak'
                Assert-NoLinks $backup
                $tmp = $item.Source + '.bak'
                try {
                    Write-NewFile $tmp $item.Original
                    [IO.File]::Move($tmp, $backup)
                } finally { if ([IO.File]::Exists($tmp)) { [IO.File]::Delete($tmp) } }
            }
        }
        foreach ($entry in $Plan.Junctions) {
            Assert-NoLinks $entry.actual_dir
            Assert-NoLinks $entry.expected_dir
            if (-not (Test-VdiImageFile "$($entry.actual_dir)\system.vdi")) { throw "Invalid VDI at $($entry.actual_dir)" }
            $null = New-Item -ItemType Junction -Path $entry.expected_dir -Target $entry.actual_dir -ErrorAction Stop
            $created.Add($entry)
            Assert-BaseJunction $entry.expected_dir $entry.actual_dir
            $entry.status = 'created-junction'
            $entry.changed = $true
        }
        foreach ($item in $Plan.Files) {
            Assert-FileUnchanged $item
            if ($null -ne $item.Original) {
                $item.Rollback = $item.Path + '.' + [guid]::NewGuid().ToString('N') + '.backup'
                try { [IO.File]::Replace($item.Source, $item.Path, $item.Rollback) }
                catch {
                    if ([IO.File]::Exists($item.Rollback)) { $applied.Add($item) }
                    throw
                }
            } else {
                [IO.File]::Move($item.Source, $item.Path)
            }
            $applied.Add($item)
        }
        foreach ($entry in $Plan.Registry) {
            $key = Get-Item -LiteralPath $entry.key
            if ($key.GetValue('', $null) -cne $entry.old_value -or
                $key.GetValue($script:AssociationBackupValueName, $null) -cne $entry.backup_value) {
                throw "Association changed during setup: $($entry.extension)"
            }
            $registry.Add($entry)
            if (-not $entry.restore) {
                Set-ItemProperty -LiteralPath $entry.key -Name $script:AssociationBackupValueName -Value $entry.old_value
            }
            Set-RegistryDefaultValue $entry.key $entry.new_value
            if ($entry.restore) { Remove-ItemProperty -LiteralPath $entry.key -Name $script:AssociationBackupValueName }
        }
        $complete = $true
    } finally {
        if (-not $complete) {
            for ($i = $registry.Count - 1; $i -ge 0; $i--) {
                $entry = $registry[$i]
                try {
                    $key = Get-Item -LiteralPath $entry.key
                    if ($key.GetValue('') -ceq $entry.new_value) { Set-RegistryDefaultValue $entry.key $entry.old_value }
                    if ($null -ne $entry.backup_value) {
                        Set-ItemProperty -LiteralPath $entry.key -Name $script:AssociationBackupValueName -Value $entry.backup_value
                    } elseif ($key.GetValue($script:AssociationBackupValueName, $null) -ceq $entry.old_value) {
                        Remove-ItemProperty -LiteralPath $entry.key -Name $script:AssociationBackupValueName
                    }
                } catch { [Console]::Error.WriteLine("Registry rollback failed at $($entry.key): $_") }
            }
            for ($i = $applied.Count - 1; $i -ge 0; $i--) {
                $item = $applied[$i]
                try {
                    Assert-NoLinks $item.Path
                    if ([IO.File]::Exists($item.Path) -and -not [Linq.Enumerable]::SequenceEqual([byte[]]$item.Bytes, [IO.File]::ReadAllBytes($item.Path))) {
                        throw 'Destination changed externally.'
                    }
                    if (-not $item.Rollback) { [IO.File]::Delete($item.Path) }
                    elseif ([IO.File]::Exists($item.Path)) {
                        [IO.File]::Replace($item.Rollback, $item.Path, [Management.Automation.Language.NullString]::Value)
                    } else { [IO.File]::Move($item.Rollback, $item.Path) }
                } catch { [Console]::Error.WriteLine("Rollback failed for $($item.Path). Preserve $($item.Rollback) for recovery. $_") }
            }
            for ($i = $created.Count - 1; $i -ge 0; $i--) {
                $entry = $created[$i]
                try {
                    Assert-BaseJunction $entry.expected_dir $entry.actual_dir
                    [IO.Directory]::Delete($entry.expected_dir)
                } catch { [Console]::Error.WriteLine("Check junction $($entry.expected_dir) manually. $_") }
            }
        }
        foreach ($item in $Plan.Files) {
            try {
                if ($item.Source -and [IO.File]::Exists($item.Source)) { [IO.File]::Delete($item.Source) }
                if ($complete -and $item.Rollback) { [IO.File]::Delete($item.Rollback) }
            } catch { [Console]::Error.WriteLine("Could not clean staging files for $($item.Path): $_") }
        }
    }
}

function Read-JsonFile {
    param([string]$Path, [byte[]]$Bytes)
    if ($null -eq $Bytes) { $Bytes = [IO.File]::ReadAllBytes($Path) }
    try {
        $text = [Text.UTF8Encoding]::new($false, $true).GetString($Bytes).TrimStart([char]0xFEFF)
        if ($text -notmatch '^\s*\{' -or $text -notmatch '\}\s*\z') { throw 'Expected a JSON object.' }
        if ($PSVersionTable.PSVersion -ge [version]'7.5') {
            $value = ConvertFrom-Json -InputObject $text -DateKind String
        } else {
            $value = ConvertFrom-Json -InputObject $text
        }
        if ($value -isnot [pscustomobject]) { throw 'Expected one JSON object.' }
        return $value
    } catch { throw "Invalid JSON in $Path. $($_.Exception.Message)" }
}

function Write-JsonFile {
    param([string]$Path, $Json, $Plan, [byte[]]$Original, [switch]$Backup)
    $standalone = $null -eq $Plan
    if ($standalone) {
        $Plan = New-ChangePlan
        $Original = [IO.File]::ReadAllBytes($Path)
    }
    $text = ConvertTo-Json -InputObject $Json -Depth 100 -WarningAction Stop
    $Plan.Files.Add(@{
        Path = $Path; Bytes = [Text.UTF8Encoding]::new($false, $true).GetBytes($text + [Environment]::NewLine)
        Original = $Original; Backup = $Backup.IsPresent
    })
    if ($standalone) { Invoke-ChangePlan $Plan }
}

function Invoke-JsonPatchFile {
    param([string]$Path, [scriptblock]$Patch, $Plan, [switch]$Required, [switch]$Restore)
    $standalone = $null -eq $Plan
    if ($standalone) { $Plan = New-ChangePlan }
    $backup = "$Path.bak"
    $source = if ($Restore) { $backup } else { $Path }
    $result = [pscustomobject]@{
        file=$Path; exists=$false; changed=$false; would_change=$false; changes=@(); missing_paths=@()
    }
    if ($Plan.Seen.ContainsKey($Path)) { return $result }
    $Plan.Seen[$Path] = $true
    Assert-NoLinks $source
    if (-not [IO.File]::Exists($source)) {
        if (($Required -and -not $Restore) -or [IO.Directory]::Exists($source)) { throw "Missing or invalid config file: $source" }
        return $result
    }
    $result.exists = $true
    $bytes = [IO.File]::ReadAllBytes($source)
    $json = Read-JsonFile $source $bytes
    try {
        $patchResult = & $Patch $json -CheckOnly:$Restore
        if ($Required -and $patchResult.missing_paths.Count) {
            throw "Missing required settings: $($patchResult.missing_paths -join ', ')"
        }
    } catch { throw "Cannot validate $source. $($_.Exception.Message)" }
    if ($Restore) {
        Assert-NoLinks $Path
        $original = $null
        if ([IO.File]::Exists($Path)) {
            $original = [IO.File]::ReadAllBytes($Path)
            if ([Linq.Enumerable]::SequenceEqual($original, $bytes)) { return $result }
        } elseif ([IO.Directory]::Exists($Path)) { throw "Restore path is a directory: $Path" }
        $Plan.Files.Add(@{ Path=$Path; Bytes=$bytes; Original=$original })
    } else {
        $result.changes = $patchResult.changes
        $result.missing_paths = $patchResult.missing_paths
        if (-not $result.changes.Count) { return $result }
        Assert-NoLinks $backup
        if ([IO.Directory]::Exists($backup)) { throw "Backup path is a directory: $backup" }
        $newBackup = -not [IO.File]::Exists($backup)
        if (-not $newBackup) {
            $saved = & $Patch (Read-JsonFile $backup) -CheckOnly
            if ($Required -and $saved.missing_paths.Count) { throw "Incomplete original backup: $backup" }
        }
        Write-JsonFile $Path $json $Plan $bytes -Backup:$newBackup
    }
    $result.would_change = $true
    $result.changed = -not $script:Options.DryRun
    if ($standalone) { Invoke-ChangePlan $Plan }
    return $result
}

function Get-PatchTargets {
    param([string]$Kind)
    # Store only immutable paths and desired values, never a parsed user file.
    if (-not $script:Settings) {
        $privacy = [ordered]@{
            'customer.apk_associate' = 'false'
            'customer.app_keptlive' = 'false'
            'customer.run_limitation' = 'false'
            'setting.other_setting.apk_association' = '0'
            'setting.other_setting.app_keptlive' = '0'
            'setting.other_setting.run_limitation' = '0'
        }
        $script:Settings = @{
            Customer = [ordered]@{
                'setting.other_setting.root_mode' = '1'
                'setting.disk_share.mode.choose' = 'disk_share.mode.writable'
            } + $privacy
            Privacy = $privacy
            Main = [ordered]@{
                'nxmain.setting.apk_association' = '0'
                'setting.apk_association' = '0'
                'setting.other_setting.apk_association' = '0'
            }
            Vm = [ordered]@{ 'system_vdi.sharable'='Writable'; 'vm.system_vdi.sharable'='Writable' }
            Shell = [ordered]@{ 'player.uu_remote.should_show'='false' }
        }
    }
    return $script:Settings[$Kind]
}

function Invoke-SettingPatch {
    param($Json, [string]$Kind, [switch]$CheckOnly)
    $targets = Get-PatchTargets $Kind
    $missing = [Collections.Generic.List[string]]::new()
    $found = 0
    $changes = @(foreach ($name in $targets.Keys) {
        $parent = $Json
        $property = $null
        foreach ($key in $name.Split('.')) {
            if ($parent -isnot [pscustomobject]) { $property = $null; break }
            $property = $parent.PSObject.Properties[$key]
            if (-not $property -or $property.Name -cne $key) { $property = $null; break }
            $parent = $property.Value
        }
        if (-not $property) {
            if ($Kind -eq 'Customer' -and $name -in @('setting.other_setting.root_mode','setting.disk_share.mode.choose')) {
                $missing.Add($name)
            }
            continue
        }
        $found++
        $old = $property.Value
        $new = $targets[$name]
        if ($old -is [bool] -and $new -in @('1','0','true','false')) { $new = $new -in @('1','true') }
        elseif (($old -is [int] -or $old -is [long]) -and $new -in @('1','0','true','false')) { $new = [int]($new -in @('1','true')) }
        elseif ($old -isnot [string]) { throw "Invalid value type for $name" }
        if (-not $CheckOnly -and $old -cne $new) {
            $property.Value = $new
            [pscustomobject]@{ path=$name; old_value=$old; new_value=$new }
        }
    })
    if ($Kind -eq 'Vm' -and -not $found) { $missing.Add('system_vdi.sharable or vm.system_vdi.sharable') }
    return [pscustomobject]@{ changes=$changes; missing_paths=$missing.ToArray() }
}

function Patch-CustomerConfig { param($Json,[switch]$CheckOnly) Invoke-SettingPatch $Json Customer -CheckOnly:$CheckOnly }
function Patch-CustomerPrivacyConfig { param($Json,[switch]$CheckOnly) Invoke-SettingPatch $Json Privacy -CheckOnly:$CheckOnly }
function Patch-VmConfig { param($Json,[switch]$CheckOnly) Invoke-SettingPatch $Json Vm -CheckOnly:$CheckOnly }
function Patch-ShellConfig { param($Json,[switch]$CheckOnly) Invoke-SettingPatch $Json Shell -CheckOnly:$CheckOnly }
function Patch-NxMainConfig { param($Json,[switch]$CheckOnly) Invoke-SettingPatch $Json Main -CheckOnly:$CheckOnly }

function Patch-StartupCampaigns {
    param($Json, [switch]$CheckOnly)
    if ($Json.info -isnot [array]) { throw 'Unrecognized startup image list.' }
    $changes = @(foreach ($entry in $Json.info) {
        if ($entry -isnot [pscustomobject] -or $entry.campaignId -isnot [string] -or
            -not $entry.campaignId.Trim() -or $entry.display -isnot [bool]) {
            throw 'Unrecognized startup campaign. Leaving the cache alone.'
        }
        if (-not $CheckOnly -and $entry.display) {
            $entry.display = $false
            $entry.campaignId
        }
    })
    [pscustomobject]@{ changes=$changes; missing_paths=@() }
}

function Patch-ProgramAds {
    param($Json, [switch]$CheckOnly)
    $changes = @()
    $entry = $Json.PSObject.Properties['advertisement']
    if ($entry -and $entry.Name -ceq 'advertisement' -and $null -ne $entry.Value) {
        $ad = $entry.Value
        if ($ad -isnot [pscustomobject] -or $ad.id -isnot [string] -or -not $ad.id.Trim() -or
            (-not $ad.PSObject.Properties['bannerImage'] -and -not $ad.PSObject.Properties['displayType'])) {
            throw 'Unrecognized MuMu desktop advertisement. Preserving the notification cache.'
        }
        if (-not $CheckOnly) {
            # MuMu also stores software update notices in this file. Keep
            # the rest of the object and leave the cache writable.
            $Json.PSObject.Properties.Remove('advertisement')
            $changes = @('advertisement')
        }
    }
    [pscustomobject]@{ changes=$changes; missing_paths=@() }
}

function Clear-MuMuDesktopAd {
    param([ValidateSet('global','chinese')][string]$Edition)
    $userRoot = Get-UserDataRoot
    if (-not $userRoot) { return $false }
    $path = [IO.Path]::Combine((Assert-LocalPath $userRoot),$script:Editions[$Edition].UserConfigFolder,'data\ProgramAds\programAds.json')
    $cache = Invoke-JsonPatchFile $path ${function:Patch-ProgramAds}
    return $cache.changed
}

function Patch-MarketingGuide {
    param($Json,[switch]$CheckOnly)
    $changes = @()
    $main = $Json.nxmain
    if ($main -isnot [pscustomobject]) { throw 'Missing MuMu manager settings.' }
    # Global records dismissal of the one-time promotional guide as the
    # string "true". Membership and trial eligibility are separate.
    $key = 'membership_marketing_shown_overseas'
    $current = $main.PSObject.Properties[$key]
    if ($current -and ($current.Name -cne $key -or $current.Value -isnot [string] -or
        $current.Value -cnotin @('true','false',''))) { throw 'Unrecognized marketing guide preference.' }
    if (-not $CheckOnly -and (-not $current -or $current.Value -cne 'true')) {
        if ($current) { $current.Value = 'true' }
        else { Add-Member -InputObject $main -NotePropertyName $key -NotePropertyValue 'true' }
        $changes = @($key)
    }
    [pscustomobject]@{ changes=$changes; missing_paths=@() }
}

function Set-MuMuMarketingGuide {
    param([ValidateSet('global','chinese')][string]$Edition)
    if ($Edition -ne 'global') { return $false }
    $userRoot = Get-UserDataRoot
    if (-not $userRoot) { return $false }
    $path = [IO.Path]::Combine((Assert-LocalPath $userRoot),$script:Editions[$Edition].UserConfigFolder,'configs\nx_main.json')
    $result = Invoke-JsonPatchFile $path ${function:Patch-MarketingGuide}
    return $result.changed
}

function Get-PlayerFeatureProfile {
    # MuMu reads this file as an allow-list, not as an override. Preserve
    # the default values of all switches exposed by the Android 12 player
    # except login (the trial entry).
    $enabled = @(
        'customer_service','tabbar','topbar','message_center','main_menu','user_account','setting_center',
        'diagnosis','faq','feedback','updater','about_us','restart','tool_menu','android_item','multi_task',
        'go_home','go_back','win_manager','top_window','mini_window','rotate','full_screen','restore_win_size',
        'key_mapper','operation_recorder','multi_player','synchronizer','start_or_stop_sync','pause_or_resume_sync',
        'multi_tag_in_setting_center','screenshot','screen_recorder','apk_installer','associate_apk',
        'share_folder','file_transporter','more_tools','shake','gps','volume','uu','game_tools','uu_remote',
        'quit_confirm','shortcut_manager','network_setting_in_setting_center','startup_middle_logo',
        'startup_show_normal','other_setting_in_setting_center','reboot_emulator','boss_key','fixed_window_info',
        'auto_selected_pre_tab_item','top_notice','sub_win','auto_mute_when_hidden','startup_topmost_emulator',
        'run_limitations_in_setting_center','service','hidden_multi_run_entrance_in_main_menu','main_menu_button',
        'main_setting_center','main_update_button','not_main_theme_dark_default','privacy_window_show',
        'not_title_use_game_icon','not_mini_title_use_game_icon','fast_start','device_menu_guide',
        'help_center_frequently_questions','help_center_feedback','game_utils','not_passive_start','nxmain_auto_start'
    )
    $disabled = @('login','apps','hidden_device_tab','not_launch_device_first_run',
        'hidden_novice_guide_first_run','feature_hidden_member_expiration_reminder')
    $features = [ordered]@{}
    foreach ($key in $enabled) { $features[$key] = @{ enabled='true' } }
    foreach ($key in $disabled) { $features[$key] = @{ enabled='false' } }
    return [ordered]@{mumu_magisk_1click='titlebar-v1'; feature=$features}
}

function Test-PlayerFeatureSchema {
    param([string]$Player, $Features)
    # The layout matters, not the MuMu release number. Never provision a
    # guessed list for a player that defines new or different features.
    $expected = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($name in $Features.feature.Keys) { [void]$expected.Add($name) }
    $seen = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    $pattern = [regex]'\x00feature\.([a-zA-Z0-9_.-]+)\.enabled(?=\x00)'
    $stream = [IO.File]::OpenRead($Player)
    try {
        $buffer = [byte[]]::new(256KB)
        $tail = ''
        while (($n = $stream.Read($buffer,0,$buffer.Length)) -gt 0) {
            $block = $tail + [Text.Encoding]::ASCII.GetString($buffer,0,$n)
            foreach ($match in $pattern.Matches($block)) {
                $name = $match.Groups[1].Value
                if ($name -cne 'nxmain_keep_alived') { [void]$seen.Add($name) }
            }
            $tail = $block.Substring([Math]::Max(0,$block.Length - 256))
        }
    } finally { $stream.Dispose() }
    return $seen.SetEquals($expected)
}

function Test-MuMuPinnedPlayerTool {
    param($Install)
    # The shared profile cannot express these three tools. On launch MuMu
    # permanently removes their pins, even if the profile is later removed.
    foreach ($dir in Get-InstanceDirectories $Install) {
        $path = [IO.Path]::Combine($dir.FullName,'configs','customer_config.json')
        Assert-NoLinks $path $Install.vms_path
        if (-not [IO.File]::Exists($path)) { continue }
        $toolbar = (Read-JsonFile $path).setting.toolbar
        foreach ($items in $toolbar.topmost_items, $toolbar.shown_item) {
            if ($null -eq $items) { continue }
            if ($items -isnot [string]) { throw "Unrecognized toolbar layout in $path" }
            if ($items -match '(?:^|,)\s*k(?:PhoneModel|LineupAssistant|GameToolCollection)\s*(?:,|$)') { return $true }
        }
    }
    return $false
}

function Set-MuMuPlayerAppearance {
    param($Install, [string]$Player, [switch]$Restore)
    $root = Assert-LocalPath $Install.install_root
    if ($Player -ne [IO.Path]::Combine($root,'nx_device\12.0\shell\MuMuNxDevice.exe')) { throw 'Unexpected Android 12 player path.' }
    Assert-NoLinks $Player
    $folder = [IO.Path]::Combine($root,'overlay\nx_device\12.0')
    $path = [IO.Path]::Combine($folder,'features.json')
    Assert-NoLinks $path
    if (-not [IO.Directory]::Exists($folder)) { return 'unsupported' }
    $features = Get-PlayerFeatureProfile
    $text = ConvertTo-Json -InputObject $features -Depth 5 -Compress
    $bytes = [Text.UTF8Encoding]::new($false).GetBytes($text)
    $managed = [IO.File]::Exists($path)
    if ($managed) {
        if ([IO.FileInfo]::new($path).Length -ne $bytes.Length) { return 'custom' }
        $original = [IO.File]::ReadAllBytes($path)
        if (-not [Linq.Enumerable]::SequenceEqual($original,$bytes)) { return 'custom' }
    }

    # Retire only our exact profile if a MuMu update adds controls or a
    # player now has a pinned tool that this profile would remove.
    if ($Restore -and -not $managed) { return 'absent' }
    $skip = if ($Restore) { 'restored' }
            elseif (Test-MuMuPinnedPlayerTool $Install) { 'pinned' }
            elseif (-not (Test-PlayerFeatureSchema $Player $features)) { 'unsupported' }
    if ($skip) {
        if (-not $managed) { return $skip }
        if ($script:Options.DryRun) { return 'would-restore' }
        Assert-FileUnchanged @{Path=$path; Original=$original}
        [IO.File]::Delete($path)
        return $skip
    }
    if ($managed) { return 'installed' }
    if ($script:Options.DryRun) { return 'would-install' }
    $plan = New-ChangePlan
    $plan.Files.Add(@{Path=$path; Original=$null; Bytes=$bytes})
    Invoke-ChangePlan $plan
    Assert-FileUnchanged @{Path=$path; Original=$bytes}
    return 'installed'
}

function Get-LocalShortcutFolder {
    param([string]$Path)
    if (-not $Path) { return }
    try {
        $base = Assert-LocalPath $Path
        Assert-NoLinks $base
        if ([IO.Directory]::Exists($base)) { return $base }
    } catch { Write-Warning "Skipping shortcuts in $Path. $($_.Exception.Message)" }
}

function Get-MuMuMenuShortcuts {
    param([string]$Desktop, [string]$Programs)
    # Only per-user MuMu links. Never change a system shortcut, a taskbar
    # pin, or a custom launcher pointing at another program.
    foreach ($base in $Desktop,$Programs) {
        if (-not $base) { continue }
        $folders = @($base)
        if ($base -eq $Programs) { $folders += [IO.Directory]::GetDirectories($base,'MuMu*') }
        foreach ($dir in $folders) {
            if ($dir -ne $base -and ([IO.File]::GetAttributes($dir) -band [IO.FileAttributes]::ReparsePoint)) { continue }
            foreach ($link in [IO.Directory]::GetFiles($dir,'MuMu*.lnk')) {
                if ([IO.File]::GetAttributes($link) -band ([IO.FileAttributes]::ReparsePoint -bor [IO.FileAttributes]::ReadOnly)) { continue }
                $link
            }
        }
    }
}

function New-MuMuShortcutBytes {
    param($Shell, [string]$Folder, [string]$Target, [string]$Arguments, [byte[]]$Original)
    $temp = [IO.Path]::Combine($Folder,[guid]::NewGuid().ToString('N') + '.lnk')
    try {
        if ($Original) { Write-NewFile $temp $Original }
        $link = $Shell.CreateShortcut($temp)
        if (-not $Original) {
            $link.TargetPath = $Target
            $link.WorkingDirectory = [IO.Path]::GetDirectoryName($Target)
        }
        $link.Arguments = $Arguments
        $link.Save()
        $saved = $Shell.CreateShortcut($temp)
        if ($saved.TargetPath -ne $Target -or $saved.Arguments -cne $Arguments) {
            throw 'Windows did not save the expected MuMu shortcut.'
        }
        return ,([IO.File]::ReadAllBytes($temp))
    } finally {
        if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
    }
}

function Set-MuMuLaunchAppearance {
    param($Install, $Windows,
        [string]$Desktop = [Environment]::GetFolderPath('DesktopDirectory'),
        [string]$Programs = [Environment]::GetFolderPath('Programs'),
        [string]$LocalData = [Environment]::GetFolderPath('LocalApplicationData'),
        [switch]$Restore)

    $plan = New-ChangePlan
    if ($script:Options.DryRun) { throw 'Launch appearance changes require a verified installation.' }
    $Desktop = Get-LocalShortcutFolder $Desktop
    $Programs = Get-LocalShortcutFolder $Programs
    $support = [IO.Path]::Combine((Assert-LocalPath $LocalData),'MuMu-Magisk-1Click','appearance')
    Assert-NoLinks $support
    # Shortcuts must survive removal of a ZIP extraction or an old runtime
    # cache. Publish only the verified, non-executable Qt stylesheet here.
    $style = [IO.Path]::Combine($support,'mumu-titlebar.qss')
    Assert-NoLinks $style
    if (-not $Restore) {
        # Only publish the bytes whose digest the caller verified.
        $bytes = $Windows.StyleBytes
        if ($bytes -isnot [byte[]] -or -not $bytes.Length) { throw 'Missing verified title bar stylesheet.' }
        [void][IO.Directory]::CreateDirectory($support)
        Assert-NoLinks $support
        if (-not [IO.File]::Exists($style)) {
            $plan.Files.Add(@{ Path=$style; Bytes=$bytes; Original=$null })
            Invoke-ChangePlan $plan
            $plan = New-ChangePlan
        }
        Assert-FileUnchanged @{Path=$style; Original=$bytes}
    }
    if ([IO.File]::Exists($style) -and $style -cmatch '[^\x00-\x7f]') {
        $short = (New-Object -ComObject Scripting.FileSystemObject).GetFile($style).ShortPath
        if ($short -and $short -cnotmatch '[^\x00-\x7f]') { $style = $short }
    }
    $suffix = '-stylesheet "' + $style + '"'
    $shell = New-Object -ComObject WScript.Shell
    $count = 0
    $playerArgs = $Windows.Player.Arguments -replace ' -stylesheet .+$',''
    $vmPrefix = if ($Install.edition -eq 'global') { 'MuMuPlayerGlobal' } else { 'MuMuPlayer' }
    $playerPattern = '^-v (0|[1-9][0-9]*)(?: --vm ' + $vmPrefix + '-12(?:\.0)?-\1)?\z'
    $desktopPlayer = $null
    foreach ($path in Get-MuMuMenuShortcuts $Desktop $Programs) {
        $original = [IO.File]::ReadAllBytes($path)
        $link = $shell.CreateShortcut($path)
        $target = $link.TargetPath
        $plain = [string]$link.Arguments
        $styled = $plain -ceq $suffix -or $plain.EndsWith(' ' + $suffix,[StringComparison]::Ordinal)
        if ($styled) { $plain = $plain.Substring(0,$plain.Length - $suffix.Length).TrimEnd() }
        $directory = [IO.Path]::GetDirectoryName($path)
        $location = if ($directory -eq $Desktop) { 'desktop' }
                    elseif ($directory -eq $Programs) { 'programs' }
                    else { 'menu-' + [IO.Path]::GetFileName($directory) }
        if ($target -eq $Windows.Main.FileName) {
            if ($plain -cnotin @('','--from-shortcut')) { continue }
        } elseif ($target -eq $Windows.Player.FileName) {
            if ($plain -cnotmatch $playerPattern -or (-not $Restore -and $Matches[1] -cne $Windows.Instance)) { continue }
            if ($location -eq 'desktop') { $desktopPlayer = $path }
        } else { continue }
        if ($styled -ne $Restore.IsPresent) { continue }
        $argsText = if ($Restore) { $plain } else { ($plain + ' ' + $suffix).TrimStart() }
        # A user may have cleared Local AppData after installation. Restore
        # can still remove our exact arguments from the original shortcuts.
        if ($Restore -and -not [IO.Directory]::Exists($support)) {
            [void][IO.Directory]::CreateDirectory($support)
            Assert-NoLinks $support
        }
        $replacement = New-MuMuShortcutBytes $shell $support $target $argsText $original
        $backup = [IO.Path]::Combine($support, "$($Install.edition)-$location-$([IO.Path]::GetFileName($path)).bak")
        Assert-NoLinks $backup
        if (-not $Restore -and -not [IO.File]::Exists($backup)) {
            $plan.Files.Add(@{Path=$backup; Original=$null; Bytes=$original})
        }
        $plan.Files.Add(@{Path=$path; Original=$original; Bytes=$replacement})
        $count++
    }
    if (-not $Restore -and -not $desktopPlayer -and $Windows.DirectLink -and $Desktop) {
        if ($playerArgs -cnotmatch $playerPattern -or $Matches[1] -cne $Windows.Instance) { throw 'Unverified MuMu shortcut arguments.' }
        $path = [IO.Path]::Combine($Desktop, "MuMuPlayer $($Install.edition) - Android 12 ($($Windows.Instance)).lnk")
        Assert-NoLinks $path
        if (-not [IO.File]::Exists($path)) {
            $new = New-MuMuShortcutBytes $shell $support $Windows.Player.FileName "$playerArgs $suffix"
            $plan.Files.Add(@{Path=$path; Original=$null; Bytes=$new})
            $desktopPlayer = $path
            $count++
        }
    }
    Invoke-ChangePlan $plan
    if (-not $Restore -and $Windows.DirectLink) {
        if ($desktopPlayer) { return "Updated $count MuMu shortcut(s). Open '$([IO.Path]::GetFileNameWithoutExtension($desktopPlayer))' on your desktop." }
        Write-Warning 'No eligible desktop shortcut for the player. Left existing custom shortcuts unchanged.'
    }
    return "Updated $count MuMu shortcut(s)."
}

function Set-MuMuStartupPrivacy {
    param([ValidateSet('global','chinese')][string]$Edition)
    $userRoot = Get-UserDataRoot
    if (-not $userRoot) { return 'absent' }
    $profileName = $script:Editions[$Edition].UserConfigFolder
    $path = [IO.Path]::Combine((Assert-LocalPath $userRoot),$profileName,'data\startupImage\imageManager.json')
    Assert-NoLinks $path
    if (-not [IO.File]::Exists($path)) { return 'absent' }
    $plan = New-ChangePlan
    $cache = Invoke-JsonPatchFile $path ${function:Patch-StartupCampaigns} $plan
    if (-not $cache.would_change) { return 'unchanged' }
    if ($script:Options.DryRun) { return 'would-disable' }
    if ([IO.FileInfo]::new($path).IsReadOnly) { throw 'The startup image cache is already read-only.' }
    Invoke-ChangePlan $plan
    # MuMu refreshes these flags on launch. Protect only the campaign cache
    # we just published, never the profile directory or installation files.
    Assert-FileUnchanged @{ Path=$path; Original=$plan.Files[0].Bytes }
    [IO.FileInfo]::new($path).IsReadOnly = $true
    if (-not [IO.FileInfo]::new($path).IsReadOnly) { throw 'Could not protect the startup image cache.' }
    return 'disabled'
}

function Get-InstanceDirectories {
    param($Install,[string]$Instance)
    $vms = $Install.vms_path
    Assert-NoLinks $vms
    $prefix = if ($Install.edition -eq 'global') { 'MuMuPlayerGlobal' } else { 'MuMuPlayer' }
    $pattern = '^' + $prefix + '-12(?:\.0)?-(0|[1-9][0-9]*)$'
    $seen = @{}
    foreach ($dir in [IO.DirectoryInfo]::new($vms).GetDirectories() | Sort-Object Name) {
        if ($dir.Name -notmatch $pattern) { continue }
        $index = $Matches[1]
        if ($Instance -and $Instance -cne $index) { continue }
        if ($seen[$index]) { throw "Ambiguous MuMu index $index in $vms" }
        $seen[$index] = $true
        $configs = [IO.Path]::Combine($dir.FullName, 'configs')
        Assert-NoLinks $configs $vms
        if (-not [IO.Directory]::Exists($configs)) { throw "Start this instance once to create $configs" }
        $extra = [IO.Path]::Combine($configs, 'extra_config.json')
        if ([IO.File]::Exists($extra)) {
            Assert-NoLinks $extra $configs
            $metadata = Read-JsonFile $extra
            if ($metadata.series -and [string]$metadata.series -notmatch '^12(?:\.0)?$') { throw "Conflicting Android version in $extra" }
        }
        $dir
    }
}

function Format-RelativePath {
    param(
        [string]$BasePath,
        [string]$Path
    )

    $base = [System.IO.Path]::GetFullPath($BasePath).TrimEnd('\') + '\'
    $full = [System.IO.Path]::GetFullPath($Path)
    if ($full.StartsWith($base, [System.StringComparison]::OrdinalIgnoreCase)) {
        return $full.Substring($base.Length)
    }

    return $Path
}

function Get-InstallLevelConfigFiles {
    param([string]$InstallRoot)

    $files = New-Object System.Collections.Generic.List[string]
    foreach ($relative in @('configs', 'nx_device\12.0\configs', 'nx_main\configs')) {
        $path = Join-ChildPath -Path $InstallRoot -Child $relative
        if (-not (Test-Path -LiteralPath $path -PathType Container)) { continue }

        foreach ($file in (Get-ChildItem -LiteralPath $path -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in @('.json', '.ini') })) {
            [void]$files.Add((Format-RelativePath -BasePath $InstallRoot -Path $file.FullName))
        }
    }

    return $files
}

function Test-VdiImageFile {
    param([string]$Path)

    if (-not [IO.File]::Exists($Path) -or ([IO.File]::GetAttributes($Path) -band [IO.FileAttributes]::ReparsePoint)) { return $false }

    $stream = $null
    try {
        $stream = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $buffer = New-Object byte[] 76
        $read = $stream.Read($buffer, 0, $buffer.Length)
        if ($read -ne 76 -or [BitConverter]::ToUInt32($buffer,64) -ne 3201962111L -or
            [BitConverter]::ToUInt16($buffer,70) -ne 1 -or [BitConverter]::ToUInt32($buffer,72) -lt 336 -or
            $stream.Length -lt 72 + [BitConverter]::ToUInt32($buffer,72)) { return $false }
        $header = [System.Text.Encoding]::ASCII.GetString($buffer, 0, $read)
        return $header.StartsWith('<<< Oracle VM VirtualBox Disk Image >>>', [System.StringComparison]::Ordinal)
    } catch {
        return $false
    } finally {
        if ($stream) { $stream.Dispose() }
    }
}

function Get-MuMuEngineBaseImages {
    param([string]$InstallRoot)

    $result = New-Object System.Collections.Generic.List[object]
    $nxDeviceRoot = Join-ChildPath -Path $InstallRoot -Child 'nx_device'
    if (-not (Test-Path -LiteralPath $nxDeviceRoot -PathType Container)) { return @() }

    Assert-NoLinks $nxDeviceRoot
    foreach ($engine in (Get-ChildItem -LiteralPath $nxDeviceRoot -Directory)) {
        Assert-NoLinks $engine.FullName $nxDeviceRoot
        $engineVms = Join-ChildPath -Path $engine.FullName -Child 'vms'
        if (-not (Test-Path -LiteralPath $engineVms -PathType Container)) { continue }

        Assert-NoLinks $engineVms $nxDeviceRoot
        foreach ($base in (Get-ChildItem -LiteralPath $engineVms -Directory | Where-Object { $_.Name -match '^MuMuPlayer(?:Global)?-[0-9]+(?:\.[0-9]+)?-base$' })) {
            Assert-NoLinks $base.FullName $engineVms
            $systemVdi = Join-ChildPath -Path $base.FullName -Child 'system.vdi'

            [void]$result.Add([pscustomobject]@{
                base_name  = $base.Name
                engine     = $engine.Name
                actual_dir = [System.IO.Path]::GetFullPath($base.FullName).TrimEnd('\')
                system_vdi = [System.IO.Path]::GetFullPath($systemVdi)
                valid_vdi  = (Test-VdiImageFile -Path $systemVdi)
            })
        }
    }

    return $result
}

function Assert-BaseJunction {
    param([string]$Path,[string]$Target)
    $link = Get-Item -LiteralPath $Path -Force
    if ($link.LinkType -ne 'Junction' -or @($link.Target).Count -ne 1 -or
        [IO.Path]::GetFullPath([string](@($link.Target)[0])).TrimEnd('\') -ne $Target -or
        -not (Test-VdiImageFile "$Path\system.vdi")) {
        throw "Invalid or unexpected MuMu base junction: $Path. Expected $Target."
    }
}

function Repair-MuMuBaseImagePaths {
    param($Install, $Plan)
    $standalone = $null -eq $Plan
    if ($standalone) { $Plan = New-ChangePlan }
    $root = Assert-LocalPath $Install.install_root
    $vms = Assert-LocalPath $Install.vms_path
    if (-not $vms.StartsWith($root + '\', [StringComparison]::OrdinalIgnoreCase)) { throw "VMS path outside installation: $vms" }
    Assert-NoLinks $vms
    $prefix = if ($Install.edition -eq 'chinese') { 'MuMuPlayer' } else { 'MuMuPlayerGlobal' }
    $bases = @{}
    foreach ($base in (Get-MuMuEngineBaseImages $root)) {
        if ($base.base_name -notlike "$prefix-*") { continue }
        if ($bases.ContainsKey($base.base_name)) { throw "Ambiguous MuMu base: $($base.base_name)" }
        $bases[$base.base_name] = $base
    }
    foreach ($dir in [IO.Directory]::GetDirectories($vms,"$prefix-*-base")) {
        $name = [IO.Path]::GetFileName($dir)
        if (-not $bases.ContainsKey($name)) { $bases[$name] = $null }
    }
    foreach ($name in ($bases.Keys | Sort-Object)) {
        $candidate = $bases[$name]
        $path = [IO.Path]::Combine($vms,$name)
        $entry = [pscustomobject]@{ base_name=$name; expected_dir=$path; actual_dir=$candidate.actual_dir; status='healthy'; changed=$false; would_change=$false }
        $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        if ($item -and -not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
            if (-not (Test-VdiImageFile "$path\system.vdi")) { throw "Invalid system.vdi in $path" }
            $entry.actual_dir = $null
        } else {
            if (-not $candidate.valid_vdi -or $name -ne "$prefix-$($candidate.engine)-base" -or
                $candidate.actual_dir -ne "$root\nx_device\$($candidate.engine)\vms\$name") {
                throw "No unique, valid engine VDI for $path"
            }
            if ($item) { Assert-BaseJunction $path $candidate.actual_dir }
            else {
                $entry.status = 'would-create-junction'
                $entry.would_change = $true
                $Plan.Junctions.Add($entry)
            }
        }
        $entry
    }
    if ($standalone) { Invoke-ChangePlan $Plan }
}

function Get-UserConfigTargets {
    param($Install)

    $userDataRoot = Get-UserDataRoot
    if ([string]::IsNullOrWhiteSpace($userDataRoot)) {
        return @()
    }

    $editionInfo = $script:Editions[$Install.edition]
    $configRoot = Join-ChildPath -Path (Join-ChildPath -Path $userDataRoot -Child $editionInfo.UserConfigFolder) -Child 'configs'

    return @(
        [pscustomobject]@{
            Path  = Join-ChildPath -Path $configRoot -Child 'nx_main.json'
            Patch = ${function:Patch-NxMainConfig}
        },
        [pscustomobject]@{
            Path  = Join-ChildPath -Path (Join-ChildPath -Path $configRoot -Child 'multi-advanced') -Child 'customer_config.json'
            Patch = ${function:Patch-CustomerPrivacyConfig}
        },
        [pscustomobject]@{
            Path  = Join-ChildPath -Path (Join-ChildPath -Path $configRoot -Child 'multi-batch') -Child 'customer_config.json'
            Patch = ${function:Patch-CustomerPrivacyConfig}
        }
    )
}

function Set-RegistryDefaultValue {
    param([string]$Path, [string]$Value)
    Set-ItemProperty -LiteralPath $Path -Name '(default)' -Value $Value
}

function Get-AssociationPlan {
    param($Install, $Plan, [switch]$Restore)
    $classes = Get-ClassesRoot
    $count = 0
    $exists = Test-Path -LiteralPath $classes
    $entries = foreach ($ext in '.apk','.xapk','.apks') {
        $path = [IO.Path]::Combine($classes, $ext)
        $current = $backup = $null
        $key = if ($exists) { Get-Item -LiteralPath $path -ErrorAction SilentlyContinue }
        if ($key) {
            $current = $key.GetValue('', $null)
            $backup = $key.GetValue($script:AssociationBackupValueName, $null)
        }
        $value = if ($Restore) { $backup } else { $current }
        $eligible = $false
        if ($value -is [string] -and $value -match '\A[a-z0-9_.-]+\z' -and
            -not $Plan.Seen.ContainsKey($path) -and
            ((-not $Restore -and ($null -eq $backup -or $backup -ceq $current)) -or
             ($Restore -and $null -ne $current -and $current -ceq ''))) {
            $class = $script:Editions[$Install.edition].ClassPrefix + $ext
            $commandKey = Get-Item -LiteralPath "$classes\$value\shell\open\command" -ErrorAction SilentlyContinue
            if ($commandKey) {
                $command = [string]$commandKey.GetValue('')
                if ($command -match '^"?([^"]+?\.exe)(?:"|\s|$)') {
                    $exe = [IO.Path]::GetFullPath($Matches[1])
                    $eligible = Test-PathIsUnderRoot $exe @(($Install.install_root + '\'))
                }
            } else { $eligible = $value -eq $class }
        }
        $entry = [pscustomobject]@{
            extension=$ext; key=$path; exists=($null -ne $key); old_value=$current; backup_value=$backup
            new_value=if ($Restore) { $backup } elseif ($eligible) { '' } else { $null }
            restore=$Restore.IsPresent; would_change=($eligible -and -not $Restore)
            changed=($eligible -and -not $Restore -and -not $script:Options.DryRun)
            would_restore=($eligible -and $Restore); restored=($eligible -and $Restore -and -not $script:Options.DryRun)
        }
        if ($eligible) {
            $Plan.Seen[$path] = $true
            $Plan.Registry.Add($entry)
            $count++
        }
        $entry
    }
    $actual = if ($script:Options.DryRun) { 0 } else { $count }
    return [pscustomobject]@{ classes_root=$classes; entries=$entries; changed=$actual; would_change=$count; restored=$actual; would_restore=$count }
}

function Invoke-SetupInstall {
    param($Install, $Plan)
    return Invoke-InstallPlan $Install $Plan
}

function Invoke-RestoreInstall {
    param($Install, $Plan)
    return Invoke-InstallPlan $Install $Plan -Restore
}

function Invoke-InstallPlan {
    param($Install, $Plan, [switch]$Restore, [string]$Instance)
    $standalone = $null -eq $Plan
    if ($standalone) { $Plan = New-ChangePlan }
    $dirs = @(Get-InstanceDirectories $Install $Instance)
    if (-not $dirs.Count) { throw "No Android 12 instances found in $($Install.vms_path). Create one and start it once." }
    $start = $Plan.Files.Count
    $backupCount = 0
    $instancesChanged = 0
    $patches = [ordered]@{
        'customer_config.json' = ${function:Patch-CustomerConfig}
        'vm_config.json' = ${function:Patch-VmConfig}
        'shell_config.json' = ${function:Patch-ShellConfig}
    }
    $instances = @(foreach ($dir in $dirs) {
        $files = foreach ($name in $patches.Keys) {
            $path = [IO.Path]::Combine($dir.FullName, 'configs', $name)
            $required = $name -ne 'shell_config.json'
            $result = Invoke-JsonPatchFile $path $patches[$name] $Plan -Required:$required -Restore:$Restore
            if ($result.exists) { $backupCount++ }
            $result
        }
        if ($Restore) {
            $restored = @(foreach ($file in $files) { if ($file.would_change) { [IO.Path]::GetFileName($file.file) } })
            if ($restored.Count) { $instancesChanged++ }
            [pscustomobject]@{ instance=$dir.Name; restored_files=$restored }
        } else {
            [pscustomobject]@{ instance=$dir.Name; files=$files }
        }
    })
    # A scoped operation must not touch shared bases, AppData or HKCU.
    $userTargets = if (-not $Instance) { Get-UserConfigTargets $Install }
    $userFiles = @(foreach ($target in $userTargets) {
        $user = Invoke-JsonPatchFile $target.Path $target.Patch $Plan -Restore:$Restore
        if ($user.exists) { $backupCount++ }
        if (-not $Restore) { $user }
        elseif ($user.would_change) { Format-RelativePath (Get-UserDataRoot) $user.file }
    })
    $association = if (-not $Instance) { Get-AssociationPlan $Install $Plan -Restore:$Restore }
    else { [pscustomobject]@{ changed=0; restored=0; would_change=0; would_restore=0; entries=@() } }
    $count = $Plan.Files.Count - $start
    $actual = if ($script:Options.DryRun) { 0 } else { $count }
    $summary = [ordered]@{
        edition=$Install.edition; install_root=$Install.install_root; dry_run=$script:Options.DryRun
        instances=$instances; apk_associations=$association
    }
    if ($Restore) {
        $summary.instances_restored = if ($script:Options.DryRun) { 0 } else { $instancesChanged }
        $summary.files_restored = $actual
        $summary.files_would_restore = $count
        $summary.registry_restored = $association.restored
        $summary.registry_would_restore = $association.would_restore
        $summary.backups_found = $backupCount
        $summary.user_restored_files = $userFiles
    } else {
        $summary.instances_processed = $dirs.Count
        $summary.files_changed = $actual
        $summary.files_would_change = $count
        $summary.registry_changed = $association.changed
        $summary.registry_would_change = $association.would_change
        $summary.install_level_config_files = @(Get-InstallLevelConfigFiles $Install.install_root)
        $summary.user_configs = $userFiles
        $summary.engine_base_paths = @(if (-not $Instance) { Repair-MuMuBaseImagePaths $Install $Plan })
    }
    if ($standalone) { Invoke-ChangePlan $Plan }
    return [pscustomobject]$summary
}

function Get-DownloadFileName {
    param(
        [string]$Url,
        [string]$ContentDisposition
    )

    if ($ContentDisposition -and $ContentDisposition -match 'filename="?([^";]+)"?') {
        return $Matches[1]
    }

    $uri = [Uri]$Url
    return [System.IO.Path]::GetFileName($uri.AbsolutePath)
}

function Convert-Base64ToHex {
    param([string]$Base64)

    if ([string]::IsNullOrWhiteSpace($Base64)) {
        return $null
    }

    try {
        $bytes = [Convert]::FromBase64String($Base64)
        return (($bytes | ForEach-Object { $_.ToString('x2') }) -join '')
    } catch {
        return $null
    }
}

function Get-Md5FromGoogleHashHeader {
    param([string]$Header)

    if ([string]::IsNullOrWhiteSpace($Header)) {
        return $null
    }

    $digests = [regex]::Matches($Header,'(?i)(?:^|,)\s*md5=([^,\s]+)')
    if ($digests.Count -gt 1) { throw 'Ambiguous CDN MD5 checksums.' }
    if ($digests.Count -eq 1) { return $digests[0].Groups[1].Value }

    return $null
}

function Invoke-HeadRequest {
    param([string]$Url)

    $request = [System.Net.HttpWebRequest]::Create($Url)
    $request.Method = 'HEAD'
    $request.Timeout = 30000
    $request.ReadWriteTimeout = 30000
    $request.AllowAutoRedirect = $false
    $request.UserAgent = 'mumu-magisk-1click-ci'
    $request.Referer = 'https://www.mumuplayer.com/download/'

    try {
        $response = $request.GetResponse()
    } catch [System.Net.WebException] {
        if ($_.Exception.Response) {
            $response = $_.Exception.Response
        } else {
            throw
        }
    }

    return $response
}

function Resolve-RedirectUrl {
    param(
        [string]$CurrentUrl,
        [string]$Location
    )

    $base = [Uri]$CurrentUrl
    $resolved = New-Object System.Uri($base, $Location)
    return $resolved.AbsoluteUri
}

function Assert-MuMuDownloadUrl {
    param([string]$Url, [switch]$Final)

    $uri = $null
    if (-not [Uri]::TryCreate($Url, [UriKind]::Absolute, [ref]$uri) -or
        $uri.Scheme -ne 'https' -or $uri.Port -ne 443 -or $uri.UserInfo -or $uri.Fragment -or $Url -match '[\x00-\x20\\]' -or
        @('api.mumuplayer.com', 'a11.gdl.netease.com') -notcontains $uri.DnsSafeHost) {
        throw "Untrusted MuMu download URL: $Url"
    }
    if ($Final -and ($uri.DnsSafeHost -ne 'a11.gdl.netease.com' -or $uri.AbsolutePath -notmatch '\.exe$')) {
        throw "Expected an official MuMu Windows EXE: $Url"
    }
}

function Resolve-MuMuDownload {
    $headers = @{
        Referer = 'https://www.mumuplayer.com/download/'
    }

    $metadataUrl = 'https://api.mumuplayer.com/api/website/download_version_info?usage=1'
    $downloadUrl = 'https://api.mumuplayer.com/api/dl/win?channel=gw-win-download'

    Assert-MuMuDownloadUrl $metadataUrl
    $metadata = Invoke-RestMethod -Uri $metadataUrl -Headers $headers -UseBasicParsing -TimeoutSec 30 -MaximumRedirection 0 -ErrorAction Stop
    $win = @($metadata.data | Where-Object { $_.platform -is [string] -and $_.platform -ceq 'win' })
    if ($win.Count -ne 1 -or $win[0].version -isnot [string] -or $win[0].update_time -is [array] -or [string]$win[0].version -notmatch '^\d+\.\d+\.\d+(?:\.\d+)?$' -or
        [string]$win[0].update_time -notmatch '^\d+$') {
        throw 'Global version metadata did not include one valid Windows release.'
    }

    $chain = New-Object System.Collections.Generic.List[object]
    $current = $downloadUrl
    for ($i = 0; $i -lt 8; $i++) {
        Assert-MuMuDownloadUrl -Url $current
        $response = Invoke-HeadRequest -Url $current
        try {
            $statusCode = [int]$response.StatusCode
            $location = $response.Headers['Location']
            $contentDisposition = $response.Headers['Content-Disposition']
            [void]$chain.Add([pscustomobject]@{
                status              = $statusCode
                url                 = $current
                location            = $location
                content_length      = $response.ContentLength
                content_disposition = $contentDisposition
                etag                = $response.Headers['ETag']
                last_modified       = $response.Headers['Last-Modified']
                x_goog_hash         = $response.Headers['x-goog-hash']
            })

            if ($statusCode -in @(301,302,303,307,308) -and $location) {
                $current = Resolve-RedirectUrl -CurrentUrl $current -Location $location
                continue
            }

            break
        } finally {
            $response.Close()
        }
    }

    if ($chain.Count -eq 0) {
        throw 'No response received from Global download API.'
    }

    $invalid = @($chain | Where-Object { $_.status -ne 200 -and ($_.status -lt 300 -or $_.status -ge 400) })
    if ($invalid.Count -gt 0) {
        throw "Global download API returned unexpected status code(s): $(@($invalid | ForEach-Object { $_.status }) -join ', ')"
    }

    $final = $chain[$chain.Count - 1]
    if ($final.status -ne 200) {
        throw 'Global download redirect chain did not reach a successful final response.'
    }
    $finalUrl = $final.url
    Assert-MuMuDownloadUrl -Url $finalUrl -Final
    if ($final.content_length -le 0 -or $final.content_length -gt 128MB) { throw 'MuMu installer response did not include a positive Content-Length.' }

    $fileName = Get-DownloadFileName -Url $finalUrl -ContentDisposition $final.content_disposition
    $md5Base64 = Get-Md5FromGoogleHashHeader -Header $final.x_goog_hash
    $md5Hex = Convert-Base64ToHex -Base64 $md5Base64
    if ($md5Base64 -and -not $md5Hex) { throw 'Malformed CDN MD5.' }
    $etag = $final.etag
    if ($etag) {
        $etag = $etag.Trim('"')
        if ($md5Hex -and $etag -ne $md5Hex) { throw 'Conflicting CDN checksums.' }
        if (-not $md5Hex -and $etag -match '^[a-fA-F0-9]{32}$') {
            $md5Hex = $etag.ToLowerInvariant()
        }
    }
    if ($md5Hex -notmatch '^[a-fA-F0-9]{32}$') { throw 'MuMu installer response did not include a valid MD5 checksum.' }

    return [pscustomobject]@{
        metadata_version         = $win[0].version
        metadata_update_time     = $win[0].update_time
        metadata_update_time_utc = ([DateTimeOffset]::FromUnixTimeSeconds([int64]$win[0].update_time)).UtcDateTime.ToString('u')
        download_api             = $downloadUrl
        final_url                = $finalUrl
        filename                 = $fileName
        content_length           = $final.content_length
        final_etag               = $etag
        final_md5_base64         = $md5Base64
        final_md5_hex            = $md5Hex
        final_last_modified      = $final.last_modified
        status_chain             = @($chain | ForEach-Object { $_.status })
        redirect_chain           = $chain
    }
}

function Read-InstallerMetadata {
    param([string]$Path)
    Assert-NoLinks $Path
    $metadata = @{}
    $fields = @('ArtifactType','MetadataVersion','MetadataUpdateTimeUtc','CdnFile','ContentLength','MD5','SHA256','ETag','LastModified','DownloadApi')
    $lines = [IO.File]::ReadAllLines($Path,[Text.UTF8Encoding]::new($false,$true))
    $first = $true
    foreach ($line in $lines) {
        if ($first -and $line -ceq 'Global MuMu installer resolved via official API.') { $first = $false; continue }
        $first = $false
        if ($line -cnotmatch '\A([A-Za-z][A-Za-z0-9]*)=([^\x00-\x1f]*)\z' -or $fields -cnotcontains $Matches[1]) {
            throw "Invalid installer metadata line in $Path"
        }
        if ($metadata.ContainsKey($Matches[1])) { throw "Duplicate installer metadata field: $($Matches[1])" }
        $metadata[$Matches[1]] = $Matches[2]
    }
    $timestamp = [datetime]::MinValue
    if ($metadata.Count -ne $fields.Count -or $metadata.ArtifactType -cne 'WindowsBootstrap' -or
        $metadata.MetadataVersion -notmatch '\A[0-9]+\.[0-9]+\.[0-9]+(?:\.[0-9]+)?\z' -or
        $metadata.ContentLength -notmatch '\A[1-9][0-9]{0,8}\z' -or [long]$metadata.ContentLength -gt 128MB -or
        $metadata.MD5 -notmatch '\A[a-f0-9]{32}\z' -or $metadata.SHA256 -notmatch '\A[a-f0-9]{64}\z' -or
        $metadata.CdnFile -notmatch '\A[A-Za-z0-9_-][A-Za-z0-9._-]*\.exe\z' -or
        $metadata.DownloadApi -cne 'https://api.mumuplayer.com/api/dl/win?channel=gw-win-download' -or
        ($metadata.ETag -and $metadata.ETag -ne $metadata.MD5) -or
        -not [datetime]::TryParseExact($metadata.MetadataUpdateTimeUtc,'u',[Globalization.CultureInfo]::InvariantCulture,'None',[ref]$timestamp) -or
        ($metadata.LastModified -and -not [datetime]::TryParseExact($metadata.LastModified,'r',[Globalization.CultureInfo]::InvariantCulture,'None',[ref]$timestamp))) {
        throw "Missing or invalid installer metadata: $Path"
    }
    return $metadata
}

function Assert-OfficialMuMuInstaller {
    param([string]$Path, [hashtable]$Metadata)
    Assert-NoLinks $Path
    $stream = [IO.File]::OpenRead($Path)
    try {
        if ($stream.Length -ne [long]$Metadata.ContentLength) { throw 'Installer size does not match its metadata.' }
        $reader = [IO.BinaryReader]::new($stream)
        if ($stream.Length -lt 92 -or $reader.ReadUInt16() -ne 0x5A4D) { throw 'Installer is not a Windows executable.' }
        $stream.Position = 60
        $offset = $reader.ReadInt32()
        if ($offset -lt 64 -or $offset -gt $stream.Length - 26) { throw 'Invalid Windows executable header offset.' }
        $stream.Position = $offset
        if ($reader.ReadUInt32() -ne 0x4550 -or $reader.ReadUInt16() -notin @(0x14c,0x8664,0xaa64)) { throw 'Invalid Windows executable PE header.' }
        $stream.Position = $offset + 22
        $flags = $reader.ReadUInt16()
        if (($flags -band 0x2002) -ne 2 -or $reader.ReadUInt16() -notin @(0x10b,0x20b)) { throw 'Expected an executable PE image.' }
        $stream.Position = 0
        $md5 = (Get-FileHash -InputStream $stream -Algorithm MD5).Hash.ToLowerInvariant()
        $stream.Position = 0
        $sha256 = (Get-FileHash -InputStream $stream -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($md5 -ne $Metadata.MD5 -or ($Metadata.SHA256 -and $sha256 -ne $Metadata.SHA256)) {
            throw 'Installer checksums do not match its metadata.'
        }
        $signature = Get-AuthenticodeSignature -LiteralPath $Path
        if ([string]$signature.Status -ne 'Valid' -or
            [string]$signature.SignerCertificate.Subject -notmatch '(?:^|,\s*)O=Netease Interactive Entertainment Pte\. Ltd\.(?:,|$)') {
            throw 'Installer must have a valid Authenticode signature from Netease Interactive Entertainment Pte. Ltd.'
        }
        return $sha256
    } finally { $stream.Dispose() }
}

function Publish-InstallerFiles {
    param([string]$SourceBinary, [string]$SourceMetadata, [string]$OutputPath, [string]$MetadataPath, [string]$Sha256)
    $plan = New-ChangePlan
    $flags = @{}
    foreach ($pair in @(@($SourceBinary,$OutputPath), @($SourceMetadata,$MetadataPath))) {
        $source, $target = $pair
        Assert-NoLinks $source
        Assert-NoLinks $target
        $original = $null
        if ([IO.File]::Exists($target)) { $original = [IO.File]::ReadAllBytes($target) }
        $bytes = [IO.File]::ReadAllBytes($source)
        if ($source -eq $SourceBinary) {
            $digest = [Security.Cryptography.SHA256]::Create()
            try { $hash = [BitConverter]::ToString($digest.ComputeHash($bytes)).Replace('-', '') }
            finally { $digest.Dispose() }
            if ($hash -ne $Sha256) { throw 'Staged executable changed after verification.' }
        }
        $changed = ($null -eq $original -or -not [Linq.Enumerable]::SequenceEqual($bytes,$original))
        $flags[$target] = $changed
        if ($changed) { $plan.Files.Add(@{ Path=$target; Original=$original; Bytes=$bytes; Source=$source }) }
    }
    Invoke-ChangePlan $plan
    return [pscustomobject]@{ changed=($plan.Files.Count -gt 0); binary_changed=$flags[$OutputPath]; metadata_changed=$flags[$MetadataPath] }
}

function Receive-Installer {
    param($Info,[string]$Path)
    $request = [Net.HttpWebRequest]::Create($Info.final_url)
    $request.AllowAutoRedirect = $false
    $request.UserAgent = 'mumu-magisk-1click-ci'
    $request.Referer = 'https://www.mumuplayer.com/download/'
    $request.Timeout = $request.ReadWriteTimeout = 30000
    $watch = [Diagnostics.Stopwatch]::StartNew()
    $response = $request.GetResponse()
    try {
        if ([int]$response.StatusCode -ne 200 -or $response.ContentLength -ne [long]$Info.content_length) {
            throw 'Unexpected download response or changed Content-Length.'
        }
        $inputStream = $response.GetResponseStream()
        $output = [IO.File]::Open($Path,'CreateNew','Write','None')
        try {
            $buffer = [byte[]]::new(65536)
            while ($output.Length -lt $response.ContentLength) {
                $remaining = 120000 - $watch.ElapsedMilliseconds
                if ($remaining -le 0) { throw 'Installer download exceeded 120 seconds.' }
                if ($inputStream.CanTimeout) { $inputStream.ReadTimeout = [Math]::Min(30000L, $remaining) }
                $read = $inputStream.Read($buffer,0,$buffer.Length)
                if (-not $read) { throw 'Installer download was interrupted.' }
                $output.Write($buffer,0,$read)
            }
            $output.Flush($true)
        } finally { $output.Dispose() }
    } finally { $response.Close() }
}

function Save-MuMuInstaller {
    param($Info,[string]$OutputPath,[string]$MetadataPath)
    Assert-MuMuDownloadUrl $Info.final_url -Final
    if ([string]$Info.content_length -notmatch '\A[1-9][0-9]{0,8}\z' -or [long]$Info.content_length -gt 128MB -or
        [string]$Info.final_md5_hex -notmatch '\A[0-9a-f]{32}\z') { throw 'Missing installer size or checksum.' }
    if (-not $OutputPath) { $OutputPath = 'MuMuInstaller_Global.exe' }
    if (-not $MetadataPath) { $MetadataPath = 'installer-url.txt' }
    $binary = Assert-LocalPath ($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath))
    $metadata = Assert-LocalPath ($ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($MetadataPath))
    if ($binary -eq $metadata) { throw 'Installer and metadata output paths must be different.' }
    foreach ($path in $binary,$metadata) {
        Assert-NoLinks $path
        if ([IO.Directory]::Exists($path)) { throw "Output is a directory: $path" }
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($path))
    }
    $id = [Guid]::NewGuid().ToString('N')
    $temporaryOutput = "$binary.$id.download.exe"
    $temporaryMetadata = "$metadata.$id.tmp"
    try {
        Write-Log "Downloading $($Info.final_url)"
        Receive-Installer $Info $temporaryOutput
        $sha256 = Assert-OfficialMuMuInstaller $temporaryOutput @{ ContentLength=$Info.content_length; MD5=$Info.final_md5_hex }
        $lines = @(
            'Global MuMu installer resolved via official API.',
            'ArtifactType=WindowsBootstrap',
            "MetadataVersion=$($Info.metadata_version)",
            "MetadataUpdateTimeUtc=$($Info.metadata_update_time_utc)",
            "CdnFile=$([IO.Path]::GetFileName(([Uri]$Info.final_url).AbsolutePath))",
            "ContentLength=$($Info.content_length)",
            "MD5=$($Info.final_md5_hex)",
            "SHA256=$sha256",
            "ETag=$($Info.final_etag)",
            "LastModified=$($Info.final_last_modified)",
            "DownloadApi=$($Info.download_api)"
        )
        if ($lines -match '[\r\n]') { throw 'Unexpected line break in installer metadata.' }
        Write-NewFile $temporaryMetadata ([Text.Encoding]::UTF8.GetBytes(($lines -join "`n") + "`n"))
        $checked = Read-InstallerMetadata $temporaryMetadata
        $published = Publish-InstallerFiles $temporaryOutput $temporaryMetadata $binary $metadata $sha256
        return [pscustomobject]@{
            output_path=$binary; metadata_path=$metadata; filename=$Info.filename; content_length=$Info.content_length
            md5=$checked.MD5; sha256=$sha256; metadata_version=$checked.MetadataVersion; final_url=$Info.final_url
            changed=$published.changed; binary_changed=$published.binary_changed; metadata_changed=$published.metadata_changed
        }
    } finally {
        foreach ($path in $temporaryOutput,$temporaryMetadata) {
            if ([IO.File]::Exists($path)) { [IO.File]::Delete($path) }
        }
    }
}

function Show-Help {
    Write-Host @'
Usage:
  powershell -NoProfile -ExecutionPolicy RemoteSigned -File scripts\MuMuConfig.ps1 -Action Setup [options]
  powershell -NoProfile -ExecutionPolicy RemoteSigned -File scripts\MuMuConfig.ps1 -Action Restore [options]

Actions:
  Setup                  Patch non-base MuMu instances for root + writable system.
  Restore                Restore backups of the config files managed by Setup.
  RepairBasePaths         Repair verified MuMu V2 engine/base path relocations only.
  FindInstall            Print discovered installs.
  InspectInstallConfigs  List install-level JSON/INI files under configs, nx_device, nx_main.
  ResolveDownload        Resolve current Global Windows installer metadata and redirect URL.
  DownloadInstaller      Download current Global installer and write installer-url.txt.

Options:
  --edition auto|global|chinese|all   Default: auto. Auto prefers Global, then Chinese.
  --dry-run                           Report changes without writing files.
  --no-kill                           Do not stop MuMu processes/services.
  --install-root PATH                 Use a specific install root and discover its configured VM path.
  --registry-root PATH                Test hook for an alternate uninstall registry root.
  --user-data-root PATH               Test hook for alternate %APPDATA%\Netease root.
  --classes-root PATH                 Test hook for alternate HKCU Software\Classes root.
  --output PATH                       Installer output path for DownloadInstaller.
  --metadata PATH                     Metadata output path for DownloadInstaller.
  --json                              Emit machine-readable JSON for the selected action.
'@
}

function Invoke-Main {
    if ($args -contains '--json' -or $args -contains '-json') { $script:Options.Json = $true }
    Read-Arguments @args

    switch ($script:Options.Action) {
        'Help' {
            Show-Help
            return 0
        }
        'Resolvedownload' {
            $result = Resolve-MuMuDownload
            if ($script:Options.Json) {
                Write-JsonResult $result
            } else {
                Write-Host "Metadata version: $($result.metadata_version)"
                Write-Host "Metadata update time: $($result.metadata_update_time_utc)"
                Write-Host "Installer URL: $($result.final_url)"
                Write-Host "Filename: $($result.filename)"
                Write-Host "Content-Length: $($result.content_length)"
                Write-Host "MD5: $($result.final_md5_hex)"
                Write-Host "Status chain: $($result.status_chain -join ' -> ')"
            }
            return 0
        }
        'Downloadinstaller' {
            if ($script:Options.DryRun) { throw 'Use ResolveDownload to inspect the release without writing files.' }
            $info = Resolve-MuMuDownload
            $result = Save-MuMuInstaller -Info $info -OutputPath $script:Options.OutputPath -MetadataPath $script:Options.MetadataPath
            if ($script:Options.Json) {
                Write-JsonResult $result
            } else {
                Write-Host "Downloaded: $($result.output_path)"
                Write-Host "Metadata: $($result.metadata_path)"
                Write-Host "Content-Length: $($result.content_length)"
                Write-Host "MD5: $($result.md5)"
            }
            return 0
        }
        'Findinstall' {
            $installs = @(Find-MuMuInstall -Edition $script:Options.Edition)
            if ($script:Options.Json) {
                Write-JsonResult $installs
            } else {
                foreach ($install in $installs) {
                    Write-Host "$($install.edition_name): $($install.install_root)"
                }
            }
            if ($installs.Count -eq 0) { return 1 }
            return 0
        }
        'Inspectinstallconfigs' {
            $installs = @(Find-MuMuInstall -Edition $script:Options.Edition)
            if ($installs.Count -eq 0) {
                throw "No MuMu install found for edition '$($script:Options.Edition)'."
            }

            $result = @($installs | ForEach-Object {
                [pscustomobject]@{
                    edition      = $_.edition
                    install_root = $_.install_root
                    files        = @(Get-InstallLevelConfigFiles -InstallRoot $_.install_root)
                }
            })

            if ($script:Options.Json) {
                Write-JsonResult $result
            } else {
                foreach ($install in $result) {
                    Write-Host "$($install.edition): $($install.install_root)"
                    foreach ($file in $install.files) {
                        Write-Host "  $file"
                    }
                }
            }
            return 0
        }
        'Repairbasepaths' {
            $installs = @(Find-MuMuInstall -Edition $script:Options.Edition)
            if ($installs.Count -eq 0) {
                throw "No MuMu install found for edition '$($script:Options.Edition)'."
            }

            $plan = New-ChangePlan

            $results = @($installs | ForEach-Object {
                [pscustomobject]@{
                    edition           = $_.edition
                    install_root      = $_.install_root
                    vms_path          = $_.vms_path
                    engine_base_paths = @(Repair-MuMuBaseImagePaths -Install $_ -Plan $plan)
                    dry_run           = $script:Options.DryRun
                }
            })

            Invoke-ChangePlan $plan $installs
            if ($script:Options.Json) {
                Write-JsonResult $results
            } else {
                foreach ($installResult in $results) {
                    Write-Host "$($installResult.edition): $($installResult.install_root)"
                    foreach ($basePath in $installResult.engine_base_paths) {
                        Write-Host "  $($basePath.status): $($basePath.expected_dir)"
                    }
                }
            }
            return 0
        }
        'Setup' {
            $installs = @(Find-MuMuInstall -Edition $script:Options.Edition)
            if ($installs.Count -eq 0) {
                throw "No MuMu install found for edition '$($script:Options.Edition)'."
            }

            $plan = New-ChangePlan

            $results = @($installs | ForEach-Object { Invoke-SetupInstall -Install $_ -Plan $plan })
            $instances = @($results | Measure-Object -Property instances_processed -Sum).Sum
            if ($instances -lt 1) {
                throw 'No non-base MuMu instances with target config files were found.'
            }

            Invoke-ChangePlan $plan $installs
            foreach ($file in $plan.Files) { Write-Log "Setup $($file.Path)" }
            if ($script:Options.Json) {
                Write-JsonResult $results
            } else {
                $changed = @($results | Measure-Object -Property files_changed -Sum).Sum
                $wouldChange = @($results | Measure-Object -Property files_would_change -Sum).Sum
                $registryChanged = @($results | Measure-Object -Property registry_changed -Sum).Sum
                $registryWouldChange = @($results | Measure-Object -Property registry_would_change -Sum).Sum
                if ($script:Options.DryRun) {
                    Write-Host "Done. Files that would change: $wouldChange; registry associations that would change: $registryWouldChange"
                } else {
                    Write-Host "Done. Files changed: $changed; registry associations changed: $registryChanged"
                }
            }
            return 0
        }
        'Restore' {
            $installs = @(Find-MuMuInstall -Edition $script:Options.Edition)
            if ($installs.Count -eq 0) {
                throw "No MuMu install found for edition '$($script:Options.Edition)'."
            }

            $plan = New-ChangePlan

            $results = @($installs | ForEach-Object { Invoke-RestoreInstall -Install $_ -Plan $plan })
            Invoke-ChangePlan $plan $installs
            $restored = $plan.Files.Count
            $registryRestored = $plan.Registry.Count
            foreach ($file in $plan.Files) { Write-Log "Restore $($file.Path)" }
            if ($script:Options.Json) {
                Write-JsonResult $results
            } else {
                if ($script:Options.DryRun) { Write-Host "Would restore $restored files and $registryRestored associations." }
                else { Write-Host "Restored $restored files and $registryRestored associations." }
            }
            if (($restored + $registryRestored) -lt 1 -and -not ($results.backups_found -gt 0)) {
                Write-Log 'No matching configuration backups were found.'
                return 1
            }
            return 0
        }
        default {
            throw "Unknown action '$($script:Options.Action)'."
        }
    }
}

# The updater imports this standalone helper without executing a CLI action.
if ($MyInvocation.InvocationName -eq '.') { return }

try {
    $exitCode = Invoke-Main @args
    exit $exitCode
} catch {
    $message = $_.Exception.Message
    if ($env:MUMU_DEBUG) {
        $message = "$message`n$($_.ScriptStackTrace)"
    }
    if ($script:Options.Json) {
        Write-JsonResult ([pscustomobject]@{
            error = $message
        })
    } else {
        [Console]::Error.WriteLine($message)
    }
    exit 1
}
