[CmdletBinding()]
param(
    [string]$RepositoryRoot,
    [switch]$VerifyOnly
)

$ErrorActionPreference = 'Stop'
if ([string]::IsNullOrWhiteSpace($RepositoryRoot)) { $RepositoryRoot = Split-Path -Parent $PSScriptRoot }

# Keep verification and two-file publication identical to DownloadInstaller.
. (Join-Path $PSScriptRoot 'MuMuConfig.ps1')
$script:Options.Json = $true

function Update-MuMuInstaller {
    param([string]$Root, [switch]$VerifyOnly)

    $rootPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Root)
    if (-not [IO.Directory]::Exists($rootPath)) { throw "Repository directory does not exist: $rootPath" }
    $installerPath = Join-Path $rootPath 'MuMuInstaller_Global.exe'
    $metadataPath = Join-Path $rootPath 'installer-url.txt'
    if ($VerifyOnly) {
        $metadata = Read-InstallerMetadata -Path $metadataPath
        $sha256 = Assert-OfficialMuMuInstaller -Path $installerPath -Metadata $metadata
        return [pscustomobject]@{ changed = $false; binary_changed = $false; metadata_changed = $false; version = $metadata.MetadataVersion; sha256 = $sha256 }
    }

    for ($attempt = 1; $attempt -le 3; $attempt++) {
        try {
            $info = Resolve-MuMuDownload
            $result = Save-MuMuInstaller $info $installerPath $metadataPath
            return [pscustomobject]@{
                changed=$result.changed; binary_changed=$result.binary_changed
                metadata_changed=$result.metadata_changed; version=$result.metadata_version; sha256=$result.sha256
            }
        } catch [Net.WebException] {
            if ($attempt -eq 3) { throw }
            [Console]::Error.WriteLine("Download attempt $attempt failed. Retrying. $_")
            Start-Sleep -Seconds (2 * $attempt)
        }
    }
}

try {
    $result = Update-MuMuInstaller -Root $RepositoryRoot -VerifyOnly:$VerifyOnly
    if ($env:GITHUB_OUTPUT) {
        [IO.File]::AppendAllText($env:GITHUB_OUTPUT, "changed=$($result.changed.ToString().ToLowerInvariant())`nversion=$($result.version)`n", (New-Object Text.UTF8Encoding($false)))
    }
    if ($env:GITHUB_STEP_SUMMARY) {
        $summary = @(
            '### Global MuMu Windows download', '',
            "- Recorded player version: $($result.version)",
            '- Artifact: official Windows bootstrap EXE; its bytes can remain unchanged across player releases.',
            "- Binary changed: $($result.binary_changed)",
            "- Metadata changed: $($result.metadata_changed)",
            "- SHA-256: $($result.sha256)",
            '- Size, MD5, SHA-256, and NetEase Authenticode signature verified.'
        ) -join "`n"
        [IO.File]::AppendAllText($env:GITHUB_STEP_SUMMARY, $summary + "`n", (New-Object Text.UTF8Encoding($false)))
    }
    $result | ConvertTo-Json
    exit 0
} catch {
    [Console]::Error.WriteLine($_.Exception.Message)
    exit 1
}
