#requires -Version 7.0
param(
    [Parameter(Mandatory)][string]$Installer,
    [Parameter(Mandatory)][string]$PluginBinary
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$fixture = New-Item -ItemType Directory (Join-Path ([IO.Path]::GetTempPath()) ('FaderSync-test-' + [guid]::NewGuid()))
$releases = 'https://github.com/obsproject/obs-studio/releases/download'
$fixtures = [ordered]@{
    '30.0.0' = '016d659a488df07f386e8f2ce7a7db977a788db4ac65e6af1119e326a76d44bf'
    '32.2.2' = '4d6e40e3ab155f56b30de517380566a206d74b63cdf5ad49aa596924768f97e1'
    '33.0.0' = '3369a3ecd67b5669a8a08d77357f87cc786d1fba42fbbd1054d841a69f6271a7'
}
$version = (Get-Item -LiteralPath $PluginBinary).VersionInfo.ProductVersion.TrimEnd()
$pluginHash = (Get-FileHash -LiteralPath $PluginBinary).Hash
$licenseHash = (Get-FileHash -LiteralPath (Join-Path (Split-Path -Parent $PluginBinary) 'LICENSE')).Hash

function Invoke-Setup($Program, $Case, $Target = '') {
    $log = Join-Path $fixture.FullName "$Case.log"
    $arguments = @('/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', "/LOG=`"$log`"")
    if ($Target) { $arguments += "/OBS=`"$Target`"", '/MODE=portable' }
    $process = Start-Process $Program -ArgumentList $arguments -Wait -PassThru
    if ($process.ExitCode -ne 0) {
        Get-Content -LiteralPath $log -ErrorAction SilentlyContinue | Write-Host
        throw "Setup returned exit code $($process.ExitCode) for $Case."
    }
}

function Get-FixtureRegistration($Directory) {
    Get-ChildItem -LiteralPath 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall' |
        Get-ItemProperty | Where-Object {
            $_.PSChildName -like 'FaderSyncPlugin-portable-*_is1' -and
            $_.InstallLocation -and $_.InstallLocation.TrimEnd('\') -eq $Directory
        }
}

function Test-ObsStartup($Root, $ObsVersion) {
    $bin = Join-Path $Root 'bin/64bit'
    $process = Start-Process (Join-Path $bin 'obs64.exe') -WorkingDirectory $bin `
        -ArgumentList '--portable', '--disable-shutdown-check', '--disable-updater', '--multi' -PassThru
    try {
        $logDirectory = Join-Path $Root 'config/obs-studio/logs'
        for ($attempt = 0; $attempt -lt 30; $attempt++) {
            $latest = Get-ChildItem $logDirectory -Filter '*.txt' -ErrorAction SilentlyContinue |
                Sort-Object LastWriteTime -Descending | Select-Object -First 1
            if ($latest) {
                $log = Get-Content -LiteralPath $latest.FullName -Raw
                if ($log -match 'Plugin load failed:|Failed to initialize video[:.]|Tried to register obs_source_info') { break }
                if ($log -match '==== Startup complete') {
                    $target = [regex]::Escape($version)
                    if ($log -match "(?m)Loading FaderSyncPlugin v$target\r?$" -and
                        $log -match '(?m)^\S+:[ \t]+FaderSyncPlugin\.dll[ \t]*\r?$' -and -not $process.HasExited) {
                        Write-Host "OBS $ObsVersion loaded Fader Sync v$version and completed startup."
                        return
                    }
                    break
                }
            }
            if ($process.HasExited) { break }
            Start-Sleep -Seconds 1
        }
        if ($latest) { Get-Content -LiteralPath $latest.FullName -Tail 50 | Write-Host }
        throw "OBS $ObsVersion did not complete startup with Fader Sync v$version."
    }
    finally {
        if (-not $process.HasExited -and (-not $process.CloseMainWindow() -or -not $process.WaitForExit(8000))) {
            $process.Kill($true)
            $process.WaitForExit()
        }
    }
}

$registryRoot = 'HKLM:\SOFTWARE\FaderSyncPlugin'
$hadRegistryRoot = Test-Path -LiteralPath $registryRoot
$installations = @()
try {
    foreach ($obsVersion in $fixtures.Keys) {
        $filename = if ($obsVersion -eq '30.0.0') { 'OBS-Studio-30.0.zip' } else { "OBS-Studio-$obsVersion-Windows-x64.zip" }
        $archive = Join-Path $fixture.FullName $filename
        Invoke-WebRequest "$releases/$obsVersion/$filename" -OutFile $archive
        if ((Get-FileHash -LiteralPath $archive).Hash -ne $fixtures[$obsVersion]) { throw 'OBS archive checksum mismatch.' }
        $target = Join-Path $fixture.FullName "Portable OBS $obsVersion"
        [IO.Compression.ZipFile]::ExtractToDirectory($archive, $target)
        $marker = Join-Path $target 'portable_mode.txt'
        $null = New-Item -ItemType File -Path $marker -Force
        $keyBytes = [Text.Encoding]::Unicode.GetBytes($target.ToLowerInvariant())
        $id = 'portable-' + [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($keyBytes)).ToLowerInvariant()
        $legacy = ([version]$obsVersion).Major -lt 33
        $dll = Join-Path $target $(if ($legacy) { 'obs-plugins/64bit/FaderSyncPlugin.dll' } else { 'plugins/FaderSyncPlugin/FaderSyncPlugin.dll' })
        $root = Join-Path $target $(if ($legacy) { 'data/obs-plugins/FaderSyncPlugin' } else { 'plugins/FaderSyncPlugin' })
        $license = Join-Path $root 'LICENSE'
        $rollback = Join-Path $env:LOCALAPPDATA "FaderSyncPlugin-rollback-$id"
        if ((Test-Path -LiteralPath $root) -or (Test-Path -LiteralPath $rollback) -or
            @(Get-FixtureRegistration $root).Count -ne 0) {
            throw "Expected a new fixture directory: $root"
        }
        $case = [pscustomobject]@{
            Version = $obsVersion; Key = $id; Root = $root; Dll = $dll; License = $license; Rollback = $rollback
            Registration = $null; Keep = ''; Removed = $false
        }
        $installations += $case
        Invoke-Setup $Installer "install-$obsVersion" $target
        $records = @(Get-FixtureRegistration $root)
        if ($records.Count -ne 1) { throw "Expected one uninstall entry for $target." }
        $case.Registration = $records[0]
        $uninstaller = $case.Registration.UninstallString.Trim('"')
        if ((Split-Path -Parent $uninstaller) -ne $root -or
            (Split-Path -Leaf $uninstaller) -notmatch '^unins[0-9]{3}\.exe$' -or
            -not (Test-Path -LiteralPath $uninstaller -PathType Leaf) -or
            -not (Test-Path -LiteralPath ([IO.Path]::ChangeExtension($uninstaller, '.dat')) -PathType Leaf)) {
            throw "Unexpected uninstaller files for $target."
        }
        if ((Get-FileHash -LiteralPath $dll).Hash -ne $pluginHash -or (Get-FileHash -LiteralPath $license).Hash -ne $licenseHash) {
            throw "Setup did not install the expected DLL and LICENSE for OBS $obsVersion."
        }
        if ((Test-Path -LiteralPath (Join-Path $root 'data')) -or (Test-Path -LiteralPath $rollback)) {
            throw "Setup left an unused data directory or temporary rollback files for OBS $obsVersion."
        }
        if ($obsVersion -eq '32.2.2') {
            $case.Keep = Join-Path $root 'keep.txt'
            Set-Content -LiteralPath $case.Keep -Value 'A file owned by the user.' -NoNewline
        }
        Test-ObsStartup $target $obsVersion
    }

    foreach ($case in $installations) {
        $uninstaller = $case.Registration.UninstallString.Trim('"')
        Invoke-Setup $uninstaller "uninstall-$($case.Version)"
        $case.Removed = $true
        foreach ($path in @($case.Dll, $case.License, $case.Rollback, $uninstaller,
                [IO.Path]::ChangeExtension($uninstaller, '.dat'), [IO.Path]::ChangeExtension($uninstaller, '.msg'),
                $case.Registration.PSPath,
                "$registryRoot\Installations\$($case.Key)")) {
            if (Test-Path -LiteralPath $path) { throw "Uninstall left $path for OBS $($case.Version)." }
        }
        if ($case.Keep) {
            if ((Get-Content -LiteralPath $case.Keep -Raw) -ne 'A file owned by the user.') {
                throw 'Uninstall changed a file owned by the user.'
            }
        } elseif (Test-Path -LiteralPath $case.Root) { throw "Uninstall left the empty folder $($case.Root)." }

        foreach ($other in ($installations | Where-Object { -not $_.Removed })) {
            if (-not (Test-Path -LiteralPath $other.Registration.PSPath) -or
                -not (Test-Path -LiteralPath "$registryRoot\Installations\$($other.Key)") -or
                (Get-FileHash -LiteralPath $other.Dll).Hash -ne $pluginHash -or
                (Get-FileHash -LiteralPath $other.License).Hash -ne $licenseHash) {
                throw "Uninstall affected the separate OBS $($other.Version) Portable installation."
            }
        }
        Write-Host "Uninstall cleaned OBS $($case.Version) before fixture cleanup and preserved other installations."
    }
    if (-not $hadRegistryRoot -and (Test-Path -LiteralPath $registryRoot)) {
        throw 'Uninstall left an empty parent registry key for plugin installation records.'
    }
}
finally {
    $hive = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine', 'Registry64')
    try {
        foreach ($case in $installations) {
            foreach ($item in (Get-FixtureRegistration $case.Root)) {
                $hive.DeleteSubKeyTree("SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\$($item.PSChildName)", $false)
            }
            $hive.DeleteSubKeyTree("SOFTWARE\FaderSyncPlugin\Installations\$($case.Key)", $false)
            if (Test-Path -LiteralPath $case.Rollback) { Remove-Item -LiteralPath $case.Rollback -Recurse -Force }
        }
    }
    finally { $hive.Dispose() }
    Remove-Item -LiteralPath $fixture.FullName -Recurse -Force
}
