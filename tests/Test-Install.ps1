# Real install through Install-Update.bat: downloads Anki with winget. Windows only, for a
# throwaway checkout (GitHub Actions): it writes App\Anki and a test profile in Data.
# Run: powershell -NoProfile -ExecutionPolicy Bypass -File tests\Test-Install.ps1
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $repo
# No exception for CI: a fresh checkout has neither, and anything there is someone's data.
if ((Test-Path -LiteralPath 'Data') -or (Test-Path -LiteralPath 'App\Anki')) {
    throw 'Data or App\Anki exists. Run this on a throwaway checkout.'
}

function Assert($Condition, $Name) {
    if (-not $Condition) { throw "FAIL $Name" }
    Write-Host "ok   $Name"
}
# stdin from nul answers the 'pause' at the end of the .bat.
function Invoke-Bat {
    cmd /d /c 'call Install-Update.bat < nul' | Tee-Object -Variable lines | Out-Host
    $script:batOutput = "$lines"
    return $LASTEXITCODE
}
function Assert-NoLeftovers {
    foreach ($path in '_w', 'App\Anki.new', 'App\Anki.old', 'App\update.journal', 'App\update.lock') {
        Assert (-not (Test-Path -LiteralPath $path)) "no $path"
    }
}

$exe = 'App\Anki\Anki.exe'
$versionFile = 'App\Anki\AnkiPortable-version.txt'
$marker = 'App\Anki\ci-marker.txt'
$collection = 'Data\Anki2\User 1\collection.anki2'

Assert ((Invoke-Bat) -eq 0) 'fresh install exit 0'
Assert (Test-Path -LiteralPath $exe) 'Anki.exe exists'
Assert ("$(Get-Content -LiteralPath $versionFile)".Trim()) 'version file is not empty'
Assert-NoLeftovers
$names = @(foreach ($key in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall') {
    Get-ChildItem -LiteralPath $key -ErrorAction SilentlyContinue |
        ForEach-Object { $_.GetValue('DisplayName') } | Where-Object { $_ }
})
Assert ($names.Count -gt 0) 'the uninstall registry keys could be read'
Assert (-not ($names -match '^Anki\b')) 'no Anki entry in the uninstall registry keys'

New-Item -ItemType Directory -Force -Path (Split-Path -Parent $collection) | Out-Null
Set-Content -LiteralPath $collection -Value 'test collection'
$hash = (Get-FileHash -LiteralPath $collection).Hash
Set-Content -LiteralPath $marker -Value 'keep'

Assert ((Invoke-Bat) -eq 0) 'second run exit 0'
Assert (Test-Path -LiteralPath $marker) 'second run: App\Anki not replaced'
Assert ((Get-FileHash -LiteralPath $collection).Hash -eq $hash) 'second run: collection unchanged'

# A stand-in winget, first on PATH, that fails 'download' and passes the rest on.
$winget = @(Get-Command winget -CommandType Application)[0].Source
$stub = Join-Path ([IO.Path]::GetTempPath()) ('ap-stub-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $stub | Out-Null
Set-Content -LiteralPath (Join-Path $stub 'winget.cmd') -Encoding Default -Value @(
    '@echo off',
    'if /i not "%~1"=="download" goto pass',
    'echo x> "%~dp0download.called"',
    'exit 1',
    ':pass',
    "`"$winget`" %*",
    'exit /b %ERRORLEVEL%')
Set-Content -LiteralPath $versionFile -Value '1.0'
$oldPath = $env:PATH
$env:PATH = "$stub;$oldPath"
try { $code = Invoke-Bat } finally { $env:PATH = $oldPath }

Assert (Test-Path -LiteralPath (Join-Path $stub 'download.called')) 'failed download: the stand-in was asked to download'
Assert ($code -ne 0) 'failed download: exit code not 0'
# The stand-in writes no files, so a later check would fail too: ask for this one by name.
Assert ($script:batOutput -match 'winget download failed \(exit code 1\)') 'failed download: stopped by the winget exit code'
Assert ((Test-Path -LiteralPath $marker) -and (Test-Path -LiteralPath $exe)) 'failed download: old Anki kept'
Assert ((Get-FileHash -LiteralPath $collection).Hash -eq $hash) 'failed download: collection unchanged'
Assert-NoLeftovers

# The version file still says 1.0, so this run is a real upgrade.
Assert ((Invoke-Bat) -eq 0) 'upgrade exit 0'
Assert ((Test-Path -LiteralPath $exe) -and -not (Test-Path -LiteralPath $marker)) 'upgrade: App\Anki replaced'
Assert ("$(Get-Content -LiteralPath $versionFile)".Trim() -ne '1.0') 'upgrade: new version stored'
Assert ((Get-FileHash -LiteralPath $collection).Hash -eq $hash) 'upgrade: collection unchanged'
$backup = @(Get-ChildItem -Path 'Data\Backups\*\User 1\collection.anki2')
Assert ($backup.Count -eq 1 -and (Get-FileHash -LiteralPath $backup[0].FullName).Hash -eq $hash) 'upgrade: collection backed up'
Assert-NoLeftovers
# The last native command failed on purpose; do not let the CI step inherit its exit code.
exit 0
