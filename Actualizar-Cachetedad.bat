<# : Cachetedad installer and updater. Double-click to run. The PowerShell code below does the work.
@echo off
if not defined CACHETEDAD_SELF set "CACHETEDAD_SELF=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "iex ([IO.File]::ReadAllText($env:CACHETEDAD_SELF))" && exit /b 0 || exit /b 1
#>
# Installs or updates the Cachetedad addon from its latest GitHub release.
# - Next to Cachetedad.toc (inside AddOns\Cachetedad) it updates that folder.
# - Anywhere else it finds the WoW Forever AddOns folder (registry, usual paths, or asks).
# It only writes inside the Cachetedad addon folder (plus a temp folder and a backup under
# %LOCALAPPDATA%\Cachetedad), checks the zip before replacing anything, and restores the
# previous version if anything fails. WTF / SavedVariables are never touched.
# Test switches: CACHETEDAD_ADDONS (AddOns folder), CACHETEDAD_TEST_ZIP (local zip instead of
# the download), CACHETEDAD_TEST_LATEST (version to compare against), CACHETEDAD_TEST_FAIL
# (fail after removing the old files), CACHETEDAD_NOPAUSE (do not wait for Enter).
$ErrorActionPreference = 'Stop'
$Repo = 'rmjourdan/Cachetedad'
$DownloadPrefix = "https://github.com/$Repo/releases/download/"
$es = (Get-UICulture).TwoLetterISOLanguageName -eq 'es'
function T([string]$en, [string]$sp) { if ($es) { $sp } else { $en } }
function Say([string]$msg, [string]$color = 'Gray') { Write-Host $msg -ForegroundColor $color }
function Finish([int]$code) {
	if (-not $env:CACHETEDAD_NOPAUSE) { Say ''; Say (T 'Press Enter to close.' 'Pulsa Enter para cerrar.'); [void](Read-Host) }
	exit $code
}
function TocVersion([string]$toc) {
	if (-not (Test-Path -LiteralPath $toc)) { return $null }
	foreach ($line in [IO.File]::ReadAllLines($toc)) {
		if ($line -match '^##\s*Version:\s*(\S+)') { return $Matches[1] }
	}
	return $null
}
function AsVersion([string]$v) {
	$parsed = $null
	if ($v -and [version]::TryParse(($v -replace '^v', ''), [ref]$parsed)) { return $parsed }
	return $null
}

# An AddOns folder from a WoW root, a _forever_ folder or the AddOns folder itself.
function AddOnsFrom([string]$path) {
	if (-not $path -or -not (Test-Path -LiteralPath $path)) { return $null }
	$path = (Resolve-Path -LiteralPath $path).Path.TrimEnd('\')
	if ((Split-Path -Leaf $path) -ieq 'AddOns') { return $path }
	foreach ($forever in @((Join-Path $path '_forever_'), $path)) {
		if ((Split-Path -Leaf $forever) -ieq '_forever_' -and (Test-Path -LiteralPath $forever)) {
			$addons = Join-Path $forever 'Interface\AddOns'
			if (-not (Test-Path -LiteralPath $addons)) { New-Item -ItemType Directory -Path $addons | Out-Null }
			return $addons
		}
	}
	return $null
}

function FindAddOns {
	$roots = New-Object System.Collections.Generic.List[string]
	# Blizzard's registry keys: InstallPath points at a flavor folder (_retail_, _classic_...)
	foreach ($base in @('HKLM:\SOFTWARE\WOW6432Node\Blizzard Entertainment', 'HKLM:\SOFTWARE\Blizzard Entertainment',
			'HKCU:\SOFTWARE\Blizzard Entertainment')) {
		if (Test-Path $base) {
			foreach ($key in Get-ChildItem $base -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -like 'World of Warcraft*' }) {
				$p = Get-ItemProperty $key.PSPath -ErrorAction SilentlyContinue
				foreach ($v in @($p.InstallPath, $p.GamePath)) {
					if ($v) {
						$dir = $v.TrimEnd('\')
						if ((Split-Path -Leaf $dir) -like '_*_') { $dir = Split-Path -Parent $dir }
						$roots.Add($dir)
					}
				}
			}
		}
	}
	foreach ($base in @('HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall', 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall')) {
		if (Test-Path $base) {
			foreach ($key in Get-ChildItem $base -ErrorAction SilentlyContinue | Where-Object { $_.PSChildName -like 'World of Warcraft*' }) {
				$loc = (Get-ItemProperty $key.PSPath -ErrorAction SilentlyContinue).InstallLocation
				if ($loc) { $roots.Add($loc.TrimEnd('\')) }
			}
		}
	}
	# Usual install folders on every drive
	foreach ($drive in Get-PSDrive -PSProvider FileSystem -ErrorAction SilentlyContinue) {
		foreach ($rel in @('Program Files (x86)\World of Warcraft', 'Program Files\World of Warcraft', 'World of Warcraft',
				'Games\World of Warcraft', 'Juegos\World of Warcraft', 'Blizzard\World of Warcraft')) {
			$roots.Add((Join-Path $drive.Root $rel))
		}
	}
	foreach ($root in $roots) {
		if (Test-Path -LiteralPath (Join-Path $root '_forever_')) { return AddOnsFrom $root }
	}
	# Not found: let the person pick the folder
	Say (T 'Could not find World of Warcraft Forever. Choose its folder (World of Warcraft, _forever_ or AddOns).' `
		'No encontre World of Warcraft Forever. Elige su carpeta (World of Warcraft, _forever_ o AddOns).') 'Yellow'
	Add-Type -AssemblyName System.Windows.Forms
	$dialog = New-Object System.Windows.Forms.FolderBrowserDialog
	$dialog.Description = T 'Choose the World of Warcraft folder (or _forever_, or Interface\AddOns)' `
		'Elige la carpeta de World of Warcraft (o _forever_, o Interface\AddOns)'
	if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return $null }
	return AddOnsFrom $dialog.SelectedPath
}

# Every entry under one top-level Cachetedad/ folder, with the .toc, and no path tricks.
function CheckZip([string]$zip) {
	Add-Type -AssemblyName System.IO.Compression.FileSystem
	$z = [IO.Compression.ZipFile]::OpenRead($zip)
	try {
		$hasToc = $false
		foreach ($e in $z.Entries) {
			$name = $e.FullName -replace '\\', '/'
			if (-not $name.StartsWith('Cachetedad/') -or $name.Contains('..') -or $name.Contains(':')) { return $false }
			if ($name -eq 'Cachetedad/Cachetedad.toc') { $hasToc = $true }
		}
		return $hasToc
	} finally { $z.Dispose() }
}

$work = $null
$target = $null
$backup = $null
$cleared = $false
try {
	Say 'Cachetedad' 'Cyan'
	$selfDir = Split-Path -Parent $env:CACHETEDAD_SELF
	if ($env:CACHETEDAD_ADDONS) { $addons = AddOnsFrom $env:CACHETEDAD_ADDONS }
	elseif ((Test-Path -LiteralPath (Join-Path $selfDir 'Cachetedad.toc')) -and (Split-Path -Leaf $selfDir) -ieq 'Cachetedad' `
		-and (Split-Path -Leaf (Split-Path -Parent $selfDir)) -ieq 'AddOns') { $addons = Split-Path -Parent $selfDir }
	elseif ((Split-Path -Leaf $selfDir) -ieq 'AddOns') { $addons = $selfDir }
	else { $addons = FindAddOns }
	if (-not $addons) {
		Say (T 'No AddOns folder chosen. Nothing was changed.' 'No se eligio la carpeta AddOns. No se cambio nada.') 'Yellow'
		Finish 1
	}
	$target = Join-Path $addons 'Cachetedad'
	if ((Split-Path -Leaf $target) -cne 'Cachetedad') { throw 'unexpected target folder' }
	Say ((T 'Addon folder: {0}' 'Carpeta del addon: {0}') -f $target)

	$installed = TocVersion (Join-Path $target 'Cachetedad.toc')
	$work = Join-Path ([IO.Path]::GetTempPath()) ('cachetedad-' + [guid]::NewGuid().ToString('N'))
	New-Item -ItemType Directory -Path $work | Out-Null
	$zip = Join-Path $work 'Cachetedad.zip'

	if ($env:CACHETEDAD_TEST_ZIP) {
		Copy-Item -LiteralPath $env:CACHETEDAD_TEST_ZIP -Destination $zip
		$latest = $env:CACHETEDAD_TEST_LATEST
	} else {
		[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
		$release = Invoke-RestMethod -UseBasicParsing -Uri "https://api.github.com/repos/$Repo/releases/latest" -Headers @{ 'User-Agent' = 'Cachetedad-updater' }
		$latest = if ($env:CACHETEDAD_TEST_LATEST) { $env:CACHETEDAD_TEST_LATEST } else { [string]$release.tag_name }
		$asset = $release.assets | Where-Object { $_.name -like 'Cachetedad-*.zip' } | Select-Object -First 1
		$url = if ($asset) { [string]$asset.browser_download_url } else { '' }
		if (-not $url.StartsWith($DownloadPrefix)) { throw 'release zip not found' }
		if ($installed -and (AsVersion $installed) -and (AsVersion $latest) -and (AsVersion $installed) -ge (AsVersion $latest)) {
			Say ((T 'Cachetedad {0} is already up to date. Nothing to do.' 'Cachetedad {0} ya esta actualizado. No hay nada que hacer.') -f $installed) 'Green'
			Finish 0
		}
		Say ((T 'Downloading Cachetedad {0}...' 'Descargando Cachetedad {0}...') -f $latest)
		Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $zip -Headers @{ 'User-Agent' = 'Cachetedad-updater' }
	}
	if ($env:CACHETEDAD_TEST_ZIP -and $installed -and (AsVersion $installed) -and (AsVersion $latest) -and (AsVersion $installed) -ge (AsVersion $latest)) {
		Say ((T 'Cachetedad {0} is already up to date. Nothing to do.' 'Cachetedad {0} ya esta actualizado. No hay nada que hacer.') -f $installed) 'Green'
		Finish 0
	}
	if (-not (CheckZip $zip)) { throw (T 'the downloaded file is not a Cachetedad release' 'el archivo descargado no es una version de Cachetedad') }
	$unpacked = Join-Path $work 'new'
	[IO.Compression.ZipFile]::ExtractToDirectory($zip, $unpacked)
	$newDir = Join-Path $unpacked 'Cachetedad'
	$newVersion = TocVersion (Join-Path $newDir 'Cachetedad.toc')
	if (-not $newVersion) { throw (T 'the release has no version' 'la version descargada no tiene numero de version') }

	# Keep the current version, then replace the folder's contents
	if (Test-Path -LiteralPath $target) {
		$backup = Join-Path $env:LOCALAPPDATA 'Cachetedad\backup'
		if (Test-Path -LiteralPath $backup) { Remove-Item -LiteralPath $backup -Recurse -Force }
		New-Item -ItemType Directory -Path $backup | Out-Null
		Copy-Item -Path (Join-Path $target '*') -Destination $backup -Recurse -Force
		$cleared = $true
		Get-ChildItem -LiteralPath $target -Force | Remove-Item -Recurse -Force
	} else {
		New-Item -ItemType Directory -Path $target | Out-Null
		$cleared = $true
	}
	if ($env:CACHETEDAD_TEST_FAIL) { throw 'test failure after removing the old files' }
	Copy-Item -Path (Join-Path $newDir '*') -Destination $target -Recurse -Force
	if (-not (TocVersion (Join-Path $target 'Cachetedad.toc'))) { throw 'copy incomplete' }
	$cleared = $false
	if ($installed) {
		Say ((T 'Cachetedad updated from {0} to {1}.' 'Cachetedad actualizado de {0} a {1}.') -f $installed, $newVersion) 'Green'
	} else {
		Say ((T 'Cachetedad {0} installed.' 'Cachetedad {0} instalado.') -f $newVersion) 'Green'
	}
	Say (T 'In game, type /reload (or log in) to load it.' 'En el juego, escribe /reload (o entra al juego) para cargarlo.') 'Green'
	Finish 0
} catch {
	Say ((T 'Error: {0}' 'Error: {0}') -f $_.Exception.Message) 'Red'
	if ($cleared -and $target) {
		try {
			if (Test-Path -LiteralPath $target) { Get-ChildItem -LiteralPath $target -Force | Remove-Item -Recurse -Force }
			if ($backup -and (Test-Path -LiteralPath $backup)) {
				Copy-Item -Path (Join-Path $backup '*') -Destination $target -Recurse -Force
				Say (T 'The previous version was restored.' 'Se restauro la version anterior.') 'Yellow'
			} else {
				Remove-Item -LiteralPath $target -Recurse -Force
			}
		} catch {
			Say ((T 'Could not restore the previous version. A copy is in {0}' 'No se pudo restaurar la version anterior. Hay una copia en {0}') -f $backup) 'Red'
		}
	} else {
		Say (T 'Nothing was changed.' 'No se cambio nada.') 'Yellow'
	}
	Finish 1
} finally {
	if ($work -and (Test-Path -LiteralPath $work)) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
}
