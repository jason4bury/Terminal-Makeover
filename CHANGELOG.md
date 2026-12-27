# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), with versions numbered
`<major>.<minor>` and a two-digit minor (v1.00, v1.01 ... v1.10) to match the release folder names.

## [Unreleased]

## [1.05] - 2026-12-27

### Changed
- **Help** has a new look, like Download Queue Board's: buttons along the top for each topic (Getting started, The eleven steps, Backups and undo and More), a big title for the page, headings in the app's colour, and lists with bullets and numbers so the steps are easier to follow. The wording is the same, just grouped into pages.

## [1.04] - 2026-12-26

### Fixed
- When a Nerd Font is installed, every style of it (Bold, Italic, Light and so on) is now listed in Windows under its proper font name. Before, only the first one was; the others were listed under their file names. The fonts worked either way.
- With **your own font folder**, Windows Terminal's font face is now set to the font's family name (such as "CaskaydiaCove Nerd Font") whichever file comes first. Before, if the first file was a light or semi-bold style, the face could carry that weight in its name (such as "CaskaydiaCove NF ExtraLight").

### Changed
- Easier-to-see scrollbars in the light look: the scrollbar handle is darker, so it stands out from the page. The dark look is unchanged.

## [1.03] - 2026-12-26

### Fixed
- If a backup's notes can't be read, the app now writes it in its log instead of skipping that backup silently.

### Changed
- Tidied the code: the few places where the app deliberately lets a small problem pass (for example when Windows has no light/dark setting to read) now say why. Nothing you see changes.

## [1.02] - 2026-12-26
### Changed
- Time limits on downloads. Getting a Starship look from the Starship website gives up after 15 seconds with no answer. The Nerd Font download carries on however slow it is, but stops if nothing comes for 60 seconds. Either way the app says so in plain words ("...didn't answer within 15 seconds" / "...the download stopped: nothing came for 60 seconds") instead of waiting for ever. Help says so.

## [1.01] - 2026-12-25
### Changed
- **Help** now names every button: Tick all, Untick all, Show what happened, Hide and Open backups folder.

## [1.00] - 2026-12-16
First release.

### Added
- Eleven Windows Terminal setup steps, each with a tick box and a Done / Not done / Needs update status: PowerShell 7, Windows Terminal and winget, Starship, the .config folder, a Starship look, Terminal-Icons, the Documents\PowerShell folder, the profile lines, a Nerd Font, Terminal settings and a Terminal restart.
- Apply ticked and Apply all; installs and updates with winget; Check again asks winget about newer versions.
- Starship presets (Gruvbox Rainbow to start with) or your own starship.toml; five Nerd Fonts or your own font folder; only the ticked Terminal settings changed, or your own settings.json.
- Backups of settings.json, the profile and starship.toml before every change, and Undo / restore.
- Light, Dark or the same as Windows; Help and About.
