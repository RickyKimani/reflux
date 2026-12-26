# reflux's Windows downloads on a clean machine (M15's criteria 8 and 9): Windows
# Sandbox, with no network, runs tools/downloads/try.ps1 on the command line's
# .zip and the wheel, and this prints what it found. Needs Windows Sandbox turned
# on, no other Sandbox running, and the two in dist/ (build.vsh, then pack.py).
#   pwsh tools/sandbox/downloads.ps1 -Python FOLDER -Wheels FOLDER [-Out FOLDER]
# The Sandbox has no Python and no network, so it's lent both read-only: a folder
# with a python.exe that needs no installing (uv's are such), and one with NumPy's
# wheel for it (`pip download numpy --only-binary :all: -d FOLDER`). Each must be
# where Windows itself sees it, or the Sandbox opens with an error: an app that
# keeps its own copy of AppData shows its programs folders that aren't there.
param(
  [Parameter(Mandatory)][string]$Python,
  [Parameter(Mandatory)][string]$Wheels,
  [string]$Out = ''
)
$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$Python = (Resolve-Path $Python).Path
$Wheels = (Resolve-Path $Wheels).Path
if (-not (Test-Path (Join-Path $Python 'python.exe'))) { throw "no python.exe in $Python" }
if (Get-Process vmmemWindowsSandbox -ErrorAction SilentlyContinue) { throw 'a Sandbox is running: close it first' }
if (-not $Out) { $Out = Join-Path ([IO.Path]::GetTempPath()) "reflux-sandbox-$(Get-Date -Format yyyyMMdd-HHmmss)" }
New-Item -ItemType Directory -Force (Join-Path $Out 'dist') | Out-Null
Copy-Item (Join-Path $repo 'dist\reflux-*-windows-x64.zip'), (Join-Path $repo 'dist\reflux_sim-*-win_amd64.whl') (Join-Path $Out 'dist')
Copy-Item (Join-Path $repo 'tools\downloads\try.ps1'), (Join-Path $repo 'tools\downloads\try.py'), (Join-Path $repo 'testdata\flowsheets\reference.toml'), (Join-Path $PSScriptRoot 'allow.ps1') $Out
@'
# What try.ps1 throws is said too, or the wait outside would run its 15 minutes.
$ok = $false
try {
  & {
    & C:\share\allow.ps1
    & C:\share\try.ps1 -Downloads C:\share\dist -Flowsheets C:\share -Python C:\python\python.exe -Wheels C:\wheels
  } *> C:\share\result.txt
  $ok = $true
} catch { Add-Content C:\share\result.txt "$_" }
Add-Content C:\share\result.txt "done: $ok"
Start-Sleep -Seconds 2
Stop-Computer -Force
'@ | Set-Content -Path (Join-Path $Out 'run.ps1') -Encoding utf8

function Folder($from, $to, $readOnly) {
  "<MappedFolder><HostFolder>$from</HostFolder><SandboxFolder>$to</SandboxFolder><ReadOnly>$readOnly</ReadOnly></MappedFolder>"
}
$wsb = Join-Path $Out 'reflux.wsb'
@"
<Configuration>
  <Networking>Disable</Networking>
  <vGPU>Disable</vGPU>
  <ClipboardRedirection>Disable</ClipboardRedirection>
  <MappedFolders>
    $(Folder $Out 'C:\share' 'false')
    $(Folder $Python 'C:\python' 'true')
    $(Folder $Wheels 'C:\wheels' 'true')
  </MappedFolders>
  <LogonCommand>
    <Command>powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\share\run.ps1</Command>
  </LogonCommand>
</Configuration>
"@ | Set-Content -Path $wsb -Encoding utf8

Write-Host "Sandbox on dist/, shared folder $Out"
Start-Process "$env:SystemRoot\System32\WindowsSandbox.exe" -ArgumentList "`"$wsb`""
$result = Join-Path $Out 'result.txt'
$end = (Get-Date).AddMinutes(15)
while (-not ((Test-Path $result) -and (Select-String -Path $result -Pattern '^done' -Quiet))) {
  if ((Get-Date) -gt $end) { throw "no result after 15 minutes: $result" }
  Start-Sleep -Seconds 5
}
Get-Content $result
if (-not (Select-String -Path $result -Pattern '^done: True' -Quiet)) { Write-Host 'FAILED'; exit 1 }
Write-Host 'the command line and the wheel both work on a clean machine'
