<p align="center">
  <img src="assets/ISO-Library.png" alt="ISO Library icon" width="128">
</p>

# ISO Library

Keep track of your ISO and disc image files: labels, fingerprints, duplicates, mount, write to USB.

![Version](https://img.shields.io/badge/version-v1.05-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/ISO-Library)

## ✨ Features

ISO Library is a PowerShell/WPF tool that lists your ISO files and other disc images (Windows and Linux installers, rescue discs, copies of old CDs and DVDs, virtual hard disks) in one place, checks they aren't damaged, finds the ones you have twice, and opens them.

- **Folders of images**: add any folders (a NAS share or USB drive is fine; folders inside are looked through too) and remove them again. Finds `.iso`, `.img`, `.vhd`, `.vhdx`, `.bin`, `.nrg`, `.mdf` and `.dmg` files.
- **A tab for each folder**: images are split into tabs named after the folders they're in (D:\ISO\Linux gives a Linux tab). Inside a tab, the folders under it become **sections** (Linux shows Arch, Debian, Fedora ... each under its own heading), with images straight in the tab's folder listed first; **All** shows each tab's name, then its sections.
- **The list**: name, size, date, kind and the **label written on the disc** (ISO 9660, Joliet and UDF), with your own note on each. Find by name, label, folder or note (with a Clear button); sort by name, size, date or folder.
- **Fingerprints**: SHA-256, SHA-1 and MD5 in one read, for one image or all of them, with a progress bar, time left and Stop. Worked out once and remembered.
- **Checked automatically** against a checksum file beside the image (`SHA256SUMS`, `name.iso.sha256`, `MD5SUMS` ...): *Matches* or *Doesn't match*. **Check against...** compares with a fingerprint pasted from a website.
- **Copies found**: images with the same fingerprint are marked as the same file twice; same-sized ones are pointed out to fingerprint.
- **Mount**, **Open drive** and **Eject** (ISO and IMG; VHD and VHDX need administrator rights), **Show in folder**, and **Write to USB**, which opens Rufus with the image.
- Light and dark looks, Help and an About box.

## 🖼️ Screenshots

![ISO Library](docs/screenshots/main-window.png)

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.
- [Rufus](https://rufus.ie) (free) for Write to USB. ISO Library finds it in the usual places, or you pick `rufus.exe` once.

## 📦 Installation

1. Download `ISO-Library-v1.05.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **ISO Library.cmd** in the unzipped folder. It makes an **ISO Library** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start ISO Library.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry, runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\ISO Library v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\ISO Library.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

## 🚀 Usage

1. Start ISO Library (the shortcut, the Start menu, or **ISO Library.cmd**).
2. **Add folder...** and pick a folder of disc images.
3. Press **Fingerprint all** once (it can take a while for big images); damaged downloads and copies are then marked.
4. Pick an image to mount it, write it to a USB stick, or add a note.

## ⚙️ Configuration

**Where settings live:** everything ISO Library stores is in `%APPDATA%\ISO Library\`. It stays on your PC and is never inside the repo or the `Builds\` folder, so rebuilding or updating can't touch it.

- `settings.json`: the folders, where Rufus is, and the look.
- `images.json`: each image's disc label, fingerprints and your note, so they aren't worked out again.
- `ISO Library.log`: what was mounted, fingerprinted and written, and anything that went wrong.

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Created by Jason Rhodes, built with Claude (Anthropic).