# reflux's Windows installer on a clean machine (M14 step 16, criterion 12):
# Windows Sandbox, with no network, runs run.ps1 on the installer, and this
# prints what it found. Needs Windows Sandbox turned on, the installer built
# (`pnpm tauri build` in ui/), and no other Sandbox running. Usage, from the
# repository:
#   pwsh tools/sandbox/check.ps1 [-Installer PATH] [-Out FOLDER]
# The folder (by default a new one under the temporary folder) is shared with
# the Sandbox and keeps result.txt, reference.json and screen.png after.
param(
  [string]$Installer = '',
  [string]$Out = ''
)
$ErrorActionPreference = 'Stop'
$repo = Resolve-Path (Join-Path $PSScriptRoot '..\..')
if (-not $Installer) {
  $Installer = Get-ChildItem (Join-Path $repo 'ui\src-tauri\target\release\bundle\nsis\*-setup.exe') |
    Sort-Object LastWriteTime | Select-Object -Last 1 -ExpandProperty FullName
}
if (-not $Installer -or -not (Test-Path $Installer)) { throw 'no installer: build it with `pnpm tauri build` in ui/' }
if (Get-Process vmmemWindowsSandbox -ErrorAction SilentlyContinue) { throw 'a Sandbox is running: close it first' }
if (-not $Out) { $Out = Join-Path ([IO.Path]::GetTempPath()) "reflux-sandbox-$(Get-Date -Format yyyyMMdd-HHmmss)" }
New-Item -ItemType Directory -Force (Join-Path $Out 'installer') | Out-Null
Copy-Item $Installer (Join-Path $Out 'installer')
Copy-Item (Join-Path $PSScriptRoot 'run.ps1'), (Join-Path $PSScriptRoot 'allow.ps1') $Out
Copy-Item (Join-Path $repo 'testdata\flowsheets\reference.toml') $Out

# The host's WebView2 runtime, lent read-only: the Sandbox has none it can
# load (run.ps1 says why).
$webview = Get-ChildItem 'C:\Program Files (x86)\Microsoft\EdgeWebView\Application' -Directory |
  Where-Object { Test-Path (Join-Path $_.FullName 'msedgewebview2.exe') } |
  Sort-Object { [version]$_.Name } | Select-Object -Last 1 -ExpandProperty FullName
if (-not $webview) { throw "no WebView2 runtime on this machine to lend the Sandbox" }

$wsb = Join-Path $Out 'reflux.wsb'
@"
<Configuration>
  <Networking>Disable</Networking>
  <vGPU>Disable</vGPU>
  <ClipboardRedirection>Disable</ClipboardRedirection>
  <MappedFolders>
    <MappedFolder>
      <HostFolder>$Out</HostFolder>
      <SandboxFolder>C:\share</SandboxFolder>
      <ReadOnly>false</ReadOnly>
    </MappedFolder>
    <MappedFolder>
      <HostFolder>$webview</HostFolder>
      <SandboxFolder>C:\webview2</SandboxFolder>
      <ReadOnly>true</ReadOnly>
    </MappedFolder>
  </MappedFolders>
  <LogonCommand>
    <Command>powershell.exe -NoProfile -ExecutionPolicy Bypass -File C:\share\run.ps1</Command>
  </LogonCommand>
</Configuration>
"@ | Set-Content -Path $wsb -Encoding utf8

Write-Host "Sandbox on $(Split-Path $Installer -Leaf), shared folder $Out"
Start-Process "$env:SystemRoot\System32\WindowsSandbox.exe" -ArgumentList "`"$wsb`""
$result = Join-Path $Out 'result.txt'
$end = (Get-Date).AddMinutes(15)
while (-not ((Test-Path $result) -and (Select-String -Path $result -Pattern '^done' -Quiet))) {
  if ((Get-Date) -gt $end) { throw "no result after 15 minutes: $result" }
  Start-Sleep -Seconds 5
}
Get-Content $result
$text = Get-Content $result -Raw
$ok = $text -match 'reflux before the install: False' -and $text -match 'installer exit: 0' -and
  $text -notmatch 'installed [^:]+: False' -and $text -match 'solve exit: 0' -and
  $text -match 'application running: True' -and $text -match 'status: Solved in' -and $text -match 'Messages 0'
if ($ok) { Write-Host 'installed, solved by its service and by the application' } else { Write-Host 'FAILED'; exit 1 }
