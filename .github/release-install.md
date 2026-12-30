## Install

**Installer (recommended):** open PowerShell and paste

```powershell
irm https://github.com/Tuhis/scry/releases/latest/download/Install-Scry.ps1 | iex
```

or download **Install-Scry.cmd** below and double-click it. It finds your World of Warcraft folder, installs the newest Scry and checks its SHA-256 against `SHA256SUMS`. Run it again to update.

**By hand:**

1. Download **Scry-{{VERSION}}.zip** below.
2. Unzip it into `World of Warcraft\_forever_\Interface\AddOns\`, so that `AddOns\Scry\Scry.toc` exists. Updating? Delete the old `Scry` folder first.

After a first install, restart the game, then make sure **Scry** is ticked in the AddOns list on the character select screen.

Your data (`WTF\Account\<account>\SavedVariables\Scry.lua`) is kept across updates. Type `/scry status` in game to check that it runs.
