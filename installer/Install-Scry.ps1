<#
.SYNOPSIS
    Installs, updates or removes the Scry addon for WoW: Forever.

.DESCRIPTION
    Finds the World of Warcraft installation, downloads the newest Scry release
    from GitHub, checks its SHA-256 against the release's SHA256SUMS and swaps it
    into _forever_\Interface\AddOns\Scry. Running it again updates Scry. Your
    recorded data (WTF\...\SavedVariables\Scry.lua) is never touched.

    One-liner (PowerShell):
        irm https://github.com/Tuhis/scry/releases/latest/download/Install-Scry.ps1 | iex
    With options:
        & ([scriptblock]::Create((irm https://github.com/Tuhis/scry/releases/latest/download/Install-Scry.ps1))) -Uninstall

.PARAMETER WowDir
    The World of Warcraft folder (the one that contains _forever_). Found automatically when omitted.
.PARAMETER Version
    Install this version (e.g. 0.3.0) instead of the newest one.
.PARAMETER Check
    Only report the installed and the newest version.
.PARAMETER Uninstall
    Remove the addon. Recorded data is kept.
.PARAMETER Force
    Reinstall the same version, or replace a developer build made by ./dev deploy.
.PARAMETER Yes
    Do not ask questions; take the first WoW installation found and accept warnings.
#>
[CmdletBinding()]
param(
    [string]$WowDir,
    [string]$Version,
    [switch]$Check,
    [switch]$Uninstall,
    [switch]$Force,
    [switch]$Yes,
    [string]$Repository = 'Tuhis/scry'
)

# Keep this file ASCII and compatible with Windows PowerShell 5.1: it is what
# players have. ./dev check enforces both. It must also work when run through
# `irm | iex`, which runs it in the caller's session: never call `exit` there,
# and never change the caller's preferences at script scope.

$script:AddonName = 'Scry'
$script:Flavor = '_forever_'
$script:InstallMarker = '.scry-install.json'
$script:DevMarker = '.scry-deploy.json'

function Write-Step([string]$Message) { Write-Host $Message }
function Write-Warn([string]$Message) { Write-Host "WARNING: $Message" -ForegroundColor Yellow }

# ------------------------------------------------------------ finding the game

function ConvertTo-WowBase([string]$Path) {
    # Normalizes a path from any source to the WoW base folder: strips trailing
    # separators and a trailing flavor folder (_forever_, _classic_era_, ...). The
    # Blizzard registry value points at the last used flavor, e.g.
    # C:\Program Files (x86)\World of Warcraft\_forever_\
    if ([string]::IsNullOrWhiteSpace($Path)) { return $null }
    $p = $Path.Trim().Trim('"') -replace '[\\/]+$', ''
    if ($p -match '^(.*)[\\/]_[A-Za-z0-9_]+_$') { $p = $Matches[1] }
    if ($p -eq '') { return $null }
    return $p
}

function Test-WowBase([string]$Base) {
    if (-not $Base) { return $false }
    # Windows PowerShell 5.1's Join-Path throws for a drive that does not exist
    # (an unplugged disk in a remembered path or in product.db).
    try { return Test-Path -LiteralPath (Join-Path $Base $script:Flavor) -PathType Container } catch { return $false }
}

function Get-StatePath {
    $root = $env:LOCALAPPDATA
    if (-not $root) { $root = [Environment]::GetFolderPath('LocalApplicationData') }
    if (-not $root) { return $null }
    return Join-Path (Join-Path $root 'Scry') 'installer.json'
}

function Get-SavedWowPath {
    $file = Get-StatePath
    if (-not $file -or -not (Test-Path -LiteralPath $file)) { return @() }
    try { return @((Get-Content -LiteralPath $file -Raw | ConvertFrom-Json).wowDir) } catch { return @() }
}

function Save-WowPath([string]$Base) {
    $file = Get-StatePath
    if (-not $file) { return }
    try {
        $dir = Split-Path -Parent $file
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        [IO.File]::WriteAllText($file, (@{ wowDir = $Base } | ConvertTo-Json))
    } catch {
        Write-Verbose "could not remember the WoW folder: $_"
    }
}

function Get-WowProcessPath {
    # Executables of running game processes: <base>\_forever_\<name>.exe
    $paths = @()
    foreach ($proc in @(Get-Process -ErrorAction SilentlyContinue)) {
        $exe = $null
        try { $exe = $proc.Path } catch { $exe = $null }
        if ($exe -and $exe -match ('[\\/]' + [regex]::Escape($script:Flavor) + '[\\/][^\\/]+\.exe$')) {
            $paths += $exe -replace '[\\/][^\\/]+$', ''
        }
    }
    return $paths
}

function Get-WowRegistryPath {
    $paths = @()
    $keys = @(
        'HKLM:\SOFTWARE\WOW6432Node\Blizzard Entertainment\World of Warcraft',
        'HKLM:\SOFTWARE\Blizzard Entertainment\World of Warcraft'
    )
    foreach ($key in $keys) {
        $item = Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue
        if ($item -and $item.InstallPath) { $paths += [string]$item.InstallPath }
    }
    $uninstall = @(
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    foreach ($key in $uninstall) {
        foreach ($item in @(Get-ItemProperty -Path $key -ErrorAction SilentlyContinue)) {
            if ($item.DisplayName -like 'World of Warcraft*' -and $item.InstallLocation) {
                $paths += [string]$item.InstallLocation
            }
        }
    }
    return $paths
}

function Get-ProductDbPath([string]$File) {
    # Battle.net's list of installed games is a protobuf file. Instead of
    # decoding it, find path strings ("C:/...") and read each one's length
    # from the varint in front of it.
    if (-not $File) {
        if (-not $env:ProgramData) { return @() }
        $File = Join-Path $env:ProgramData 'Battle.net\Agent\product.db'
    }
    if (-not (Test-Path -LiteralPath $File -PathType Leaf)) { return @() }
    try { $bytes = [IO.File]::ReadAllBytes($File) } catch { return @() }
    $text = [Text.Encoding]::GetEncoding(28591).GetString($bytes)
    $paths = @()
    # No lookbehind here: the byte before the drive letter is the length, and it
    # may well read as a letter or digit. A false hit (the "s:/" of "https://")
    # fails the length checks or Test-WowBase later.
    foreach ($m in [regex]::Matches($text, '[A-Za-z]:[\\/]')) {
        $i = $m.Index
        if ($i -lt 1) { continue }
        $len = [int]$bytes[$i - 1]
        if ($len -ge 128) { continue }
        if ($i -ge 2 -and ($bytes[$i - 2] -band 0x80)) {
            $len = ([int]$bytes[$i - 2] -band 0x7f) -bor ($len -shl 7)
        }
        if ($len -lt 3 -or $i + $len -gt $bytes.Length) { continue }
        $paths += [Text.Encoding]::UTF8.GetString($bytes, $i, $len)
    }
    return $paths
}

function Get-CommonWowPath {
    $tails = @(
        'Program Files (x86)\World of Warcraft', 'Program Files\World of Warcraft',
        'World of Warcraft', 'Games\World of Warcraft', 'Battle.net\World of Warcraft'
    )
    $paths = @()
    foreach ($drive in @(Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue)) {
        if (-not $drive.Root) { continue }
        foreach ($tail in $tails) { $paths += Join-Path $drive.Root $tail }
    }
    return $paths
}

function Find-WowInstall {
    # -> list of distinct WoW base folders that contain _forever_, most reliable source first
    $sources = @(
        @{ Name = 'remembered from last run'; Get = { Get-SavedWowPath } },
        @{ Name = 'running game'; Get = { Get-WowProcessPath } },
        @{ Name = 'registry'; Get = { Get-WowRegistryPath } },
        @{ Name = 'Battle.net'; Get = { Get-ProductDbPath } },
        @{ Name = 'common folder'; Get = { Get-CommonWowPath } }
    )
    $found = @()
    $seen = @{}
    foreach ($source in $sources) {
        foreach ($raw in @(& $source.Get)) {
            $base = ConvertTo-WowBase $raw
            if (-not $base) { continue }
            $key = ($base -replace '/', '\').ToLowerInvariant()
            if ($seen.ContainsKey($key)) { continue }
            $seen[$key] = $true
            if (Test-WowBase $base) {
                $found += [pscustomobject]@{ Path = $base; Source = $source.Name }
            }
        }
    }
    return $found
}

function Read-Answer([string]$Prompt) { return Read-Host $Prompt }

function Select-WowFolder {
    # Folder picker (the Windows shell's own); $null when there is no desktop or it is cancelled.
    try {
        $shell = New-Object -ComObject Shell.Application
        $folder = $shell.BrowseForFolder(0, 'Select your World of Warcraft folder (the one that contains _forever_)', 0x41, 0)
        if ($folder) { return $folder.Self.Path }
    } catch {
        Write-Verbose "no folder picker: $_"
    }
    return $null
}

function Resolve-WowDir([string]$Given, [switch]$Yes) {
    if ($Given) {
        # powershell.exe -File (and so Install-Scry.cmd) reads \" as an escaped
        # quote: -WowDir "D:\WoW\" -Force arrives as the one value D:\WoW" -Force.
        if ($Given -match '"\s+-') {
            throw "-WowDir swallowed the options after it ('$Given'). Remove the backslash at the end of the quoted folder: -WowDir `"$(($Given -replace '"\s+-.*$', '') -replace '[\\/]+$', '')`"."
        }
        $base = ConvertTo-WowBase $Given
        if (-not (Test-WowBase $base)) {
            throw "'$Given' does not contain a $($script:Flavor) folder. Give the World of Warcraft folder, e.g. -WowDir 'C:\Program Files (x86)\World of Warcraft'."
        }
        return $base
    }
    $found = @(Find-WowInstall)
    if ($found.Count -eq 1 -or ($found.Count -gt 1 -and $Yes)) {
        Write-Step "World of Warcraft: $($found[0].Path) ($($found[0].Source))"
        return $found[0].Path
    }
    if ($found.Count -gt 1) {
        Write-Step 'Found more than one World of Warcraft: Forever installation:'
        for ($i = 0; $i -lt $found.Count; $i++) {
            Write-Step ("  [{0}] {1} ({2})" -f ($i + 1), $found[$i].Path, $found[$i].Source)
        }
        $answer = Read-Answer "Which one? [1-$($found.Count)]"
        $n = 0
        if ([int]::TryParse($answer, [ref]$n) -and $n -ge 1 -and $n -le $found.Count) { return $found[$n - 1].Path }
        throw 'No installation selected.'
    }
    if (-not $Yes) {
        Write-Step 'Could not find World of Warcraft: Forever. Please select its folder.'
        $picked = ConvertTo-WowBase (Select-WowFolder)
        if ($picked -and (Test-WowBase $picked)) { return $picked }
        if ($picked) { throw "'$picked' does not contain a $($script:Flavor) folder." }
    }
    throw "Could not find World of Warcraft: Forever. Run again with -WowDir 'C:\path\to\World of Warcraft'."
}

# ------------------------------------------------------------ installed addon

function Get-AddonVersion([string]$AddonDir) {
    $toc = Join-Path $AddonDir "$($script:AddonName).toc"
    if (-not (Test-Path -LiteralPath $toc -PathType Leaf)) { return $null }
    foreach ($line in [IO.File]::ReadAllLines($toc)) {
        if ($line -match '^##\s*Version:\s*(\S+)') { return $Matches[1] }
    }
    return $null
}

function ConvertTo-Version([string]$Text) {
    $v = $null
    if ($Text -and [version]::TryParse(($Text -replace '^v', ''), [ref]$v)) { return $v }
    return $null
}

function Test-WowRunning([string]$Base) {
    $flavorDir = (Join-Path $Base $script:Flavor) -replace '/', '\'
    foreach ($dir in @(Get-WowProcessPath)) {
        if (($dir -replace '/', '\') -ieq $flavorDir) { return $true }
    }
    return $false
}

function Assert-Writable([string]$Dir) {
    $probe = Join-Path $Dir ('.scry-write-test-' + [guid]::NewGuid().ToString('N'))
    try {
        [IO.File]::WriteAllText($probe, 'x')
        Remove-Item -LiteralPath $probe -Force
    } catch {
        throw "Cannot write to $Dir. Run PowerShell as Administrator and try again."
    }
}

# ------------------------------------------------------------ releases

function Invoke-GitHubApi([string]$Uri) {
    return Invoke-RestMethod -Uri $Uri -UseBasicParsing -Headers @{ Accept = 'application/vnd.github+json' }
}

function Save-Download([string]$Uri, [string]$OutFile) {
    Invoke-WebRequest -Uri $Uri -OutFile $OutFile -UseBasicParsing
}

function Get-ScryRelease([string]$Repository, [string]$Version) {
    if ($Version) {
        $uri = "https://api.github.com/repos/$Repository/releases/tags/v$($Version -replace '^v', '')"
    } else {
        $uri = "https://api.github.com/repos/$Repository/releases/latest"
    }
    try { $release = Invoke-GitHubApi $uri } catch { throw "Could not read the release from GitHub ($uri): $_" }
    $ver = [string]$release.tag_name -replace '^v', ''
    $zipName = "$($script:AddonName)-$ver.zip"
    $zip = @($release.assets | Where-Object { $_.name -eq $zipName }) | Select-Object -First 1
    $sums = @($release.assets | Where-Object { $_.name -eq 'SHA256SUMS' }) | Select-Object -First 1
    if (-not $zip) { throw "Release $($release.tag_name) has no $zipName." }
    if (-not $sums) { throw "Release $($release.tag_name) has no SHA256SUMS (it predates this installer). Install it by hand, see the release page." }
    return [pscustomobject]@{
        Version = $ver
        ZipName = $zipName
        ZipUrl  = [string]$zip.browser_download_url
        SumsUrl = [string]$sums.browser_download_url
        PageUrl = [string]$release.html_url
    }
}

function Get-ExpectedHash([string]$SumsFile, [string]$Name) {
    foreach ($line in [IO.File]::ReadAllLines($SumsFile)) {
        if ($line -match '^([0-9A-Fa-f]{64})\s+\*?(.+?)\s*$' -and $Matches[2] -eq $Name) { return $Matches[1].ToLowerInvariant() }
    }
    return $null
}

# ------------------------------------------------------------ install / swap

function Install-AddonFolder([string]$Source, [string]$AddOns) {
    # Replaces AddOns\Scry with $Source in a way that never leaves a half
    # installed addon: copy next to it, then two renames; roll back on failure.
    $target = Join-Path $AddOns $script:AddonName
    $staging = Join-Path $AddOns ".$($script:AddonName).new"
    $backup = Join-Path $AddOns ".$($script:AddonName).old"
    foreach ($leftover in @($staging, $backup)) {
        if (Test-Path -LiteralPath $leftover) { Remove-Item -LiteralPath $leftover -Recurse -Force }
    }
    Copy-Item -LiteralPath $Source -Destination $staging -Recurse -Force
    $hadOld = Test-Path -LiteralPath $target
    if ($hadOld) { Rename-Item -LiteralPath $target -NewName (Split-Path -Leaf $backup) }
    try {
        Rename-Item -LiteralPath $staging -NewName $script:AddonName
    } catch {
        if ($hadOld -and -not (Test-Path -LiteralPath $target)) {
            Rename-Item -LiteralPath $backup -NewName $script:AddonName
        }
        if (Test-Path -LiteralPath $staging) { Remove-Item -LiteralPath $staging -Recurse -Force -ErrorAction SilentlyContinue }
        throw "Could not move the new version into place (is a file in $target open?): $_"
    }
    if ($hadOld) { Remove-Item -LiteralPath $backup -Recurse -Force -ErrorAction SilentlyContinue }
}

function Invoke-ScryInstaller {
    [CmdletBinding()]
    param(
        [string]$WowDir, [string]$Version, [switch]$Check, [switch]$Uninstall,
        [switch]$Force, [switch]$Yes, [string]$Repository = 'Tuhis/scry'
    )
    $ErrorActionPreference = 'Stop'
    $ProgressPreference = 'SilentlyContinue'  # Windows PowerShell's progress bar makes downloads very slow
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

    $base = Resolve-WowDir $WowDir -Yes:$Yes
    $flavorDir = Join-Path $base $script:Flavor
    $addOns = Join-Path (Join-Path $flavorDir 'Interface') 'AddOns'
    $target = Join-Path $addOns $script:AddonName
    $installed = Get-AddonVersion $target
    $isDev = Test-Path -LiteralPath (Join-Path $target $script:DevMarker)
    $data = Join-Path $flavorDir "WTF\Account\<account>\SavedVariables\$($script:AddonName).lua"

    if ($Uninstall) {
        if (-not (Test-Path -LiteralPath $target)) { Write-Step "Scry is not installed in $addOns."; return }
        if ($isDev -and -not $Force) { throw "$target is a developer build (./dev deploy). Use -Force to remove it anyway." }
        Assert-Writable $addOns
        Remove-Item -LiteralPath $target -Recurse -Force
        Write-Step "Removed $target. Your recorded data is kept in $data."
        return
    }

    $release = Get-ScryRelease $Repository $Version
    $label = if ($installed) { $installed } else { 'not installed' }
    if ($isDev) { $label = "developer build ($label)" }
    Write-Step "Installed: $label. Available: $($release.Version)."
    if ($Check) { return }

    if ($isDev -and -not $Force) {
        throw "$target is a developer build made by ./dev deploy. Use -Force to replace it with release $($release.Version)."
    }
    if ($installed -eq $release.Version -and -not $isDev -and -not $Force) {
        Write-Step 'Scry is up to date.'
        Save-WowPath $base
        return
    }
    $old = ConvertTo-Version $installed
    $new = ConvertTo-Version $release.Version
    if ($old -and $new -and $new -lt $old -and -not $Version) {
        Write-Step "The installed version is newer than the latest release; leaving it alone. Use -Version $($release.Version) to downgrade."
        return
    }
    if ($old -and $new -and $new.Major -gt $old.Major) {
        Write-Warn "Scry $($release.Version) changes the format of the data it records. Apps that read Scry's data may need an update too: $($release.PageUrl)"
        if (-not $Yes) {
            $answer = Read-Answer 'Continue? [y/N]'
            if ($answer -notmatch '^(y|yes)$') { Write-Step 'Nothing changed.'; return }
        }
    }

    if (-not (Test-Path -LiteralPath $addOns)) { New-Item -ItemType Directory -Path $addOns -Force | Out-Null }
    Assert-Writable $addOns

    $work = Join-Path ([IO.Path]::GetTempPath()) ('scry-install-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $work | Out-Null
    try {
        $zip = Join-Path $work $release.ZipName
        $sums = Join-Path $work 'SHA256SUMS'
        Write-Step "Downloading $($release.ZipName) ..."
        Save-Download $release.ZipUrl $zip
        Save-Download $release.SumsUrl $sums
        $expected = Get-ExpectedHash $sums $release.ZipName
        if (-not $expected) { throw "SHA256SUMS has no entry for $($release.ZipName)." }
        $actual = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($actual -ne $expected) { throw "Download is corrupt: SHA-256 $actual, expected $expected." }

        $unpacked = Join-Path $work 'unpacked'
        Expand-Archive -LiteralPath $zip -DestinationPath $unpacked
        $source = Join-Path $unpacked $script:AddonName
        $zipVersion = Get-AddonVersion $source
        if ($zipVersion -ne $release.Version) {
            throw "$($release.ZipName) does not contain $($script:AddonName)\$($script:AddonName).toc with version $($release.Version)."
        }
        [IO.File]::WriteAllText((Join-Path $source $script:InstallMarker), (@{
                    version     = $release.Version
                    # Invariant culture: ':' in a format is the culture's time separator ('.' in Finnish).
                    installedAt = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ', [Globalization.CultureInfo]::InvariantCulture)
                    source      = "https://github.com/$Repository"
                } | ConvertTo-Json))

        Install-AddonFolder $source $addOns
    } finally {
        Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
    }
    Save-WowPath $base

    $verb = if ($installed) { "Updated Scry $installed ->" } else { 'Installed Scry' }
    Write-Step "$verb $($release.Version) in $target."
    Write-Step "Your recorded data stays in $data."
    if (Test-WowRunning $base) {
        Write-Warn 'WoW is running. Type /reload to load the new version; if Scry does not show up, restart the game.'
    } elseif (-not $installed) {
        Write-Step 'Start the game and make sure Scry is ticked in the AddOns list on the character select screen.'
    }
}

if ($env:SCRY_INSTALLER_LOAD_ONLY -ne '1') {
    try {
        Invoke-ScryInstaller -WowDir $WowDir -Version $Version -Check:$Check -Uninstall:$Uninstall `
            -Force:$Force -Yes:$Yes -Repository $Repository
    } catch {
        Write-Host "ERROR: $($_.Exception.Message)" -ForegroundColor Red
        if ($PSCommandPath) { exit 1 }
    }
}
