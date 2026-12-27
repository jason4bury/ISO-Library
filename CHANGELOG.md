# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), with versions numbered
`<major>.<minor>` and a two-digit minor (v1.00, v1.01 ... v1.10) to match the release folder names.

## [Unreleased]

## [1.07] - 2026-12-27

### Changed
- **Help** has a new look, like Download Queue Board's: buttons along the top for each topic (Getting started, The list, Fingerprints, Opening and More), a big title for the page, headings in the app's colour, and lists with bullets and numbers so the steps are easier to follow. The wording is the same, just grouped into pages.

## [1.06] - 2026-12-26

### Changed
- Tidy-up behind the scenes: the places where the app quietly carries on after a harmless hiccup (for example a picture that isn't really a picture) are now explained in the code. Nothing changes in how the app works.
- Easier-to-see scrollbars in the light look: the scrollbar handle is now a darker shade, so it stands out from the window behind it. The dark look is unchanged.

## [1.05] - 2026-12-25

### Added
- **Clear** button beside the Find box (Esc does the same).

## [1.04] - 2026-12-13

### Changed
- Choosing a folder now opens Windows' own Explorer-style folder window (Quick access, search, New folder and a Select Folder button) instead of the old "Browse For Folder" tree. It still opens on the folder already set, or the nearest one above it that still exists.

## [1.03] - 2026-12-07

### Fixed
- The taskbar and title bar icon is sharp and full size: Windows now gets every size of the icon, not just the small one.

## [1.02] - 2026-12-04

### Changed
- Help names Copy SHA-256.

## [1.01] - 2026-12-04

### Added
- Sections inside each tab: the folders under the tab's folder (Linux > Arch, Debian, Fedora ...) each get a heading, with images straight in the tab's folder listed first, without one. All shows each tab's name, then its sections.

## [1.00] - 2026-11-30
First release.

### Added
- Folders of disc images (ISO, IMG, VHD, VHDX, BIN, NRG, MDF, DMG), added and removed; a tab for each folder they're in (and All); find, sort and notes.
- Disc labels read from ISO 9660, Joliet and UDF images.
- Fingerprints (SHA-256, SHA-1, MD5) with a progress bar and Stop, remembered; checked against checksum files beside the image or a pasted fingerprint.
- Copies found by fingerprint (and same-sized images pointed out).
- Mount, open and eject images; show in folder; write to USB with Rufus.
- Light and dark looks, Help and an About box.
