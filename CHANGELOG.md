# Changelog

Notable changes to this project are recorded in this file. It follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.0.0] - 2026-12-22

### Added
- Add `Install-Update.bat`, which downloads the newest Anki with winget and unpacks it into the folder, without an installation or admin rights
- Add safe updates: the download is checked by SHA-256, cards and settings are backed up first, and a failed update keeps the old Anki
- Add a progress display while Anki is unpacked; the script gives up after 5 minutes without progress and says what to do when another installation is running
- Add `AnkiPortable.exe`, a PortableApps.com Launcher that starts Anki with all profiles and add-ons in `Data\`
- Add default study settings for new collections, including FSRS, sibling burying and named flags; a collection that already has cards is changed only after a question
- Add an offer on the first start to install eight recommended add-ons from AnkiWeb
- Point **Check for Updates** in Anki to `Install-Update.bat` and turn off Anki's automatic update check
