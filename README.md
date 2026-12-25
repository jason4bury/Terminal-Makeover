<p align="center">
  <img src="assets/Terminal-Makeover.png" alt="Terminal Makeover icon" width="128">
</p>

# Terminal Makeover

Gives Windows Terminal a makeover in one go: PowerShell 7, Starship prompt, icons, Nerd Font and settings.

![Version](https://img.shields.io/badge/version-v1.01-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/Terminal-Makeover)

## ✨ Features

Terminal Makeover is a PowerShell/WPF tool that does the usual Windows Terminal setup in one go: the newest PowerShell, the colourful Starship prompt, little file icons, a Nerd Font and tidy Terminal settings. Each step shows whether it's already done on your PC, so you can see at a glance what's left.

- **Eleven steps, each with a tick box and a status**: Done, Not done or Needs update. **Apply ticked** does the ones you tick; **Apply all** does everything that isn't done yet.
- **Installs with winget**, the installer built into Windows: PowerShell 7, Windows Terminal, winget itself and Starship. **Check again** asks winget whether newer versions are out.
- **Starship's look**: Gruvbox Rainbow to start with, or any of Starship's own presets, or a `starship.toml` of your own.
- **Terminal-Icons** from the PowerShell Gallery, just for you (no admin prompt needed).
- **Your profile**: adds only the two lines that start Starship and load the icons. Anything else in it stays.
- **A Nerd Font**, downloaded free from the Nerd Fonts project and installed just for you: CaskaydiaCove (Cascadia Code with icons), JetBrainsMono, MesloLGS, FiraCode or Hack. Or install fonts from a folder of your own.
- **Windows Terminal settings**: changes only what you tick (the Nerd Font, a see-through background, PowerShell 7 in new tabs, Ctrl+C / Ctrl+V copy and paste, hiding the old Windows PowerShell and Azure tabs), or uses a `settings.json` of your own.
- **Backups and undo**: before any change it backs up Terminal's `settings.json`, your PowerShell profile and `starship.toml`. **Undo / restore** puts any backup back.
- **Restart Terminal** when it's done. It asks first.
- **Light or dark**: Light, Dark or the same as Windows.

## 🖼️ Screenshots

![Terminal Makeover, light look](docs/screenshots/main-window.png)

![Terminal Makeover, dark look](docs/screenshots/dark.png)

![Undo / restore](docs/screenshots/undo.png)

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.
- winget (Microsoft's App Installer, part of Windows 10 and 11) for the installs, and an internet connection.

## 📦 Installation

1. Download `Terminal-Makeover-v1.01.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **Terminal Makeover.cmd** in the unzipped folder. It makes a **Terminal Makeover** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start Terminal Makeover.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry (if the version lives in a file of its own, add `"VersionFile": "src\\<file>.ps1"` to `build.json`; that file can call it `$script:<Name>Version`), runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\Terminal Makeover v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\Terminal Makeover.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

## 🚀 Usage

1. Start Terminal Makeover (the shortcut, the Start menu, or **Terminal Makeover.cmd**). It checks every step.
2. The steps that aren't done are ticked already. Change the ticks or the choices in steps 5, 9 and 10 if you like.
3. Press **Apply ticked** (or **Apply all**) and say **Go ahead**. The box at the bottom shows what's happening. PowerShell and Starship may show a Windows permission prompt while they install.
4. When it's done, step 11 restarts Windows Terminal so it picks everything up.
5. **Undo / restore** puts your Terminal settings, profile and Starship look back as they were before any change. **Check again** (or **F5**) looks again; **F1** opens Help.

## ⚙️ Configuration

The choices are in the steps themselves: the Starship preset or your own `starship.toml` (step 5), the Nerd Font or your own font folder (step 9), and which Terminal settings to change or your own `settings.json` (step 10). **Look** is at the bottom right.

**What it changes:** `%USERPROFILE%\.config\starship.toml`, `Documents\PowerShell\Microsoft.PowerShell_profile.ps1`, Windows Terminal's `settings.json`, and per-user fonts in `%LOCALAPPDATA%\Microsoft\Windows\Fonts`. Programs it installs with winget stay installed; remove them in Windows Settings > Apps if you want. `settings.json` is saved without any `//` notes that were in it (the backup keeps them).

**Where settings live:** `%APPDATA%\Terminal Makeover\` holds `settings.json` (the look and your choices), the `Backups` folder (one dated folder per change) and a log. Nothing is kept inside the repo or the `Builds\` folder, and nothing is sent anywhere: the app only downloads the installs, the Terminal-Icons module, the Nerd Font zip from GitHub and, if Starship can't make one itself, a preset from starship.rs.

Not made by or linked to Microsoft, Starship or Nerd Fonts. They are free and open source under their own licences.

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Created by Jason Rhodes, built with Claude (Anthropic).
