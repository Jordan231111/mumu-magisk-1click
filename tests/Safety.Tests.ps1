$ErrorActionPreference = 'Stop'
$repoRoot = Split-Path -Parent $PSScriptRoot
$fixture = Join-Path ([IO.Path]::GetTempPath()) ('mumu-safety-' + [guid]::NewGuid().ToString('N'))
$reg = 'HKCU:\Software\' + [IO.Path]::GetFileName($fixture)
function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}
function Assert-Refused([scriptblock]$Operation, [string]$Message) {
    try { $null = & $Operation } catch { return }
    throw $Message
}

try {
    $scriptFile = Join-Path $repoRoot 'scripts\MuMuConfig.ps1'
    $code = [IO.File]::ReadAllText($scriptFile)
    . ([scriptblock]::Create($code.Substring(0, $code.LastIndexOf("`ntry {"))))
    $script:Options.Json = $true
    $script:Options.NoKill = $true
    $script:Options.ClassesRoot = $reg
    $script:Options.UserDataRoot = "$fixture\user"
    $script:Options.InstallRoot = "$fixture\MuMuPlayerGlobal-12.0"
    $vms = "$($script:Options.InstallRoot)\vms"
    $customer = '{"setting":{"other_setting":{"root_mode":0},"disk_share":{"mode":{"choose":"readonly"}}},"customer":{"app_keptlive":true},"unrelated":[null,"2025-01-02T03:04:05+03:00",true]}'
    $vm = '{"vm":{"system_vdi":{"sharable":"Readonly"}}}'
    function New-TestConfig($Name) {
        $dir = "$vms\$Name\configs"
        [void][IO.Directory]::CreateDirectory($dir)
        [IO.File]::WriteAllText("$dir\customer_config.json", $customer)
        [IO.File]::WriteAllText("$dir\vm_config.json", $vm)
        return $dir
    }
    $first = New-TestConfig 'MuMuPlayerGlobal-12.0-1'
    $last = New-TestConfig 'MuMuPlayerGlobal-12.0-2'
    $foreign = New-TestConfig 'MuMuPlayer-12.0-0'
    $unrelated = New-TestConfig 'other'
    $unsupported = New-TestConfig 'MuMuPlayerGlobal-15.0-0'
    $install = @(Find-MuMuInstall global)[0]
    $firstFile = "$first\customer_config.json"
    foreach ($bad in @('{', '', '{}', '[]', '{"vm":{"system_vdi":{"sharable":null}}}')) {
        [IO.File]::WriteAllText("$last\vm_config.json", $bad)
        Assert-Refused { Invoke-SetupInstall $install } 'Bad required config accepted.'
        Assert-True (-not [IO.File]::Exists("$firstFile.bak") -and [IO.File]::ReadAllText($firstFile) -ceq $customer) 'Partial setup before validation.'
    }
    [IO.File]::WriteAllText("$last\vm_config.json", $vm)
    [IO.File]::WriteAllText("$firstFile.bak", '{')
    Assert-Refused { Invoke-SetupInstall $install } 'Damaged first backup accepted.'
    [IO.File]::Delete("$firstFile.bak")
    $lock = [IO.File]::Open("$last\vm_config.json", 'Open', 'Read', 'Read')
    try { Assert-Refused { Invoke-SetupInstall $install } 'A locked file did not fail setup.' }
    finally { $lock.Dispose() }
    Assert-True ([IO.File]::ReadAllText($firstFile) -ceq $customer) 'Replacement failure left earlier files changed.'
    $assoc = "$reg\.apk"
    $null = New-Item -Path $assoc -Force
    Set-ItemProperty -LiteralPath $assoc -Name '(default)' -Value 'MuMuPlayerGlobal.apk'
    $result = Invoke-SetupInstall $install
    Assert-True ($result.instances_processed -eq 2 -and $result.files_changed -eq 4) 'Setup changed the wrong instances.'
    foreach ($dir in @($foreign,$unrelated,$unsupported)) {
        Assert-True (-not [IO.File]::Exists("$dir\customer_config.json.bak")) "Touched $dir"
    }
    $text = [IO.File]::ReadAllText($firstFile)
    Assert-True ($text -match '"root_mode":\s*1' -and $text.Contains('2025-01-02T03:04:05+03:00')) 'Types or timestamps changed.'
    Assert-True ((Get-Item -LiteralPath $assoc).GetValue('') -ceq '') 'Expected a cleared association.'
    Set-ItemProperty -LiteralPath $assoc -Name '(default)' -Value 'New.App'
    [IO.File]::WriteAllText("$last\vm_config.json.bak", '{}')
    Assert-Refused { Invoke-RestoreInstall $install } 'Invalid restore source accepted.'
    Assert-True ([IO.File]::ReadAllText($firstFile) -ceq $text) 'Partial restore before backup validation.'
    [IO.File]::WriteAllText("$last\vm_config.json.bak", $vm)
    $script:Options.DryRun = $true
    $dry = Invoke-RestoreInstall $install
    Assert-True ($dry.files_restored -eq 0 -and $dry.files_would_restore -eq 4 -and [IO.File]::ReadAllText($firstFile) -ceq $text) 'Restore dry run misreported or modified files.'
    $script:Options.DryRun = $false
    $result = Invoke-RestoreInstall $install
    Assert-True ($result.files_restored -eq 4 -and [IO.File]::ReadAllText($firstFile) -ceq $customer) 'Original bytes were not restored.'
    Assert-True ((Get-Item -LiteralPath $assoc).GetValue('') -ceq 'New.App') 'Restore overwrote a subsequent user choice.'
    Assert-True ((Invoke-RestoreInstall $install).files_restored -eq 0) 'Repeated restore rewrote unchanged files.'
    $junction = "$vms\MuMuPlayerGlobal-12.0-9"
    $null = New-Item -ItemType Junction -Path $junction -Target (Split-Path $unrelated)
    Assert-Refused { Invoke-SetupInstall $install } 'Setup traversed a junction.'
    Assert-Refused { Read-Arguments -Action Restore Setup } 'An extra action overrode Restore.'
    [IO.Directory]::Delete($junction)
    $engine = "$($install.install_root)\nx_device\12.0\vms\MuMuPlayerGlobal-12.0-base"
    [void][IO.Directory]::CreateDirectory($engine)
    $vdi = "$engine\system.vdi"
    $header = [Text.Encoding]::ASCII.GetBytes('<<< Oracle VM VirtualBox Disk Image >>>'.PadRight(64,[char]0))
    [IO.File]::WriteAllBytes($vdi,$header)
    Assert-Refused { Repair-MuMuBaseImagePaths $install } 'A truncated VDI was accepted.'
    $header += [byte[]]@(127,16,218,190,1,0,1,0,144,1,0,0)
    $header += [byte[]]::new(396)
    [IO.File]::WriteAllBytes($vdi,$header)
    $otherEngine = "$($install.install_root)\nx_device\other\vms\MuMuPlayerGlobal-12.0-base"
    [void][IO.Directory]::CreateDirectory($otherEngine)
    [IO.File]::WriteAllBytes("$otherEngine\system.vdi",$header)
    Assert-Refused { Repair-MuMuBaseImagePaths $install } 'Ambiguous VDIs were accepted.'
    [IO.File]::Delete("$otherEngine\system.vdi")
    [IO.Directory]::Delete($otherEngine)
    $junction = "$vms\MuMuPlayerGlobal-12.0-base"
    $outside = "$fixture\outside"
    [void][IO.Directory]::CreateDirectory($outside)
    [IO.File]::WriteAllBytes("$outside\system.vdi",$header)
    $null = New-Item -ItemType Junction -Path $junction -Target $outside
    Assert-Refused { Repair-MuMuBaseImagePaths $install } 'An outside-root VDI was accepted.'
    [IO.Directory]::Delete($junction)
    $userPath = "$fixture\user\MuMuPlayerGlobal\configs"
    [void][IO.Directory]::CreateDirectory($userPath)
    $userConfig = "$userPath\nx_main.json"
    [IO.File]::WriteAllText($userConfig,'{"setting":{"apk_association":"1"}}')
    $empty = "$fixture\empty\vms"
    [void][IO.Directory]::CreateDirectory($empty)
    $noInstance = [pscustomobject]@{install_root="$fixture\empty"; vms_path=$empty; edition='global'}
    Assert-Refused { Invoke-SetupInstall $noInstance } 'Setup accepted an empty installation.'
    Assert-True (-not [IO.File]::Exists("$userConfig.bak")) 'Empty setup modified user data.'
    $custom = "$fixture\custom & [edition] !"
    $null = [IO.Directory]::CreateDirectory("$custom\configs")
    $null = [IO.Directory]::CreateDirectory("$custom\migrated\MuMuPlayer-12.0-1")
    $config = "$custom\configs\install_config.json"
    [IO.File]::WriteAllText($config,'{"engines":{"legacy":{"vms":{"install_dir":"migrated"}}}}')
    $script:Options.InstallRoot = $custom
    $cn = @(Find-MuMuInstall auto)
    Assert-True ($cn.Count -eq 1 -and $cn[0].edition -eq 'chinese' -and $cn[0].vms_path -eq "$custom\migrated") 'Custom Chinese VMS path misidentified.'
    [IO.File]::WriteAllText($config,'{"engines":{"bad":{"vms":{"install_dir":"../outside"}}}}')
    Assert-Refused { Find-MuMuInstall auto } 'Outside installation root accepted.'
    Write-Host 'Configuration safety tests passed.'
} finally {
    if ($junction -and (Test-Path -LiteralPath $junction) -and (Get-Item -LiteralPath $junction).LinkType -eq 'Junction') { [IO.Directory]::Delete($junction) }
    if (Test-Path -LiteralPath $reg) { Remove-Item -LiteralPath $reg -Recurse -Force }
    if ([IO.Path]::GetFileName($fixture) -match '^mumu-safety-[a-f0-9]{32}$' -and [IO.Directory]::Exists($fixture)) {
        Remove-Item -LiteralPath $fixture -Recurse -Force
    }
}
