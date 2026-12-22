# Downloads or updates the portable Anki in App\Anki. Runs on Windows PowerShell 5.1, no admin.
# The Anki MSI is unpacked (msiexec /a), never installed.
$ErrorActionPreference = 'Stop'

function Join-Parts {
    $path = $args[0]
    foreach ($part in $args[1..($args.Count - 1)]) { $path = Join-Path $path $part }
    return $path
}

function Test-WingetVersion($Text) {
    return ("$Text" -match '(\d+)\.(\d+)') -and ([version]"$($Matches[1]).$($Matches[2])" -ge [version]'1.6')
}

# 'winget show --versions' prints a localised header, a dashed line, then versions newest first.
function Get-LatestVersion($Lines) {
    $afterDashes = $false
    foreach ($line in $Lines) {
        $text = "$line".Trim()
        if ($text -match '^-+$') { $afterDashes = $true }
        elseif ($afterDashes -and $text -match '^\d+(\.\d+)+$') { return $text }
    }
}

function Get-Architecture($Native, $Wow) {
    $arch = if ($Wow) { $Wow } else { $Native }
    if ($arch -eq 'AMD64') { return 'x64' }
    if ($arch -eq 'ARM64') { return 'arm64' }
    throw "Anki has no build for this processor ($arch)."
}

# InstallerSha256 of the Installers entry for $Arch in the manifest written by 'winget download'.
function Get-ManifestHash($Lines, $Arch) {
    $blocks = @()
    $inList = $false
    $indent = -1
    foreach ($line in $Lines) {
        if (-not $inList) { $inList = $line -match '^Installers:'; continue }
        if ($line -match '^[^ -]') { break }
        if ($line -match '^( *)- ') {
            if ($indent -lt 0) { $indent = $Matches[1].Length }
            if ($Matches[1].Length -eq $indent) { $blocks += '' }
        }
        if ($blocks.Count) { $blocks[-1] += "$line`n" }
    }
    foreach ($block in $blocks) {
        if ($block -match "(?m)^[ -]*Architecture:\s*$Arch\s*$" -and $block -match '(?m)^[ -]*InstallerSha256:\s*(\w+)') {
            return $Matches[1]
        }
    }
}

function Test-AnkiRunning($AppDir) {
    $prefix = Join-Path $AppDir 'Anki'
    return [bool](Get-Process | Where-Object { $_.Path -and $_.Path.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase) })
}

# Full path: a bare name could pick up a file in the current folder.
function Get-MsiexecPath { Join-Path ([Environment]::SystemDirectory) 'msiexec.exe' }

# A function of its own, so that tests can replace the query.
function Get-MsiexecProcess {
    Get-CimInstance Win32_Process -Filter "Name='msiexec.exe'" -OperationTimeoutSec 10 -ErrorAction Stop
}

# Bytes moved by all msiexec.exe: the installer service does the unpacking, not only our process.
# $null if the answer cannot be trusted; a healthy unpack must never be taken for a stalled one.
function Get-MsiexecBytes($Id) {
    try { $rows = @(Get-MsiexecProcess) } catch { return $null }
    $others = @($rows | Where-Object { $_.ProcessId -ne $Id })
    if (-not $others -or $others.Count -eq $rows.Count) { return $null }
    $sum = [uint64]0
    foreach ($row in $rows) {
        if ($null -eq $row.ReadTransferCount -or $null -eq $row.WriteTransferCount) { return $null }
        $sum += [uint64]$row.ReadTransferCount + [uint64]$row.WriteTransferCount
    }
    return $sum
}

function Format-Elapsed($Seconds) {
    $whole = [int][Math]::Floor($Seconds)
    return '{0}:{1:00}' -f [Math]::Floor($whole / 60), ($whole % 60)
}

# Returns the exit code. An unpack that moves no data for too long is stopped: it can hang for ever.
$script:PollSeconds = 15
$script:StallSeconds = 300
$script:KillWaitSeconds = 10
function Wait-Msiexec([Diagnostics.Process]$Process) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $bytes = $null
    # Polls are counted, not seconds: the stopwatch also runs while the PC sleeps.
    $quiet = 0
    $needed = [Math]::Max(2, [Math]::Ceiling($script:StallSeconds / $script:PollSeconds))
    while (-not $Process.WaitForExit([int](1000 * $script:PollSeconds))) {
        $sample = Get-MsiexecBytes $Process.Id
        $now = $timer.Elapsed.TotalSeconds
        Write-Host "Still unpacking ($(Format-Elapsed $now)) ..."
        if ($null -eq $sample -or $sample -ne $bytes) {
            $bytes = $sample
            $quiet = 0
        } elseif (++$quiet -ge $needed) {
            # It may have ended while the query ran; then its exit code counts.
            if ($Process.WaitForExit(0)) { break }
            # Windows PowerShell throws if it ends between the check and the call.
            $wait = [int](1000 * $script:KillWaitSeconds)
            try { $Process.Kill() } catch { if ($Process.WaitForExit($wait)) { break } }
            $result = if ($Process.WaitForExit($wait)) { 'was stopped' } else { 'could not be stopped' }
            throw "msiexec made no progress for $($script:StallSeconds / 60) minutes and $result. Wait a few minutes, then run Install-Update.bat again."
        }
    }
    return $Process.ExitCode
}

# A closed window leaves msiexec running, and it keeps the installer lock. Only an msiexec that
# unpacks our download into our work folder is ended; we hold the lock, so no live run uses it.
function Stop-LeftoverMsiexec($Work) {
    $source = '/a "' + (Join-Path $Work 'dl') + [IO.Path]::DirectorySeparatorChar
    $target = "TARGETDIR=`"$Work`""
    try { $rows = @(Get-MsiexecProcess | Where-Object { $_.CommandLine }) } catch {
        Write-Warning "Could not look for an earlier unpack ($_)."
        return
    }
    foreach ($row in $rows) {
        if ($row.CommandLine.IndexOf($source, [StringComparison]::OrdinalIgnoreCase) -lt 0 -or
            $row.CommandLine.IndexOf($target, [StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
        try {
            $process = [Diagnostics.Process]::GetProcessById($row.ProcessId)
            # The id may have been given to another process since the query.
            if (-not $row.CreationDate -or
                [Math]::Abs(($process.StartTime - $row.CreationDate).TotalSeconds) -gt 2) {
                throw 'it is not confirmed to be the listed process'
            }
            $process.Kill()
            if (-not $process.WaitForExit(10000)) { throw 'it did not end' }
            Write-Host 'Stopped the msiexec that an earlier run left behind.'
        } catch {
            Write-Warning "Could not stop msiexec process $($row.ProcessId) ($_)."
        }
    }
}

# Without ROOTDRIVE Windows Installer looks through all drives and waits for ever on an unreachable network drive.
function Get-MsiexecArguments($Msi, $Target) {
    $root = if ($Target -match '^[A-Za-z]:\\') { " ROOTDRIVE=$($Matches[0])" }
    return "/a `"$Msi`" /qn$root TARGETDIR=`"$Target`""
}

# Not Start-Process: in PowerShell 5.1 it can fail when the current folder has [ ] in its name.
function Expand-Msi($Msi, $Target) {
    $arguments = Get-MsiexecArguments $Msi $Target
    $process = [Diagnostics.Process]::Start((Get-MsiexecPath), $arguments)
    return Wait-Msiexec $process
}

# A rename: atomic, and unlike Move-Item it never falls back to copying file by file.
function Move-Directory($From, $To) { [IO.Directory]::Move($From, $To) }

# On Windows, renaming a freshly unpacked folder can be refused for a few seconds.
$script:MoveRetrySeconds = 30
function Move-Folder($From, $To) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $told = $false
    while ($true) {
        try {
            Move-Directory $From $To
            return
        } catch {
            # Access denied or sharing violation; anything else will not pass by waiting.
            $busy = 0x80070005, 0x80070020 -contains $_.Exception.GetBaseException().HResult
            if (-not $busy -or $timer.Elapsed.TotalSeconds -ge $script:MoveRetrySeconds) { throw }
        }
        if (-not $told) {
            Write-Host "Waiting for another program to release $From ..."
            $told = $true
        }
        Start-Sleep -Milliseconds 500
    }
}

function Remove-Folder($Path) {
    if (Test-Path -LiteralPath $Path) { Remove-Item -LiteralPath $Path -Recurse -Force }
}

# Copies every profile's collection and prefs21.db to Data\Backups\<time>; keeps the last 3.
function Backup-Data($Root) {
    $base = Join-Parts $Root 'Data' 'Anki2'
    if (-not (Test-Path -LiteralPath $base)) { return }
    $files = @()
    if (Test-Path -LiteralPath (Join-Path $base 'prefs21.db')) { $files += 'prefs21.db' }
    foreach ($profileDir in Get-ChildItem -LiteralPath $base -Directory) {
        if (-not (Test-Path -LiteralPath (Join-Path $profileDir.FullName 'collection.anki2'))) { continue }
        foreach ($name in 'collection.anki2', 'collection.anki2-wal', 'collection.anki2-journal') {
            if (Test-Path -LiteralPath (Join-Path $profileDir.FullName $name)) { $files += Join-Path $profileDir.Name $name }
        }
    }
    if (-not $files) { return }

    $backups = Join-Parts $Root 'Data' 'Backups'
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $name = $stamp
    for ($i = 1; Test-Path -LiteralPath (Join-Path $backups $name); $i++) { $name = "$stamp-$i" }
    $final = Join-Path $backups $name
    $partial = "$final.partial"
    try {
        foreach ($file in $files) {
            $target = Join-Path $partial $file
            New-Item -ItemType Directory -Force -Path (Split-Path -Parent $target) | Out-Null
            Copy-Item -LiteralPath (Join-Path $base $file) -Destination $target
        }
        Move-Folder $partial $final
    } catch {
        Remove-Folder $partial
        throw
    }
    Write-Host "Backup: $final"
    # The new backup is excluded from pruning, so a wrong PC clock cannot delete it.
    Get-ChildItem -LiteralPath $backups -Directory |
        Where-Object { $_.Name -match '^\d{8}-\d{6}(-\d+)?$' -and $_.Name -ne $name } |
        Sort-Object Name -Descending | Select-Object -Skip 2 |
        ForEach-Object {
            $path = $_.FullName
            try { Remove-Folder $path } catch { Write-Warning "Could not remove the old backup $path ($_)" }
        }
}

# A run killed during a backup leaves <time>.partial behind.
function Remove-PartialBackup($Root) {
    $backups = Join-Parts $Root 'Data' 'Backups'
    if (-not (Test-Path -LiteralPath $backups)) { return }
    Get-ChildItem -LiteralPath $backups -Directory |
        Where-Object { $_.Name -match '^\d{8}-\d{6}(-\d+)?\.partial$' } |
        ForEach-Object {
            $path = $_.FullName
            try { Remove-Folder $path } catch { Write-Warning "Could not remove $path ($_)" }
        }
}

# Copies only the add-on's own files, so meta.json and user_files stay.
function Copy-SetupAddon($Root) {
    $source = Join-Parts $Root 'App' 'Setup' 'anki_portable_setup'
    $target = Join-Parts $Root 'Data' 'Anki2' 'addons21' 'anki_portable_setup'
    New-Item -ItemType Directory -Force -Path $target | Out-Null
    Get-ChildItem -LiteralPath $source -File | ForEach-Object { Copy-Item -LiteralPath $_.FullName -Destination $target -Force }
}

# Downloads version $Version and unpacks it to $NewDir.
function Get-Anki($Version, $Work, $NewDir) {
    $arch = Get-Architecture $env:PROCESSOR_ARCHITECTURE $env:PROCESSOR_ARCHITEW6432
    $download = Join-Path $Work 'dl'
    New-Item -ItemType Directory -Path $download | Out-Null
    winget download --id Anki.Anki -e --source winget --version $Version --architecture $arch -d $download `
        --accept-source-agreements --accept-package-agreements --disable-interactivity | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "winget download failed (exit code $LASTEXITCODE)." }

    $msi = @(Get-ChildItem -LiteralPath $download -File | Where-Object { $_.Extension -eq '.msi' })
    $yaml = @(Get-ChildItem -LiteralPath $download -File | Where-Object { $_.Extension -eq '.yaml' })
    if ($msi.Count -ne 1 -or $yaml.Count -ne 1) { throw 'winget did not deliver one .msi and one .yaml file.' }
    $hash = (Get-FileHash -LiteralPath $msi[0].FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    Write-Host "SHA-256:    $hash"
    Write-Host "VirusTotal: https://www.virustotal.com/gui/file/$hash"
    if ($hash -ne (Get-ManifestHash (Get-Content -LiteralPath $yaml[0].FullName) $arch)) {
        throw 'The SHA-256 of the download differs from the winget manifest.'
    }

    Write-Host 'Unpacking (this takes a few minutes)...'
    $code = Expand-Msi $msi[0].FullName $Work
    if ($code -eq 1618) {
        throw 'Another installation is running on this PC (msiexec exit code 1618). Wait until it ends, then run Install-Update.bat again. If it does not end, reconnect your mapped network drives, for example through the VPN.'
    }
    if ($code -ne 0) { throw "msiexec failed (exit code $code)." }
    # <Work>\<program files folder>\<app folder>\Anki.exe; the folder names may differ per architecture.
    $found = @(Get-ChildItem -LiteralPath $Work -Directory |
            ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Directory } |
            Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'Anki.exe') })
    if ($found.Count -ne 1) { throw 'Anki.exe was not found in the unpacked files.' }
    Move-Folder $found[0].FullName $NewDir
}

# Returns the exit code.
function Invoke-Update($Root) {
    $lock = $null
    $ours = $false
    try {
        $Root = [IO.Path]::GetFullPath($Root).TrimEnd('\', '/')
        $app = Join-Path $Root 'App'
        $anki = Join-Path $app 'Anki'
        $new = Join-Path $app 'Anki.new'
        $old = Join-Path $app 'Anki.old'
        # Short name: the deepest file in Anki is 133 characters below its folder.
        # _w, Anki.new and Anki.old are ours only while the journal of an unfinished run exists.
        $work = Join-Path $Root '_w'
        $journal = Join-Path $app 'update.journal'

        # Windows allows 259; unpacking adds up to 151 characters to the root.
        if ($Root.Length -gt 100) { throw "The folder path is longer than 100 characters. Move Anki-Portable to a shorter path: $Root" }
        if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
            throw "winget is missing. Install 'App Installer' from the Microsoft Store."
        }
        $wingetVersion = winget --version
        if (-not (Test-WingetVersion $wingetVersion)) { throw "winget 1.6 or later is needed, found '$wingetVersion'. Update 'App Installer'." }
        if (Test-AnkiRunning $app) { throw 'Close the Anki from this folder first.' }
        $format = try { (New-Object IO.DriveInfo ([IO.Path]::GetPathRoot($Root))).DriveFormat } catch { 'unknown' }
        if ($format -ne 'NTFS') { Write-Warning "The drive is not NTFS ($format). Media sync may not work." }

        try {
            # Both casts are needed: they select the FileOptions overload, which deletes the file.
            $lock = New-Object IO.FileStream ((Join-Path $app 'update.lock'), [IO.FileMode]::OpenOrCreate,
                [IO.FileAccess]::ReadWrite, [IO.FileShare]::None, 1, [IO.FileOptions]::DeleteOnClose)
        } catch {
            throw "Cannot lock the App folder. Is another update running? $_"
        }

        $leftovers = @($work, $new, $old | Where-Object { Test-Path -LiteralPath $_ })
        if ($leftovers -and -not (Test-Path -LiteralPath $journal)) {
            throw "This script did not make the following, and it needs the name. Move or rename it, then run Install-Update.bat again: $($leftovers -join ', ')"
        }
        # Written before any of the three is created.
        Set-Content -LiteralPath $journal -Force -Value 'Install-Update is running or was interrupted.'
        $ours = $true

        # Repair what an interrupted run left behind.
        if ((Test-Path -LiteralPath $old) -and -not (Test-Path -LiteralPath $anki)) { Move-Folder $old $anki }
        Remove-Folder $new
        Remove-Folder $old
        Stop-LeftoverMsiexec $work
        try { Remove-Folder $work } catch {
            throw "Cannot remove $work; an earlier unpack or another program, such as an antivirus scan, may still be using it. Wait a few minutes, then run Install-Update.bat again. ($_)"
        }
        Remove-PartialBackup $Root
        Copy-SetupAddon $Root

        $latest = Get-LatestVersion (winget show --id Anki.Anki -e --source winget --versions --accept-source-agreements --disable-interactivity)
        if ($LASTEXITCODE -ne 0 -or -not $latest) { throw "winget could not tell the newest Anki version (exit code $LASTEXITCODE)." }
        $versionFile = Join-Path $anki 'AnkiPortable-version.txt'
        if ((Test-Path -LiteralPath $versionFile) -and (Test-Path -LiteralPath (Join-Path $anki 'Anki.exe')) -and
            "$(Get-Content -LiteralPath $versionFile)".Trim() -eq $latest) {
            Write-Host "Anki $latest is already the newest version."
            return 0
        }

        Write-Host "Downloading Anki $latest..."
        New-Item -ItemType Directory -Path $work | Out-Null
        Get-Anki $latest $work $new

        # The download takes long enough for Anki to have been started.
        if (Test-AnkiRunning $app) { throw 'Close the Anki from this folder first.' }
        Backup-Data $Root

        $hadAnki = Test-Path -LiteralPath $anki
        if ($hadAnki) { Move-Folder $anki $old }
        try {
            Move-Folder $new $anki
            Set-Content -LiteralPath $versionFile -Value $latest
        } catch {
            try {
                if (-not (Test-Path -LiteralPath $new)) { Move-Folder $anki $new }
                if ($hadAnki) { Move-Folder $old $anki }
            } catch {
                throw "The update failed and the old state could not be restored ($_). Run Install-Update.bat again to repair it."
            }
            throw
        }
        try { Remove-Folder $old } catch { Write-Warning "Could not remove $old; the next run tries again." }
        Write-Host "Done. Anki $latest is ready. Start AnkiPortable.exe."
        return 0
    } catch {
        Write-Host "ERROR: $_" -ForegroundColor Red
        return 1
    } finally {
        if ($ours) {
            foreach ($path in $work, $new) {
                try { Remove-Folder $path } catch { Write-Warning "Could not remove $path." }
            }
            # Keep the journal while anything is left, so the next run may remove it.
            if (-not ($work, $new, $old | Where-Object { Test-Path -LiteralPath $_ })) {
                Remove-Item -LiteralPath $journal -Force -ErrorAction SilentlyContinue
            }
        }
        if ($lock) { $lock.Dispose() }
    }
}

if ($MyInvocation.InvocationName -ne '.') {
    exit (Invoke-Update (Split-Path -Parent (Split-Path -Parent $PSScriptRoot)))
}
