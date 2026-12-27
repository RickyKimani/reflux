# try.ps1: the Windows downloads on a machine that has never had reflux (M15's
# criteria 8 and 9): no V, no compiler, no repository. It's try.sh for Windows.
#   pwsh tools/downloads/try.ps1 -Downloads DIST -Flowsheets testdata\flowsheets [-Python EXE] [-Wheels FOLDER]
# DIST holds the .zip and the wheel, and try.py is beside this script. pip fetches
# NumPy, or takes it from FOLDER where there's no network (tools/sandbox/). It
# runs under Windows' own PowerShell 5.1 too, and writes only into a new
# temporary folder.
param(
  [Parameter(Mandatory)][string]$Downloads,
  [Parameter(Mandatory)][string]$Flowsheets,
  [string]$Python = 'python',
  [string]$Wheels = ''
)
$ErrorActionPreference = 'Stop'
function Must($what) { if ($LASTEXITCODE -ne 0) { throw "$what (exit $LASTEXITCODE)" } }
$Downloads = (Resolve-Path $Downloads).Path
$reference = (Resolve-Path (Join-Path $Flowsheets 'reference.toml')).Path
$work = Join-Path ([IO.Path]::GetTempPath()) "reflux-try-$PID"
New-Item -ItemType Directory $work | Out-Null
Write-Output "Windows $([Environment]::OSVersion.Version)"
if (Get-Command v -ErrorAction SilentlyContinue) { throw 'this machine has V, so it shows nothing' }
foreach ($name in 'REFLUX_DATA', 'REFLUX_LIB', 'PYTHONPATH') { Remove-Item "Env:$name" -ErrorAction SilentlyContinue }

# The command line: unpacked, and run with no variable set.
Expand-Archive (Get-ChildItem (Join-Path $Downloads 'reflux-*-windows-x64.zip')).FullName $work
$folder = (Get-ChildItem $work -Directory -Filter 'reflux-*').FullName
Push-Location $folder
Copy-Item $reference .
$table = .\reflux.exe solve reference.toml --json (Join-Path $work 'reference.json')
Must 'the reference flowsheet'
$table | Select-Object -First 3
$n = 0
foreach ($f in Get-ChildItem examples\*.toml) {
  .\reflux.exe solve $f.FullName | Out-Null
  Must "$($f.Name) isn't solved"
  $n++
}
Write-Output "the command line solved the reference flowsheet and all $n examples"
Pop-Location
# Without its folder it says what it's missing.
$alone = Join-Path $work 'alone.exe'
Copy-Item (Join-Path $folder 'reflux.exe') $alone
$ErrorActionPreference = 'Continue'
$why = & $alone solve $reference 2>&1 | Out-String
$ErrorActionPreference = 'Stop'
if ($LASTEXITCODE -ne 1) { throw 'it solved with no data: the source tree is here, so this shows nothing' }
# PowerShell 5.1 wraps what a program says on stderr at the console's width.
if (($why -replace '\s+', ' ') -notmatch "data isn't") { throw "its refusal: $why" }

# The wheel, in an environment of its own.
& $Python -m venv (Join-Path $work 'venv')
Must 'the environment'
$its = Join-Path $work 'venv\Scripts\python.exe'
$from = if ($Wheels) { '--no-index', '--find-links', (Resolve-Path $Wheels).Path } else { @() }
& $its -m pip install --quiet --disable-pip-version-check --only-binary :all: @from (Get-ChildItem (Join-Path $Downloads 'reflux_sim-*-win_amd64.whl')).FullName
Must 'the wheel'
Set-Location $work
Copy-Item $reference .
& $its (Join-Path $PSScriptRoot 'try.py') reference.toml reference.json
Must 'try.py'
Set-Location $env:SystemRoot
Remove-Item -Recurse -Force $work
