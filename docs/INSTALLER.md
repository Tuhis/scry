# Player installer

`installer/Install-Scry.ps1` installs, updates and removes Scry on Windows. It
is attached to every GitHub Release under a fixed name, so
`https://github.com/Tuhis/scry/releases/latest/download/Install-Scry.ps1`
always serves the newest copy. `Install-Scry.cmd` is a double-click wrapper
that runs exactly that URL.

## Usage

```powershell
# install or update
irm https://github.com/Tuhis/scry/releases/latest/download/Install-Scry.ps1 | iex

# with options
& ([scriptblock]::Create((irm https://github.com/Tuhis/scry/releases/latest/download/Install-Scry.ps1))) -Check
```

| Option | Effect |
|---|---|
| `-WowDir <path>` | The World of Warcraft folder (the one containing `_forever_`); skips detection |
| `-Check` | Print the installed and the newest version; change nothing |
| `-Version 0.3.0` | Install that release instead of the newest (also allows a downgrade) |
| `-Uninstall` | Remove `AddOns\Scry`; recorded data is kept |
| `-Force` | Reinstall the same version, or replace a `./dev deploy` build |
| `-Yes` | No questions: first installation found, warnings accepted |

## Finding the game

Sources in order of reliability. A candidate counts only if
`<candidate>\_forever_\` exists; duplicates are dropped. One hit is used, several
make the script ask (or take the first with `-Yes`), none opens a folder picker.

1. `-WowDir`, used as is.
2. The folder remembered from the last successful run
   (`%LOCALAPPDATA%\Scry\installer.json`).
3. A running process whose executable is in a `_forever_` folder. Name-agnostic,
   since the Forever executable's name is not verified.
4. Registry: `HKLM\SOFTWARE\WOW6432Node\Blizzard Entertainment\World of Warcraft`
   `InstallPath`. **Verified on a real install (2026-11-28):** the value is
   `C:\Program Files (x86)\World of Warcraft\_forever_\`, i.e. a *flavor*
   folder. It most likely names the last used flavor, so the script strips any
   `_xxx_` folder and looks for `_forever_` next to it. The `Uninstall` keys
   (`DisplayName` "World of Warcraft*", `InstallLocation`) are read as well;
   that machine had no such key under `Blizzard Entertainment`, and whether
   Battle.net writes one is not verified.
5. Battle.net's `%ProgramData%\Battle.net\Agent\product.db` (protobuf): path
   strings are found by their drive prefix and cut to the length in the varint
   before them. Not verified against a real file.
6. `<drive>\Program Files (x86)\World of Warcraft` and similar on every drive.

## Install and update

1. Read the installed version from `## Version` in `AddOns\Scry\Scry.toc`.
2. Read the release from the GitHub API (`releases/latest` or
   `releases/tags/v<Version>`). It must have `Scry-<v>.zip` and `SHA256SUMS`;
   releases before the installer existed (0.2.0 and older) have no
   `SHA256SUMS` and are refused.
3. Stop if the version is already installed (unless `-Force`), if the installed
   one is newer (unless `-Version`), or if it is a `./dev deploy` build
   (`.scry-deploy.json`, unless `-Force`). A major version bump means the data
   contract changed; the script says that apps reading Scry's data may need an
   update and asks first.
4. Check write access to `AddOns` (asks to run as Administrator if denied).
5. Download to a temp folder, compare the zip's SHA-256 with `SHA256SUMS`,
   unzip, and require `Scry\Scry.toc` with the release's version.
6. Swap: copy to `AddOns\.Scry.new`, rename `Scry` to `.Scry.old`, rename
   `.Scry.new` to `Scry`, delete `.Scry.old`. If the second rename fails, the old
   folder is put back. Whole-folder swaps also drop files that a new version
   no longer has.
7. Write `AddOns\Scry\.scry-install.json` (`version`, `installedAt`, `source`).

`WTF\` (SavedVariables, including `Scry.lua`) is never read or written.

## Constraints

- **Windows PowerShell 5.1** is what players have, so the script must use
  only 5.1 syntax, commands and types, and be pure ASCII (5.1 reads a BOM-less
  file in the ANSI code page). PSScriptAnalyzer checks the first part against a
  Windows PowerShell 5.1 profile, and a test checks the ASCII rule.
- Through `irm | iex` the script runs in the caller's session: it never calls
  `exit` there (that would close the window), and preferences are set inside
  functions, not at script scope. As a file (`-File`) it exits 1 on error.
- Everything Windows- or network-specific sits behind a small function
  (`Get-WowRegistryPath`, `Get-WowProcessPath`, `Invoke-GitHubApi`,
  `Save-Download`, `Read-Answer`, `Select-WowFolder`, ...) that the Pester tests
  in `tests/installer/` mock. The file system part runs for real in the tests.

## What is verified

- Offline, by `./dev check` (pwsh 7 on Linux in the toolchain container):
  lint and 5.1 compatibility, and the Pester tests for detection logic, install,
  update, rollback, hash and version checks, and uninstall.
- On a real Windows machine: only the registry value above. Running the
  script on Windows PowerShell 5.1 against a real release is pending; it needs a
  release made after this installer was added (one with `SHA256SUMS`).
