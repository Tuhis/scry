# Pester tests for installer/Install-Scry.ps1, run by ./dev check inside the
# toolchain container (pwsh on Linux). Everything that touches Windows or the
# network (registry, processes, GitHub, folder picker, prompts) sits behind a
# small function in the script and is mocked here; the file system part runs
# for real against a fake WoW installation in $TestDrive.

BeforeAll {
    $script:Installer = Join-Path $PSScriptRoot '../../installer/Install-Scry.ps1'
    $env:SCRY_INSTALLER_LOAD_ONLY = '1'
    . $script:Installer
    Remove-Item Env:SCRY_INSTALLER_LOAD_ONLY

    function New-FakeWow([string]$Name = 'wow') {
        $base = Join-Path $TestDrive $Name
        New-Item -ItemType Directory -Path (Join-Path $base '_forever_/Interface/AddOns') -Force | Out-Null
        return $base
    }

    function New-AddonDir([string]$Dir, [string]$Version, [string[]]$Extra = @()) {
        New-Item -ItemType Directory -Path (Join-Path $Dir 'Core') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $Dir 'Scry.toc') -Value @(
            '## Interface: 16001', '# x-release-please-start-version', "## Version: $Version", '# x-release-please-end', 'Core/Init.lua')
        Set-Content -LiteralPath (Join-Path $Dir 'Core/Init.lua') -Value "-- $Version"
        foreach ($f in $Extra) { Set-Content -LiteralPath (Join-Path $Dir $f) -Value 'old' }
    }

    # A release as GitHub serves it: Scry-<v>.zip with Scry/ at the root, plus SHA256SUMS.
    function New-FakeRelease([string]$Version, [string]$ZipVersion = $Version, [switch]$BadHash) {
        $dir = Join-Path $TestDrive "release-$Version-$([guid]::NewGuid().ToString('N'))"
        New-AddonDir (Join-Path $dir 'src/Scry') $ZipVersion
        $zip = Join-Path $dir "Scry-$Version.zip"
        Compress-Archive -Path (Join-Path $dir 'src/Scry') -DestinationPath $zip
        $hash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($BadHash) { $hash = '0' * 64 }
        Set-Content -LiteralPath (Join-Path $dir 'SHA256SUMS') -Value @("$hash  Scry-$Version.zip", "$('1' * 64)  Install-Scry.ps1")
        return [pscustomobject]@{
            Dir = $dir
            Api = [pscustomobject]@{
                tag_name = "v$Version"
                html_url = "https://example.invalid/releases/v$Version"
                assets   = @(
                    [pscustomobject]@{ name = "Scry-$Version.zip"; browser_download_url = "file://$zip" },
                    [pscustomobject]@{ name = 'SHA256SUMS'; browser_download_url = "file://$(Join-Path $dir 'SHA256SUMS')" }
                )
            }
        }
    }

    function Use-Release($Release) {
        $api = $Release.Api
        Mock Invoke-GitHubApi { $api }.GetNewClosure()
        Mock Save-Download { param($Uri, $OutFile) Copy-Item -LiteralPath ($Uri -replace '^file://', '') -Destination $OutFile }
    }
}

Describe 'ConvertTo-WowBase' {
    It 'strips the flavor folder that the Blizzard registry value points at' {
        ConvertTo-WowBase 'C:\Program Files (x86)\World of Warcraft\_forever_\' | Should -Be 'C:\Program Files (x86)\World of Warcraft'
        ConvertTo-WowBase 'D:\Games\World of Warcraft\_retail_' | Should -Be 'D:\Games\World of Warcraft'
        ConvertTo-WowBase 'C:\World of Warcraft\_classic_era_\' | Should -Be 'C:\World of Warcraft'
        ConvertTo-WowBase 'C:\World of Warcraft\_classic_ptr_' | Should -Be 'C:\World of Warcraft'
    }
    It 'keeps a base folder, handles forward slashes and quotes' {
        ConvertTo-WowBase 'C:/Program Files (x86)/World of Warcraft' | Should -Be 'C:/Program Files (x86)/World of Warcraft'
        ConvertTo-WowBase '"E:\World of Warcraft\"' | Should -Be 'E:\World of Warcraft'
    }
    It 'returns nothing for empty input' {
        ConvertTo-WowBase '' | Should -BeNullOrEmpty
        ConvertTo-WowBase $null | Should -BeNullOrEmpty
    }
}

Describe 'Get-ProductDbPath' {
    It 'reads length-prefixed path strings out of a protobuf file' {
        $short = 'C:/Program Files (x86)/World of Warcraft'
        $long = 'D:/' + ('x' * 150) + '/World of Warcraft'
        $bytes = New-Object System.Collections.Generic.List[byte]
        $bytes.AddRange([byte[]](0x0a, 0x03)); $bytes.AddRange([Text.Encoding]::ASCII.GetBytes('wow'))
        $bytes.Add(0x22); $bytes.Add([byte]$short.Length); $bytes.AddRange([Text.Encoding]::ASCII.GetBytes($short))
        # the next field tag is printable ('"'), so a plain string scan would run past the end
        $bytes.Add(0x22); $bytes.Add([byte](($long.Length -band 0x7f) -bor 0x80)); $bytes.Add([byte]($long.Length -shr 7))
        $bytes.AddRange([Text.Encoding]::ASCII.GetBytes($long))
        $bytes.AddRange([byte[]](0x2a, 0x01, 0x41))
        $file = Join-Path $TestDrive 'product.db'
        [IO.File]::WriteAllBytes($file, $bytes.ToArray())

        Get-ProductDbPath $file | Should -Be @($short, $long)
    }
    It 'finds a path whose length byte is a letter or digit' {
        # 49 chars: the varint in front of it is 0x31, i.e. '1' in the decoded text
        $path = 'D:/Program Files (x86)/Blizzard/World of Warcraft'
        $path.Length | Should -Be 49
        $bytes = [byte[]](@(0x22, [byte]$path.Length) + [Text.Encoding]::ASCII.GetBytes($path))
        $file = Join-Path $TestDrive 'letter-length.db'
        [IO.File]::WriteAllBytes($file, $bytes)
        Get-ProductDbPath $file | Should -Be @($path)
    }
    It 'does not take the end of a URL for a drive letter' {
        $url = 'https://example.invalid/x'
        $bytes = [byte[]](@(0x0a, [byte]$url.Length) + [Text.Encoding]::ASCII.GetBytes($url))
        $file = Join-Path $TestDrive 'url.db'
        [IO.File]::WriteAllBytes($file, $bytes)
        Get-ProductDbPath $file | Should -BeNullOrEmpty
    }
    It 'returns nothing when the file is missing' {
        Get-ProductDbPath (Join-Path $TestDrive 'nope.db') | Should -BeNullOrEmpty
    }
}

Describe 'Find-WowInstall' {
    BeforeEach {
        Mock Get-SavedWowPath { @() }
        Mock Get-WowProcessPath { @() }
        Mock Get-WowRegistryPath { @() }
        Mock Get-ProductDbPath { @() }
        Mock Get-CommonWowPath { @() }
    }
    It 'turns the registry flavor path into the base folder' {
        $base = New-FakeWow 'reg'
        Mock Get-WowRegistryPath { @("$base/_retail_/") }.GetNewClosure()
        $found = @(Find-WowInstall)
        $found.Count | Should -Be 1
        $found[0].Path | Should -Be $base
        $found[0].Source | Should -Be 'registry'
    }
    It 'ignores folders without _forever_, dedupes, and keeps the most reliable source first' {
        $a = New-FakeWow 'a'
        $b = New-FakeWow 'b'
        $noForever = Join-Path $TestDrive 'retail-only'
        New-Item -ItemType Directory -Path (Join-Path $noForever '_retail_') -Force | Out-Null
        Mock Get-WowProcessPath { @("$a/_forever_") }.GetNewClosure()
        Mock Get-WowRegistryPath { @("$noForever/_retail_/", "$a/_forever_/") }.GetNewClosure()
        Mock Get-CommonWowPath { @($b, (Join-Path $TestDrive 'missing')) }.GetNewClosure()
        $found = @(Find-WowInstall)
        $found.Path | Should -Be @($a, $b)
        $found.Source | Should -Be @('running game', 'common folder')
    }
}

Describe 'Find-WowInstall on Windows PowerShell 5.1' {
    It 'skips a candidate on a missing drive instead of failing (Join-Path throws there)' {
        $base = New-FakeWow 'after-missing-drive'
        Mock Get-SavedWowPath { @('E:\Games\World of Warcraft') }
        Mock Get-WowProcessPath { @() }
        Mock Get-WowRegistryPath { @("$base/_forever_/") }.GetNewClosure()
        Mock Get-ProductDbPath { @() }
        Mock Get-CommonWowPath { @() }
        Mock Join-Path { throw [Management.Automation.DriveNotFoundException]::new("Cannot find drive. A drive with the name 'E' does not exist.") } -ParameterFilter { $Path -like 'E:*' }
        $ErrorActionPreference = 'Stop'
        $found = @(Find-WowInstall)
        $found.Path | Should -Be @($base)
    }
}

Describe 'Resolve-WowDir' {
    BeforeEach {
        Mock Find-WowInstall { @() }
        Mock Select-WowFolder { $null }
    }
    It 'accepts a given folder, with or without the flavor folder' {
        $base = New-FakeWow 'given'
        Resolve-WowDir $base | Should -Be $base
        Resolve-WowDir "$base/_forever_/" | Should -Be $base
    }
    It 'rejects a given folder without _forever_' {
        { Resolve-WowDir (Join-Path $TestDrive 'nothing-here') } | Should -Throw '*does not contain a _forever_ folder*'
    }
    It 'explains a quoted folder ending in a backslash, which swallows the options after it' {
        $base = New-FakeWow 'swallow'
        { Resolve-WowDir "$base\`" -Force" } | Should -Throw '*Remove the backslash at the end*'
        Resolve-WowDir "$base`"" | Should -Be $base
    }
    It 'asks which installation to use when there are several' {
        Mock Find-WowInstall { @([pscustomobject]@{ Path = 'one'; Source = 'registry' }, [pscustomobject]@{ Path = 'two'; Source = 'common folder' }) }
        Mock Read-Answer { '2' }
        Resolve-WowDir '' | Should -Be 'two'
        Resolve-WowDir '' -Yes | Should -Be 'one'
    }
    It 'offers a folder picker when nothing is found, and fails clearly without one' {
        $base = New-FakeWow 'picked'
        Mock Select-WowFolder { $base }.GetNewClosure()
        Resolve-WowDir '' | Should -Be $base
        { Resolve-WowDir '' -Yes } | Should -Throw '*Run again with -WowDir*'
        Should -Invoke Select-WowFolder -Times 1 -Exactly
    }
}

Describe 'Get-ExpectedHash' {
    It 'reads sha256sum output, text and binary mode' {
        $file = Join-Path $TestDrive 'SHA256SUMS'
        Set-Content -LiteralPath $file -Value @("$('A' * 64)  Scry-1.0.0.zip", "$('b' * 64) *Install-Scry.ps1")
        Get-ExpectedHash $file 'Scry-1.0.0.zip' | Should -Be ('a' * 64)
        Get-ExpectedHash $file 'Install-Scry.ps1' | Should -Be ('b' * 64)
        Get-ExpectedHash $file 'other.zip' | Should -BeNullOrEmpty
    }
}

Describe 'Invoke-ScryInstaller' {
    BeforeEach {
        $script:base = New-FakeWow ("wow-" + [guid]::NewGuid().ToString('N'))
        $script:addons = Join-Path $base '_forever_/Interface/AddOns'
        $script:target = Join-Path $addons 'Scry'
        $script:sv = Join-Path $base '_forever_/WTF/Account/ACC/SavedVariables/Scry.lua'
        New-Item -ItemType Directory -Path (Split-Path -Parent $sv) -Force | Out-Null
        Set-Content -LiteralPath $sv -Value 'ScryDB = { schemaVersion = 1 }'
        $script:stateFile = Join-Path $TestDrive "state-$([guid]::NewGuid().ToString('N'))/installer.json"
        $state = $script:stateFile
        Mock Get-StatePath { $state }.GetNewClosure()
        Mock Get-WowProcessPath { @() }
        Mock Write-Host { }
    }

    It 'installs into the _forever_ AddOns folder and remembers the WoW folder' {
        Use-Release (New-FakeRelease '0.3.0')
        Invoke-ScryInstaller -WowDir $base
        Get-AddonVersion $target | Should -Be '0.3.0'
        $marker = Get-Content -LiteralPath (Join-Path $target '.scry-install.json') -Raw | ConvertFrom-Json
        $marker.version | Should -Be '0.3.0'
        $marker.source | Should -Be 'https://github.com/Tuhis/scry'
        (Get-Content -LiteralPath $stateFile -Raw | ConvertFrom-Json).wowDir | Should -Be $base
        @(Get-ChildItem -LiteralPath $addons -Force).Name | Should -Be @('Scry')
    }

    It 'writes installedAt with colons in a culture whose time separator is a dot' {
        Use-Release (New-FakeRelease '0.3.0')
        $before = [Globalization.CultureInfo]::CurrentCulture
        try {
            $fi = [Globalization.CultureInfo]::new('fi-FI')
            $fi.DateTimeFormat.TimeSeparator = '.'
            [Globalization.CultureInfo]::CurrentCulture = $fi
            Invoke-ScryInstaller -WowDir $base
        } finally {
            [Globalization.CultureInfo]::CurrentCulture = $before
        }
        Get-Content -LiteralPath (Join-Path $target '.scry-install.json') -Raw |
            Should -Match '"installedAt":\s*"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ"'
    }

    It 'updates: removes files the new version no longer has and never touches recorded data' {
        New-AddonDir $target '0.2.0' -Extra 'Removed.lua'
        $before = Get-FileHash -LiteralPath $sv
        Use-Release (New-FakeRelease '0.3.0')
        Invoke-ScryInstaller -WowDir $base
        Get-AddonVersion $target | Should -Be '0.3.0'
        Join-Path $target 'Removed.lua' | Should -Not -Exist
        (Get-FileHash -LiteralPath $sv).Hash | Should -Be $before.Hash
        @(Get-ChildItem -LiteralPath $addons -Force).Name | Should -Be @('Scry')
    }

    It 'does not download when the installed version is current' {
        New-AddonDir $target '0.3.0'
        Use-Release (New-FakeRelease '0.3.0')
        Invoke-ScryInstaller -WowDir $base
        Should -Invoke Save-Download -Times 0 -Exactly
    }

    It 'only reports with -Check' {
        New-AddonDir $target '0.2.0'
        Use-Release (New-FakeRelease '0.3.0')
        Invoke-ScryInstaller -WowDir $base -Check
        Get-AddonVersion $target | Should -Be '0.2.0'
        Should -Invoke Save-Download -Times 0 -Exactly
        Should -Invoke Write-Host -ParameterFilter { $Object -eq 'Installed: 0.2.0. Available: 0.3.0.' }
    }

    It 'refuses to replace a ./dev deploy build unless forced' {
        New-AddonDir $target '0.2.0'
        Set-Content -LiteralPath (Join-Path $target '.scry-deploy.json') -Value '{"build":"x"}'
        Use-Release (New-FakeRelease '0.3.0')
        { Invoke-ScryInstaller -WowDir $base } | Should -Throw '*developer build*'
        Join-Path $target '.scry-deploy.json' | Should -Exist
        Invoke-ScryInstaller -WowDir $base -Force
        Join-Path $target '.scry-deploy.json' | Should -Not -Exist
        Get-AddonVersion $target | Should -Be '0.3.0'
    }

    It 'rejects a download whose hash does not match, keeping the old version' {
        New-AddonDir $target '0.2.0'
        Use-Release (New-FakeRelease '0.3.0' -BadHash)
        { Invoke-ScryInstaller -WowDir $base } | Should -Throw '*corrupt*'
        Get-AddonVersion $target | Should -Be '0.2.0'
    }

    It 'rejects a zip whose TOC version is not the release version' {
        Use-Release (New-FakeRelease '0.3.0' -ZipVersion '0.2.9')
        { Invoke-ScryInstaller -WowDir $base } | Should -Throw '*with version 0.3.0*'
        $target | Should -Not -Exist
    }

    It 'rejects a release without SHA256SUMS' {
        $release = New-FakeRelease '0.2.0'
        $release.Api.assets = @($release.Api.assets[0])
        Use-Release $release
        { Invoke-ScryInstaller -WowDir $base } | Should -Throw '*predates this installer*'
    }

    It 'asks before a major version, which changes the data format' {
        New-AddonDir $target '0.9.0'
        Use-Release (New-FakeRelease '1.0.0')
        Mock Read-Answer { 'n' }
        Invoke-ScryInstaller -WowDir $base
        Get-AddonVersion $target | Should -Be '0.9.0'
        Mock Read-Answer { 'y' }
        Invoke-ScryInstaller -WowDir $base
        Get-AddonVersion $target | Should -Be '1.0.0'
    }

    It 'does not downgrade unless a version is asked for' {
        New-AddonDir $target '0.4.0'
        Use-Release (New-FakeRelease '0.3.0')
        Invoke-ScryInstaller -WowDir $base
        Get-AddonVersion $target | Should -Be '0.4.0'
        Invoke-ScryInstaller -WowDir $base -Version 0.3.0
        Get-AddonVersion $target | Should -Be '0.3.0'
        Should -Invoke Invoke-GitHubApi -ParameterFilter { $Uri -like '*/releases/tags/v0.3.0' }
    }

    It 'puts the old version back when the new one cannot be moved into place' {
        New-AddonDir $target '0.2.0'
        Use-Release (New-FakeRelease '0.3.0')
        Mock Rename-Item { throw 'file in use' } -ParameterFilter { $LiteralPath -like '*.Scry.new' }
        { Invoke-ScryInstaller -WowDir $base } | Should -Throw '*Could not move the new version into place*'
        Get-AddonVersion $target | Should -Be '0.2.0'
        @(Get-ChildItem -LiteralPath $addons -Force).Name | Should -Be @('Scry')
    }

    It 'uninstalls, keeping recorded data' {
        New-AddonDir $target '0.3.0'
        Invoke-ScryInstaller -WowDir $base -Uninstall
        $target | Should -Not -Exist
        $sv | Should -Exist
    }
}

Describe 'The script file' {
    It 'is plain ASCII, so Windows PowerShell 5.1 reads it correctly without a BOM' {
        $bytes = [IO.File]::ReadAllBytes($script:Installer)
        @($bytes | Where-Object { $_ -gt 127 }).Count | Should -Be 0
    }

    It 'runs through irm | iex without closing the caller''s session on an error' {
        $pwsh = (Get-Process -Id $PID).Path
        $code = "& ([scriptblock]::Create((Get-Content -Raw '$script:Installer'))) -WowDir '$TestDrive/no-wow'; 'still here'"
        $out = & $pwsh -NoProfile -NonInteractive -Command $code 2>&1 | Out-String
        $out | Should -Match 'ERROR: .*does not contain a _forever_ folder'
        $out | Should -Match 'still here'
        $LASTEXITCODE | Should -Be 0
    }

    It 'exits 1 on an error when run as a file' {
        $pwsh = (Get-Process -Id $PID).Path
        & $pwsh -NoProfile -NonInteractive -File $script:Installer -WowDir "$TestDrive/no-wow" *> $null
        $LASTEXITCODE | Should -Be 1
    }

    It 'has a .cmd wrapper that binds its arguments as parameters, not as code' {
        # Spliced into a -Command string, -WowDir "C:\Program Files (x86)\..." would run (x86) as a command.
        $lines = @(Get-Content (Join-Path $PSScriptRoot '../../installer/Install-Scry.cmd') | Where-Object { $_ -match '%\*' })
        $lines.Count | Should -Be 1
        $lines[0] | Should -Match '-File "%SCRY_PS1%" %\*$'
    }

    It 'is published with every release, with its checksum' {
        $workflow = Get-Content -Raw (Join-Path $PSScriptRoot '../../.github/workflows/release.yml')
        $workflow | Should -Match 'installer/Install-Scry\.ps1'
        $workflow | Should -Match 'installer/Install-Scry\.cmd'
        $workflow | Should -Match 'sha256sum .*Install-Scry\.ps1'
        $workflow | Should -Match 'SHA256SUMS'
    }
}
