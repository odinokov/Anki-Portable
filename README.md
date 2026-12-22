# Anki-Portable

Run [Anki](https://apps.ankiweb.net/), the flashcard program, from one folder on Windows. No installation and no admin rights.

**This is an unofficial project. It is not made or endorsed by Anki or by PortableApps.com.**

Anki-Portable is a small set of files around the normal Anki:

- `Install-Update.bat` downloads Anki and unpacks it into the folder, without installing it.
- `AnkiPortable.exe` starts Anki so that your cards and settings stay in the folder (a few [exceptions](#known-limits)).
- A small add-on applies [default settings](#what-the-first-start-does) and offers eight add-ons.

Anki itself is not included. `Install-Update.bat` downloads it on your computer.

[Requirements](#requirements) | [Install](#install-and-start) | [Update](#update-anki) | [Your data](#your-data) | [Known limits](#known-limits) | [VirusTotal](#check-the-files-virustotal) | [License](#license)

## Requirements

- Windows 10 version 1809 (build 17763) or later. This is the minimum of Anki's own installer. Anki-Portable was tested only on Windows build 26300, 64-bit (x64).
- **winget 1.6 or later.** winget is part of **App Installer** in the Microsoft Store. Install or update App Installer if the script says that winget is missing or too old.
- An internet connection for installing, updating and getting add-ons.
- Free space. For Anki 26.11 (x64), the download is about 200 MB and the unpacked program about 620 MB. An update needs room for the old and the new program at the same time.
- A folder that you can write to, with a **path of at most 100 characters**.
- An **NTFS** drive is recommended. On other drives, media sync may not work.
- Do not use a network drive or a folder that a cloud service syncs live (OneDrive, Dropbox and similar).

## Install and start

1. Open the [releases page](https://github.com/odinokov/Anki-Portable/releases) and, under **Assets** of the newest release, download `Anki-Portable-<version>.zip` (for example `Anki-Portable-v1.0.0.zip`). Do not take **Source code (zip)**, which GitHub adds by itself: its folder has a different name than these steps use.
2. Unzip it, for example to `D:\`. The zip holds one folder, `Anki-Portable`, so you get `D:\Anki-Portable`.
3. Double-click `Install-Update.bat`. **Keep the window open until it finishes.** The first run took about 2 minutes on the test computer; it depends on your internet connection and drive. The script accepts the winget source and package agreements for you.
4. When it says `Done`, press a key to close the window.
5. Double-click `AnkiPortable.exe`.

## What the first start does

Anki asks for your language first. Then the included add-on does the following.

### Settings

| Setting | Value |
|---|---|
| New cards per day | 9999 |
| Reviews per day | 9999 |
| Learning steps | 1m 10m |
| New card insertion order | Random |
| Bury new siblings | On |
| Bury review siblings | On |
| Bury interday learning siblings | On |
| FSRS (Anki's newer scheduler) | On |
| Learn ahead limit | 0 minutes |
| Timebox time limit | 25 minutes |
| Red flag (flag 1) | Hard problem |
| Green flag (flag 3) | Controversial |
| Blue flag (flag 4) | Maybe check later? |

The rows from **New cards per day** to **Bury interday learning siblings** change the **Default deck preset only**. Other presets stay as they are. Siblings are cards made from the same note; burying them means the others wait until another day. The other rows apply to the whole collection, so FSRS is on for all decks and presets.

A limit of 9999 means there is practically no daily limit. If you add a large deck, Anki can show you all of its new cards on one day. You can change every setting later in Anki.

**When it asks first:**

- On an empty collection (no cards), the settings are applied without a question.
- On a collection that already has cards, it asks, and the preselected answer is **No**. Yes also turns on FSRS, which changes how all cards are scheduled; it does not change existing due dates. If you sync, a Yes also changes your other devices. If you answer No but install FSRS Helper, that add-on asks you to turn on FSRS in the deck options or to disable the add-on.
- This also covers the first sync: if downloading your AnkiWeb collection replaces the settings, it asks before it applies them again.

The add-on also turns off Anki's automatic update check. **Tools > Check for Updates** in Anki then tells you to run `Install-Update.bat`. Do not install Anki updates in another way into this folder.

### Add-ons

It asks once whether to install these eight add-ons. If you say Yes, Anki downloads them from AnkiWeb with its own add-on downloader. Restart Anki afterwards. When Anki-Portable installs Progress Bar, it also turns on its number and percentage display. A Progress Bar that you already have keeps its settings.

| Add-on | AnkiWeb page |
|---|---|
| Advanced Browser | https://ankiweb.net/shared/info/874215009 |
| Button Colours (Good, Again) | https://ankiweb.net/shared/info/2494384865 |
| Enhance main window | https://ankiweb.net/shared/info/877182321 |
| FSRS Helper | https://ankiweb.net/shared/info/759844606 |
| Review Heatmap | https://ankiweb.net/shared/info/1771074083 |
| Flag label | https://ankiweb.net/shared/info/671965183 |
| Progress Bar | https://ankiweb.net/shared/info/1708250053 |
| AJT Card Management | https://ankiweb.net/shared/info/1021636467 |

If you say No, you can install them later with **Tools > Anki Portable: install recommended add-ons**.

These add-ons are made by other people. All eight installed and loaded without errors on Anki 26.11. Their features were not tested one by one, and a later Anki version can break them.

## Update Anki

1. Close the Anki from this folder.
2. Double-click `Install-Update.bat`.
3. **Keep the window open until it finishes.**

If you already have the newest version, the script says so and downloads nothing.

### What an update keeps

An update replaces the program in `App\Anki`. Your data in `Data\` stays: cards, media, add-ons and settings. Do not store your own files in `App\Anki`.

### Backups

Before it replaces Anki, the script copies these files to `Data\Backups\<date-time>\`:

- `collection.anki2` of every profile (your cards and review history)
- `prefs21.db` (program and profile settings)

It keeps the newest three of these backups.

**These backups do not contain your media (pictures and sound) or your add-ons.** For a full backup, copy the whole Anki-Portable folder while Anki is closed.

Anki also makes its own backups, in `Data\Anki2\<profile name>\backups`.

The script always gets the newest Anki. It cannot go back to an older version.

### If an update fails or is interrupted

The script is made to keep your old Anki working if an update fails.

1. Read the line that starts with `ERROR:`.
2. Fix the cause, for example close Anki or check your internet connection.
3. Run `Install-Update.bat` again.

If you closed the window or the computer turned off, wait a few minutes and run `Install-Update.bat` again. `App\Anki` can be missing until this next run repairs it.

If the message says `This script did not make the following`, move or rename the listed folders, then run the script again.

To restore your cards from an update backup:

1. Close Anki.
2. In `Data\Anki2\<profile name>\`, move `collection.anki2` and any `collection.anki2-wal` or `collection.anki2-journal` files to a safe place.
3. Copy the files for that profile from `Data\Backups\<date-time>\<profile name>\` into the same folder.

## Update Anki-Portable itself

`Install-Update.bat` updates Anki, not the files of Anki-Portable. To move to a new release of Anki-Portable (these steps have not been tested):

1. Close Anki. It is a good idea to copy your whole Anki-Portable folder first.
2. Unzip the new release to a separate, temporary place.
3. Open the unzipped `Anki-Portable` folder, select everything **inside** it and copy it.
4. Paste into your existing Anki-Portable folder (the one that holds `AnkiPortable.exe`). Let Windows replace the files. Do not delete the old folder first.
5. Run `Install-Update.bat` in your existing folder. This step is needed: it copies the new version of the included add-on into `Data\`.

The release zip contains neither `Data\` nor `App\Anki\`, so your cards and the Anki program are not overwritten.

## Your data

| Folder | Content |
|---|---|
| `Data\Anki2\` | Profiles (cards, media), add-ons, Anki's settings |
| `Data\Backups\` | Backups made by the update script |
| `Data\settings\` | Settings of the launcher |
| `App\Anki\` | The Anki program; replaced by updates |

**Back up or move:** close Anki, then copy the whole Anki-Portable folder. Keep the new path at 100 characters or less.

### Bring in an existing collection

These steps use Anki's own export and import. The import was tested with a small one-profile collection file that was not made with **File > Export** in an old Anki.

1. In your old Anki, choose **File > Export...**, select **Anki Collection Package**, turn on **Include media**, and save the `.colpkg` file.
2. Start `AnkiPortable.exe`.
3. Choose **File > Import...** and select the file.

**The import replaces the whole collection in the portable Anki.** Add-ons are not part of the file. If you have several profiles, export each one.

If you use AnkiWeb, you can instead log in and sync. Make a backup first.

## Known limits

**Not everything stays in the folder.**

- Anki writes a log folder on the computer: `%LOCALAPPDATA%\Damien Elmes\Anki\Logs`.
- The launcher uses a folder in the Windows temp folder for temporary files.
- No full trace of file and registry writes was made, so there may be other traces.

**Drives and folders**

- Try to keep the same drive letter. [Anki's manual](https://docs.ankiweb.net/manual/files) warns that a changed drive letter can affect syncing.
- FAT32 drives (many USB sticks) can break media sync. Use NTFS.
- Do not put the folder in a live cloud-synced folder or on a network drive.

**Not tested yet**

- Running it while an installed Anki is open. Anki-Portable is set to run separately, so the two should stay apart.
- Changing the drive letter
- An update from one Anki version to a different one. Only a simulated update was tested.
- Windows on ARM (ARM64)

## Check the files (VirusTotal)

| File | SHA-256 | VirusTotal |
|---|---|---|
| `AnkiPortable.exe` | `98d99b511bab15a56897209ce640da431637c34fe537e2156fd6f097b7c3be46` | [report page](https://www.virustotal.com/gui/file/98d99b511bab15a56897209ce640da431637c34fe537e2156fd6f097b7c3be46) |

`AnkiPortable.exe` has been uploaded to VirusTotal. The report page shows the current scan result.

To check your copy, open PowerShell in the folder and run:

```powershell
Get-FileHash .\AnkiPortable.exe -Algorithm SHA256
```

The `Hash` shown should match the one in the table. Upper or lower case does not matter.

Anki is not shipped with this project. `Install-Update.bat` downloads it with winget, prints the SHA-256 of the downloaded installer and its VirusTotal link, and stops if the hash differs from the one in the winget manifest.

## For developers

### Build the launcher

`AnkiPortable.exe` is built with [PortableApps.com Launcher](https://portableapps.com/apps/development/portableapps.com_launcher) 2.2.9. Unpack its `.paf.exe` with 7-Zip (download address and hash: [PortableApps.comLauncher-source.txt](Other/Source/PortableApps.comLauncher-source.txt)), then run on Windows:

```powershell
powershell -ExecutionPolicy Bypass -File build\Build-Launcher.ps1 -PalPath <unpacked folder>
```

If the hash of the new file differs, update the VirusTotal table.

The icon is drawn by `python build/make_icon.py` (needs Pillow).

### Run the tests

The tests are in the repository, not in the release zip.

```bash
pwsh -NoProfile -File tests/Test-Update.ps1

pip install anki==26.11 aqt==26.11 pytest
pytest tests
```

The PowerShell tests replace winget, the process check and (in most tests) msiexec. They download and install nothing.

## License

The files of this project are licensed under the [GNU AGPL, version 3 or later](LICENSE) (SPDX: AGPL-3.0-or-later).

`AnkiPortable.exe` is built from PortableApps.com Launcher, licensed under the GNU GPL version 2 or later ([license text](Other/Source/PortableApps.comLauncher-GPL.txt), [where to get the source](Other/Source/PortableApps.comLauncher-source.txt)).

Anki and the add-ons have their own licenses.

## Report a problem

Report problems with Anki-Portable on the [issues page](https://github.com/odinokov/Anki-Portable/issues). Include:

- your Windows version
- the text of the `Install-Update.bat` window, if the problem is with installing or updating. Remove your user name from any folder paths first.

Problems with Anki itself or with an add-on belong to their own projects. The add-on pages are linked in [Add-ons](#add-ons).
