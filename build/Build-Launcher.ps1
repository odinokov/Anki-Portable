# Builds AnkiPortable.exe from App\AppInfo with PortableApps.com Launcher 2.2.9.
# -PalPath: the folder of the unpacked PortableApps.comLauncher_2.2.9.paf.exe.
param([Parameter(Mandatory = $true)][string]$PalPath)
$ErrorActionPreference = 'Stop'

$root = Split-Path -Parent $PSScriptRoot
$pal = (Resolve-Path -LiteralPath $PalPath).ProviderPath
$exe = Join-Path $root 'AnkiPortable.exe'
$log = Join-Path ([IO.Path]::GetTempPath()) 'AnkiPortable-makensis.log'
$appInfo = Get-Content -LiteralPath (Join-Path $root 'App\AppInfo\appinfo.ini')
$version = ($appInfo -match '^PackageVersion=')[0].Split('=')[1].Trim()

if (Test-Path -LiteralPath $exe) { Remove-Item -LiteralPath $exe }
# The same line the PortableApps.com Launcher Generator runs.
& (Join-Path $pal 'App\NSIS\makensis.exe') "/O$log" "/DPACKAGE=$root" '/DNamePortable=Anki Portable' '/DAppID=AnkiPortable' "/DVersion=$version" (Join-Path $pal 'Other\Source\PortableApps.comLauncher.nsi')
if ($LASTEXITCODE -ne 0 -or -not (Test-Path -LiteralPath $exe)) { throw "makensis failed, see $log" }
Write-Host "Built $exe"
Write-Host "SHA-256: $((Get-FileHash -LiteralPath $exe -Algorithm SHA256).Hash.ToLowerInvariant())"
