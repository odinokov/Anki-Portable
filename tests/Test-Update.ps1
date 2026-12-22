# Run: pwsh -NoProfile -File tests/Test-Update.ps1
# winget, msiexec (in most tests) and the process check are replaced; no network, nothing installed.
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
. (Join-Path (Join-Path (Join-Path $repo 'App') 'Utils') 'Update-Anki.ps1')

$script:failed = 0
function Assert($Condition, $Name) {
    if ($Condition) { Write-Host "ok   $Name" } else { Write-Host "FAIL $Name"; $script:failed++ }
}
function P { $p = $args[0]; foreach ($a in $args[1..($args.Count - 1)]) { $p = Join-Path $p $a }; $p }
# In full: a CI runner's TEMP has a short 8.3 name, which Windows PowerShell 5.1 expands later.
$temp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())

# --- mocks ---
$realMsiexec = ${function:Expand-Msi}
$realRemove = ${function:Remove-Folder}
$script:wingetVersion = 'v1.30.320'
$script:latest = '26.11'
$script:badHash = $false
$script:msiExit = 0
$script:layout = 'PFiles64'
$script:running = $false
$script:calls = @()
function winget {
    $script:calls += ($args -join ' ')
    $global:LASTEXITCODE = 0
    if ($args[0] -eq '--version') { return $script:wingetVersion }
    if ($args[0] -eq 'show') { return @('Found Anki [Anki.Anki]', 'Version', '-------', $script:latest, '26.09.5') }
    $dir = $args[[array]::IndexOf($args, '-d') + 1]
    $msi = Join-Path $dir 'Anki.msi'
    Set-Content -LiteralPath $msi -Value "msi $($script:latest)"
    $hash = (Get-FileHash -LiteralPath $msi -Algorithm SHA256).Hash
    if ($script:badHash) { $hash = '0' * 64 }
    Set-Content -LiteralPath (Join-Path $dir 'Anki.yaml') -Value @(
        'PackageIdentifier: Anki.Anki', 'Installers:',
        '- Architecture: arm64', '  InstallerSha256: 1111',
        '- InstallerUrl: https://example.invalid/x64.msi', '  AppsAndFeaturesEntries:',
        '  - ProductCode: x', '  Architecture: x64', "  InstallerSha256: $hash",
        'ManifestType: merged')
}
function Expand-Msi($Msi, $Target) {
    if ($script:msiExit -eq 0) {
        $dir = P $Target $script:layout 'Anki'
        New-Item -ItemType Directory -Force -Path $dir | Out-Null
        Set-Content -LiteralPath (Join-Path $dir 'Anki.exe') -Value (Get-Content -LiteralPath $Msi)
    }
    return $script:msiExit
}
function Test-AnkiRunning($AppDir) { return $script:running }
# Never the real process list: the tests must not see or end an msiexec of this PC.
$script:query = { }
function Get-MsiexecProcess { & $script:query }
$env:PROCESSOR_ARCHITECTURE = 'AMD64'
$env:PROCESSOR_ARCHITEW6432 = ''

function New-Root {
    $r = P $temp ('ap [t] ' + [guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Force -Path (P $r 'App' 'Setup' 'anki_portable_setup') | Out-Null
    Set-Content -LiteralPath (P $r 'App' 'Setup' 'anki_portable_setup' '__init__.py') -Value '# v2'
    return $r
}
function Read-Exe($r) { Get-Content -LiteralPath (P $r 'App' 'Anki' 'Anki.exe') }
function Leftovers($r) {
    @((P $r '_w'), (P $r 'App' 'Anki.new'), (P $r 'App' 'Anki.old')) | Where-Object { Test-Path -LiteralPath $_ }
}
function Backups($r) { @(Get-ChildItem -LiteralPath (P $r 'Data' 'Backups') -Directory -ErrorAction SilentlyContinue) }

# --- pure functions ---
Assert ((Get-LatestVersion @('Found x', 'Version', '-----', '26.11', '26.09')) -eq '26.11') 'latest version is the first after the dashes'
Assert ($null -eq (Get-LatestVersion @('No package found'))) 'no version in other output'
Assert ((Get-Architecture 'ARM64' '') -eq 'arm64') 'arm64'
Assert ((Get-Architecture 'x86' 'AMD64') -eq 'x64') '32-bit shell on x64'
Assert (Test-WingetVersion 'v1.6.2771') 'winget 1.6 accepted'
Assert (-not (Test-WingetVersion 'v1.5.100')) 'winget 1.5 rejected'
Assert (Test-WingetVersion 'v1.7.0-preview') 'preview suffix accepted'
Assert ($null -eq (Get-ManifestHash @('Installers:', '- Architecture: x64', '- Architecture: arm64', '  InstallerSha256: AA') 'x64')) 'hash not taken from another block'

# --- fresh install ---
$r = New-Root
Assert ((Invoke-Update $r) -eq 0) 'fresh install exit 0'
Assert ((Read-Exe $r) -eq 'msi 26.11') 'fresh install places App/Anki'
Assert ((Get-Content -LiteralPath (P $r 'App' 'Anki' 'AnkiPortable-version.txt')) -eq '26.11') 'version stored'
Assert (Test-Path -LiteralPath (P $r 'Data' 'Anki2' 'addons21' 'anki_portable_setup' '__init__.py')) 'add-on copied'
Assert (-not (Leftovers $r)) 'no leftovers'
Assert ([bool]($script:calls -match '--architecture x64')) 'architecture passed'

# --- same version: no download ---
$addon = P $r 'Data' 'Anki2' 'addons21' 'anki_portable_setup'
Set-Content -LiteralPath (P $addon 'meta.json') -Value 'keep'
New-Item -ItemType Directory -Path (P $addon 'user_files') | Out-Null
Set-Content -LiteralPath (P $addon '__init__.py') -Value '# v1'
$script:calls = @()
Assert ((Invoke-Update $r) -eq 0) 'up to date exit 0'
Assert (-not ($script:calls -match '^download')) 'up to date: no download'
Assert ((Get-Content -LiteralPath (P $addon '__init__.py')) -eq '# v2') 'add-on refreshed'
Assert ((Test-Path -LiteralPath (P $addon 'meta.json')) -and (Test-Path -LiteralPath (P $addon 'user_files'))) 'meta.json and user_files kept'

# --- upgrade with backups ---
New-Item -ItemType Directory -Path (P $r 'Data' 'Anki2' 'User 1') | Out-Null
Set-Content -LiteralPath (P $r 'Data' 'Anki2' 'User 1' 'collection.anki2') -Value 'cards'
Set-Content -LiteralPath (P $r 'Data' 'Anki2' 'prefs21.db') -Value 'prefs'
foreach ($n in '20200101-000000', '20200102-000000', '20200103-000000', 'mine') {
    New-Item -ItemType Directory -Force -Path (P $r 'Data' 'Backups' $n) | Out-Null
}
$script:latest = '26.12'
Assert ((Invoke-Update $r) -eq 0) 'upgrade exit 0'
Assert ((Read-Exe $r) -eq 'msi 26.12') 'upgrade swaps the app'
$names = @(Backups $r | ForEach-Object Name | Sort-Object)
Assert ($names.Count -eq 4 -and $names -contains 'mine' -and $names -notcontains '20200101-000000') 'last 3 own backups kept, others untouched'
$new = @($names | Where-Object { $_ -ne 'mine' })[-1]
Assert ((Get-Content -LiteralPath (P $r 'Data' 'Backups' $new 'User 1' 'collection.anki2')) -eq 'cards') 'collection backed up'
Assert (Test-Path -LiteralPath (P $r 'Data' 'Backups' $new 'prefs21.db')) 'prefs backed up'

# --- failures keep the old version ---
$script:latest = '26.13'
function Fails($Name) {
    Assert ((Invoke-Update $r) -ne 0) "$Name -> non-zero"
    Assert ((Read-Exe $r) -eq 'msi 26.12') "$Name -> old app works"
    Assert (-not (Leftovers $r)) "$Name -> no leftovers"
}
$script:badHash = $true; Fails 'hash mismatch'; $script:badHash = $false
$script:msiExit = 1603; Fails 'msiexec error'; $script:msiExit = 0
$script:msiExit = 1618
$out = @(Invoke-Update $r 6>&1)
Assert ($out[-1] -ne 0 -and "$out" -match 'Another installation .*1618.*Wait until it ends, then run Install-Update.bat') '1618 -> says what to do'
Assert ((Read-Exe $r) -eq 'msi 26.12' -and -not (Leftovers $r)) '1618 -> old app works, no leftovers'
$script:msiExit = 0
$script:layout = 'x'; New-Item -ItemType Directory -Force -Path (P $r 'keep') | Out-Null
$realExpand = ${function:Expand-Msi}
function Expand-Msi($Msi, $Target) { return 0 }
Fails 'no Anki.exe'
function Expand-Msi($Msi, $Target) { & $realExpand $Msi $Target }
$script:layout = 'PFiles64'

# swap fails after the old app was moved away
$realSwap = ${function:Move-Folder}
function Move-Folder($From, $To) {
    if ($From -like '*Anki.new') { throw 'simulated rename failure' }
    & $realSwap $From $To
}
Fails 'rename failure'
function Move-Folder($From, $To) { & $realSwap $From $To }

$script:running = $true; $script:calls = @(); Fails 'Anki running'; $script:running = $false
Assert (-not ($script:calls -match '^(show|download)')) 'Anki running: nothing done'
$script:wingetVersion = 'v1.5.0'; Fails 'old winget'; $script:wingetVersion = 'v1.30.320'

# --- path limit ---
function Get-Listing($r) {
    @(Get-ChildItem -LiteralPath $r -Recurse -Force | ForEach-Object {
        # Folder times change when the lock file comes and goes.
        if ($_.PSIsContainer) { $_.FullName } else { "$($_.FullName) $($_.Length) $($_.LastWriteTimeUtc.Ticks)" }
    }) -join "`n"
}
function New-LongRoot($Length) {
    $base = $temp.TrimEnd('\', '/')
    $root = P $base ('L' * ($Length - $base.Length - 1))
    New-Item -ItemType Directory -Path (P $root 'App' 'Setup' 'anki_portable_setup') -Force | Out-Null
    Set-Content -LiteralPath (P $root 'App' 'Setup' 'anki_portable_setup' '__init__.py') -Value '# v2'
    return $root
}
$fits = New-LongRoot 100
Assert ($fits.Length -eq 100 -and (Invoke-Update $fits) -eq 0) 'path of 100 characters installs'
$long = New-LongRoot 101
$before = Get-Listing $long
$out = @(Invoke-Update $long 6>&1)
Assert ($out[-1] -ne 0 -and "$out" -match 'longer than 100 characters') 'path of 101 characters -> clear message'
Assert ((Get-Listing $long) -eq $before) 'path of 101 characters -> nothing changed'
Remove-Item -LiteralPath $fits, $long -Recurse -Force

# --- lock ---
$lockFile = P $r 'App' 'update.lock'
$journal = P $r 'App' 'update.journal'
Assert (-not (Test-Path -LiteralPath $lockFile) -and -not (Test-Path -LiteralPath $journal)) 'no lock or journal after failed runs'
Assert ((Invoke-Update $r) -eq 0 -and -not (Test-Path -LiteralPath $lockFile) -and -not (Test-Path -LiteralPath $journal)) 'no lock or journal after a good run'
$held = [IO.File]::Open($lockFile, 'OpenOrCreate', 'ReadWrite', 'None')
New-Item -ItemType Directory -Path (P $r '_w') | Out-Null
Set-Content -LiteralPath $journal -Value 'x'
Assert ((Invoke-Update $r) -ne 0 -and (Test-Path -LiteralPath (P $r '_w'))) 'second updater is refused and deletes nothing'
$held.Dispose()
Remove-Item -LiteralPath $lockFile, $journal, (P $r '_w') -Force

# --- folders the script did not make ---
$script:latest = '26.14'
foreach ($parts in @(, @('_w')) + @(, @('App', 'Anki.new')) + @(, @('App', 'Anki.old'))) {
    foreach ($content in 'mine', $null) {
        $foreign = $r; foreach ($part in $parts) { $foreign = Join-Path $foreign $part }
        New-Item -ItemType Directory -Path $foreign | Out-Null
        if ($content) { Set-Content -LiteralPath (Join-Path $foreign $content) -Value 'keep' }
        $before = Get-Listing $r
        $out = @(Invoke-Update $r 6>&1)
        $label = "foreign $($parts -join '/') ($(if ($content) { 'with a file' } else { 'empty' }))"
        Assert ($out[-1] -ne 0 -and "$out".Contains($foreign)) "$label -> message names it"
        Assert ((Get-Listing $r) -eq $before) "$label -> nothing deleted or changed"
        Remove-Item -LiteralPath $foreign -Recurse -Force
    }
}

# --- a run killed at any stage is repaired ---
# Each snapshot is the folder as a kill at that moment would leave it.
$script:snapshots = @()
function Save-Snapshot($Root, $Stage) {
    $copy = New-Root
    foreach ($item in Get-ChildItem -LiteralPath $Root -Recurse -Force | Sort-Object FullName) {
        if ($item.Name -eq 'update.lock') { continue }
        $target = Join-Path $copy $item.FullName.Substring($Root.Length + 1)
        if ($item.PSIsContainer) { New-Item -ItemType Directory -Force -Path $target | Out-Null }
        else { Copy-Item -LiteralPath $item.FullName -Destination $target -Force }
    }
    $script:snapshots += [pscustomobject]@{ Root = $copy; Stage = $Stage }
}
$k = New-Root
Assert ((Invoke-Update $k) -eq 0) 'base install for the kill test'
$script:latest = '26.15'
$realWingetPlain = ${function:winget}
function winget {
    & $realWingetPlain @args
    if ($args[0] -eq 'download') { Save-Snapshot $k 'after download' }
}
function Expand-Msi($Msi, $Target) { $code = & $realExpand $Msi $Target; Save-Snapshot $k 'after unpack'; return $code }
function Move-Folder($From, $To) {
    & $realSwap $From $To
    Save-Snapshot $k "after rename to $(Split-Path -Leaf $To)"
}
function Remove-Folder($Path) {
    if ((Split-Path -Leaf $Path) -eq 'Anki.old' -and (Test-Path -LiteralPath $Path)) {
        Remove-Item -LiteralPath (Join-Path $Path 'Anki.exe')
        Save-Snapshot $k 'half-removed Anki.old'
    }
    & $realRemove $Path
}
Assert ((Invoke-Update $k) -eq 0) 'upgrade for the kill test'
function winget { & $realWingetPlain @args }
function Expand-Msi($Msi, $Target) { & $realExpand $Msi $Target }
function Move-Folder($From, $To) { & $realSwap $From $To }
function Remove-Folder($Path) { & $realRemove $Path }
$stages = $script:snapshots.Stage -join ', '
Assert ($script:snapshots.Count -ge 5) "stages captured: $stages"
foreach ($snap in $script:snapshots) {
    $s = $snap.Root
    Assert ((Invoke-Update $s) -eq 0 -and (Read-Exe $s) -eq 'msi 26.15' -and -not (Leftovers $s) -and
        -not (Test-Path -LiteralPath (P $s 'App' 'update.journal'))) "killed $($snap.Stage) -> repaired"
    Remove-Item -LiteralPath $s -Recurse -Force
}
Remove-Item -LiteralPath $k -Recurse -Force

# --- swap and restore both fail ---
$script:latest = '26.16'
function Move-Folder($From, $To) {
    if ($From -like '*Anki.new' -or $From -like '*Anki.old') { throw 'simulated rename failure' }
    & $realSwap $From $To
}
$out = @(Invoke-Update $r 6>&1)
Assert ($out[-1] -ne 0 -and "$out" -match 'Run Install-Update.bat again') 'double rename failure -> says to run again'
function Move-Folder($From, $To) { & $realSwap $From $To }
Assert ((Invoke-Update $r) -eq 0 -and (Read-Exe $r) -eq 'msi 26.16' -and -not (Leftovers $r)) 'double rename failure -> next run repairs'

# --- backups that cannot be removed, and partial ones ---
foreach ($n in '20190101-000000', '20190101-000000.partial', '20190101-000000-2.partial', 'mine.partial') {
    New-Item -ItemType Directory -Force -Path (P $r 'Data' 'Backups' $n) | Out-Null
}
function Remove-Folder($Path) {
    if ($Path -like '*20190101-000000') { throw 'file in use' }
    & $realRemove $Path
}
$script:latest = '26.17'
$out = @(Invoke-Update $r 3>&1 6>&1)
Assert ($out[-1] -eq 0 -and (Read-Exe $r) -eq 'msi 26.17') 'locked old backup -> update continues'
Assert ("$out" -match 'Could not remove the old backup') 'locked old backup -> warning'
function Remove-Folder($Path) { & $realRemove $Path }
$names = @(Backups $r | ForEach-Object Name)
Assert (-not ($names -match '^\d.*partial$') -and $names -contains 'mine.partial') 'own partial backups removed, others kept'

# --- a read-only journal does not block ---
New-Item -ItemType Directory -Path (P $r '_w') | Out-Null
Set-Content -LiteralPath $journal -Value 'x'
Set-ItemProperty -LiteralPath $journal -Name IsReadOnly -Value $true
Assert ((Invoke-Update $r) -eq 0 -and -not (Leftovers $r) -and -not (Test-Path -LiteralPath $journal)) 'read-only journal -> runs and is removed'

# --- a rename that is blocked for a while ---
$realDirectory = ${function:Move-Directory}
$script:blockCode = 0x80070005
$script:blocked = 0
$script:tries = 0
function Move-Directory($From, $To) {
    $script:tries++
    if ($From -like '*Anki.new' -or $From -like '*src') {
        if ($script:blocked -gt 0) {
            $script:blocked--
            # The shape PowerShell 5.1 gives a failed .NET call.
            $inner = New-Object IO.IOException 'blocked', $script:blockCode
            throw (New-Object Management.Automation.MethodInvocationException 'wrapped', $inner)
        }
    }
    & $realDirectory $From $To
}
function Try-Move($From, $To) {
    $script:tries = 0
    try { @(Move-Folder $From $To 6>&1) } catch { $_ }
}
$script:MoveRetrySeconds = 30
$src = P $r 'src'; $dst = P $r 'dst'
foreach ($code in 0x80070005, 0x80070020) {
    New-Item -ItemType Directory -Path $src | Out-Null
    $script:blockCode = $code; $script:blocked = 3
    $out = @(Try-Move $src $dst)
    Assert ((Test-Path -LiteralPath $dst) -and $script:tries -eq 4) ('blocked then free ({0:X8}) -> moved' -f $code)
    Assert ($out.Count -eq 1 -and "$out" -match 'Waiting') 'one message while waiting'
    Remove-Item -LiteralPath $dst
}
$script:MoveRetrySeconds = 1
New-Item -ItemType Directory -Path $src | Out-Null
$script:blocked = 1000
$timer = [Diagnostics.Stopwatch]::StartNew()
$err = Try-Move $src $dst | Select-Object -Last 1
Assert ($err.Exception.GetBaseException().Message -eq 'blocked' -and $script:tries -gt 1) 'blocked for good -> original error'
Assert ($timer.Elapsed.TotalSeconds -ge 1 -and $timer.Elapsed.TotalSeconds -lt 5) 'gives up after the limit'
$script:blocked = 1; $script:blockCode = 0x80070002
$err = Try-Move $src $dst | Select-Object -Last 1
Assert ($err -is [Management.Automation.ErrorRecord] -and $script:tries -eq 1) 'other error code -> no retry'
$script:blocked = 0
$err = Try-Move (P $r 'missing') $dst | Select-Object -Last 1
Assert ($err -is [Management.Automation.ErrorRecord] -and $script:tries -eq 1) 'missing source -> no retry'
New-Item -ItemType Directory -Path $dst | Out-Null
$err = Try-Move $src $dst | Select-Object -Last 1
Assert ($err -is [Management.Automation.ErrorRecord] -and $script:tries -eq 1) 'existing target -> no retry'
Remove-Item -LiteralPath $src, $dst

$script:latest = '26.18'; $script:blockCode = 0x80070005; $script:blocked = 1000
Assert ((Invoke-Update $r) -ne 0 -and (Read-Exe $r) -eq 'msi 26.17' -and -not (Leftovers $r)) 'swap blocked for good -> old app works'
$script:blocked = 2; $script:MoveRetrySeconds = 30
Assert ((Invoke-Update $r) -eq 0 -and (Read-Exe $r) -eq 'msi 26.18') 'swap blocked briefly -> upgrade succeeds'
function Move-Directory($From, $To) { & $realDirectory $From $To }

# --- stand-in processes for msiexec ---
function Start-StandIn($Windows, $Unix) {
    $info = New-Object Diagnostics.ProcessStartInfo
    if ($env:OS -eq 'Windows_NT') { $info.FileName = 'cmd.exe'; $info.Arguments = "/c $Windows" }
    else { $info.FileName = 'sh'; $info.Arguments = "-c `"$Unix`"" }
    $info.UseShellExecute = $false
    [Diagnostics.Process]::Start($info)
}
# Hangs, and is one process, so that a kill leaves nothing behind.
function Start-Hang {
    $info = New-Object Diagnostics.ProcessStartInfo
    if ($env:OS -eq 'Windows_NT') { $info.FileName = 'ping.exe'; $info.Arguments = '-n 60 127.0.0.1' }
    else { $info.FileName = 'sleep'; $info.Arguments = '60' }
    $info.UseShellExecute = $false
    $info.RedirectStandardOutput = $true
    [Diagnostics.Process]::Start($info)
}
# Ends by itself with code 7 after about 1 s: longer than the stall limit below.
function Start-Unpack { Start-StandIn 'ping -n 2 127.0.0.1 >nul & exit 7' 'sleep 1.2; exit 7' }
function Row($Id, $Read, $Write, $Line, $Created) {
    [pscustomobject]@{ ProcessId = $Id; ReadTransferCount = $Read; WriteTransferCount = $Write; CommandLine = $Line; CreationDate = $Created }
}
function Wait-StandIn($Process) {
    $script:standIn = $Process
    $script:queries = 0
    try { @(Wait-Msiexec $Process 6>&1) } catch { $_ }
}

# --- an unpack that hangs is stopped, a healthy one never ---
$script:PollSeconds = 0.1; $script:StallSeconds = 0.5
$script:query = { Row $script:standIn.Id 5 5; Row 1 5 5 }
$hung = Start-Hang
$timer = [Diagnostics.Stopwatch]::StartNew()
$out = @(Wait-StandIn $hung)
Assert ("$($out[-1])" -match 'no progress .*was stopped\. Wait a few minutes, then run Install-Update.bat' -and $timer.Elapsed.TotalSeconds -lt 10) 'constant counters -> stopped with a clear message'
Assert ($hung.WaitForExit(0)) 'constant counters -> msiexec is dead'

# A kill that does not end the process must not be reported as a stop.
$script:KillWaitSeconds = 0.2
$hung = Start-Hang
$hung | Add-Member -MemberType ScriptMethod -Name Kill -Value { } -Force
$out = @(Wait-StandIn $hung)
Assert ("$($out[-1])" -match 'no progress .*could not be stopped\. Wait a few minutes' -and -not $hung.HasExited) 'kill without effect -> says it could not be stopped'
$hung.PSBase.Kill()
$script:KillWaitSeconds = 10

# Three equal samples in a row from here on would be a stall.
$script:StallSeconds = 0.2

# The PC slept: much time passed between two equal samples, but almost none of it was polling.
$script:query = {
    $script:queries++
    if ($script:queries -eq 2) { Start-Sleep -Milliseconds 800 }
    Row $script:standIn.Id 5 5; Row 1 5 ([Math]::Max(2, $script:queries))
}
$out = @(Wait-StandIn (Start-StandIn 'ping -n 3 127.0.0.1 >nul & exit 7' 'sleep 2; exit 7'))
Assert ($out[-1] -is [int] -and $out[-1] -eq 7) 'a jump in time between equal samples -> not stopped'

foreach ($case in @(
        @{ Name = 'changing read counter'; Query = { $script:queries++; Row $script:standIn.Id $script:queries 5; Row 1 5 5 } },
        @{ Name = 'changing write counter of the service'; Query = { $script:queries++; Row $script:standIn.Id 5 5; Row 1 5 $script:queries } },
        @{ Name = 'query that throws'; Query = { throw 'no WMI' } },
        @{ Name = 'empty result'; Query = { } },
        @{ Name = 'null counter'; Query = { Row $script:standIn.Id 5 5; Row 1 5 $null } },
        @{ Name = 'own row only'; Query = { Row $script:standIn.Id 5 5 } },
        @{ Name = 'own row missing'; Query = { Row 1 5 5; Row 2 5 5 } },
        @{ Name = 'every other query fails'; Query = {
                if ($script:queries++ % 2) { throw 'no WMI' }; Row $script:standIn.Id 5 5; Row 1 5 5 } }
    )) {
    $script:query = $case.Query
    $out = @(Wait-StandIn (Start-Unpack))
    Assert ($out[-1] -is [int] -and $out[-1] -eq 7) "$($case.Name) -> not stopped, exit code returned"
}
Assert ("$out" -match 'Still unpacking \(0:\d\d\)') 'a long unpack reports the time'
Assert ((Format-Elapsed 15.9) -ceq '0:15' -and (Format-Elapsed 62) -ceq '1:02' -and (Format-Elapsed 4510) -ceq '75:10') 'elapsed time as minutes:seconds'

# the unpack ends by itself while the last query runs
$script:query = {
    if (++$script:queries -eq 3) { $script:standIn.WaitForExit() }
    Row $script:standIn.Id 5 5; Row 1 5 5
}
$out = @(Wait-StandIn (Start-Unpack))
Assert ($out[-1] -is [int] -and $out[-1] -eq 7) 'ended just before the stop -> its exit code, no stall'
$script:PollSeconds = 15; $script:StallSeconds = 300

# --- the msiexec arguments ---
Assert ((Get-MsiexecArguments 'D:\a b\_w\dl\Anki.msi' 'D:\a b\_w') -ceq '/a "D:\a b\_w\dl\Anki.msi" /qn ROOTDRIVE=D:\ TARGETDIR="D:\a b\_w"') 'drive letter -> ROOTDRIVE of the target'
Assert ((Get-MsiexecArguments 'd:\x.msi' 'd:\_w') -ceq '/a "d:\x.msi" /qn ROOTDRIVE=d:\ TARGETDIR="d:\_w"') 'lower-case drive'
Assert ((Get-MsiexecArguments 'x.msi' '\\server\share\_w') -ceq '/a "x.msi" /qn TARGETDIR="\\server\share\_w"') 'UNC target -> no ROOTDRIVE'
Assert ((Get-MsiexecArguments 'x.msi' '/a b/_w') -ceq '/a "x.msi" /qn TARGETDIR="/a b/_w"') 'Unix target -> no ROOTDRIVE'

# --- an msiexec left by a closed window ---
$work = P $r '_w'
function Line($Source, $Target) {
    'C:\Windows\System32\msiexec.exe ' + (Get-MsiexecArguments (P $Source 'dl' 'Anki.msi') $Target)
}
$ours = Start-Hang
# An msiexec that was started without ROOTDRIVE.
$old = Start-Hang
$oldLine = "C:\Windows\System32\msiexec.exe /a `"$(P $work 'dl' 'Anki.msi')`" /qn TARGETDIR=`"$work`""
# On Linux the function adds no ROOTDRIVE, so it is put in here.
$newLine = (Line $work $work) -replace '/qn (ROOTDRIVE=\S+ )?', '/qn ROOTDRIVE=D:\ '
$others = [ordered]@{
    'no command line' = $null
    'a longer folder name' = Line "${work}2" "${work}2"
    'another folder' = Line (P $temp 'x' '_w') (P $temp 'x' '_w')
    'a folder that [t] matches as a wildcard' = Line $work.Replace('[t]', 't') $work.Replace('[t]', 't')
    'only TARGETDIR ours' = Line (P $temp 'x' '_w') $work
    'only the MSI path ours' = Line $work (P $temp 'x' '_w')
}
$script:rows = @()
$alive = @{}
foreach ($name in $others.Keys) {
    $alive[$name] = Start-Hang
    $script:rows += Row $alive[$name].Id 5 5 $others[$name] $alive[$name].StartTime
}
# A reused process id: the command line is ours, but the process is not the one that was listed.
foreach ($name in 'another CreationDate', 'no CreationDate') {
    $alive[$name] = Start-Hang
    $created = if ($name -eq 'another CreationDate') { $alive[$name].StartTime.AddSeconds(-60) }
    $script:rows += Row $alive[$name].Id 5 5 (Line $work $work) $created
}
$script:rows += Row $ours.Id 5 5 $newLine.ToUpperInvariant() $ours.StartTime
$script:rows += Row $old.Id 5 5 $oldLine $old.StartTime
$script:query = { $script:rows }
Assert (-not (Test-Path -LiteralPath $work) -and -not (Test-Path -LiteralPath $journal)) 'leftover msiexec: no _w, no journal'
$out = @(Invoke-Update $r 3>&1 6>&1)
Assert ($out[-1] -is [int] -and $out[-1] -eq 0) 'leftover msiexec -> run succeeds'
Assert ($ours.WaitForExit(0)) 'leftover msiexec of this folder is ended'
Assert ($old.WaitForExit(0)) 'leftover msiexec without ROOTDRIVE is ended'
Assert (@($out -match 'earlier run left behind').Count -eq 2) 'the user is told once per process'
Assert (@($out -match 'Could not stop msiexec process').Count -eq 2) 'unconfirmed process -> warning'
foreach ($name in @($alive.Keys)) {
    Assert (-not $alive[$name].WaitForExit(0)) "msiexec with $name is not ended"
    $alive[$name].Kill()
}
$script:query = { throw 'no WMI' }
$out = @(Invoke-Update $r 3>&1 6>&1)
Assert ($out[-1] -eq 0 -and "$out" -match 'Could not look for an earlier unpack') 'query fails before the run -> warning only'
$script:query = { }

# --- a work folder that is still in use ---
New-Item -ItemType Directory -Path $work | Out-Null
Set-Content -LiteralPath $journal -Value 'x'
function Remove-Folder($Path) {
    if ($Path -like '*_w') { throw 'file in use' }
    & $realRemove $Path
}
$out = @(Invoke-Update $r 3>&1 6>&1)
Assert ($out[-1] -ne 0 -and "$out".Contains("Cannot remove $work") -and "$out" -match 'another program.*Wait a few minutes.*file in use') 'locked _w -> says to wait and why'
Assert ((Test-Path -LiteralPath $journal) -and (Read-Exe $r) -eq 'msi 26.18') 'locked _w -> journal kept, old app works'
function Remove-Folder($Path) { & $realRemove $Path }
Assert ((Invoke-Update $r) -eq 0 -and -not (Leftovers $r) -and -not (Test-Path -LiteralPath $journal)) 'locked _w -> next run repairs'

# --- the real msiexec call, against a stand-in ---
if ($env:OS -ne 'Windows_NT') {
    $bin = P $r 'bin [x]'
    New-Item -ItemType Directory -Path $bin | Out-Null
    Set-Content -LiteralPath (Join-Path $bin 'msiexec.exe') -Value "#!/bin/sh`nprintf '%s|' `"`$@`" > `"`$(dirname `"`$0`")/args`"`nexit 7"
    chmod +x (Join-Path $bin 'msiexec.exe')
    function Get-MsiexecPath { Join-Path $bin 'msiexec.exe' }
    $code = & $realMsiexec '/a b/x.msi' '/a b/_w'
    Assert ($code -is [int] -and $code -eq 7) 'msiexec exit code returned'
    Assert ((Get-Content -LiteralPath (Join-Path $bin 'args')) -eq '/a|/a b/x.msi|/qn|TARGETDIR=/a b/_w|') 'msiexec arguments'
}

# --- another arm64 folder name ---
$env:PROCESSOR_ARCHITECTURE = 'ARM64'
$script:layout = 'ProgramFilesArm64'
$r2 = New-Root
$realWinget = ${function:winget}
function winget {
    & $realWinget @args
    if ($args[0] -eq 'download') {
        $dir = $args[[array]::IndexOf($args, '-d') + 1]
        $hash = (Get-FileHash -LiteralPath (Join-Path $dir 'Anki.msi') -Algorithm SHA256).Hash
        Set-Content -LiteralPath (Join-Path $dir 'Anki.yaml') -Value @('Installers:', '- Architecture: arm64', "  InstallerSha256: $hash")
    }
}
Assert ((Invoke-Update $r2) -eq 0 -and (Test-Path -LiteralPath (P $r2 'App' 'Anki' 'Anki.exe'))) 'arm64 with another folder name'

Remove-Item -LiteralPath $r, $r2 -Recurse -Force
Write-Host "$script:failed failure(s)"
exit ([int]($script:failed -gt 0))
