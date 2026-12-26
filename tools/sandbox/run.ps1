# Runs inside Windows Sandbox (M14 step 16, criterion 12), started by
# check.ps1: reflux's NSIS installer on a machine that has never had reflux,
# with no network. It installs silently; solves the reference flowsheet with
# the installed service on the installed data root; starts the installed
# application, opens the flowsheet by its Open dialog and solves it with F5;
# writes what it found and a picture of the screen to the shared folder; and
# shuts the Sandbox down.
$ErrorActionPreference = 'Continue'
$share = 'C:\share'
$log = Join-Path $share 'result.txt'
function Say($text) { Add-Content -Path $log -Value $text }
function WebView2 {
  $k = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\EdgeUpdate\Clients\{F3017226-FE2A-4295-8BDF-00C3A9A7E4C5}'
  $v = (Get-ItemProperty $k -ErrorAction SilentlyContinue).pv
  if ($v) { $v } else { 'none' }
}
Set-Content -Path $log -Value "started $(Get-Date -Format o)"
Say (& (Join-Path $share 'allow.ps1'))

$setup = Get-ChildItem (Join-Path $share 'installer\*-setup.exe') | Select-Object -First 1
Say "installer: $($setup.Name), $($setup.Length) bytes"
Say "WebView2 registered: $(WebView2)"
$dir = Join-Path $env:LOCALAPPDATA 'reflux'
Say "reflux before the install: $(Test-Path $dir)"
$p = Start-Process $setup.FullName -ArgumentList '/S' -Wait -PassThru
Say "installer exit: $($p.ExitCode)"
foreach ($f in 'reflux-app.exe', 'reflux.exe', 'data\components', 'data\parameters', 'data\vendor\chemsep') {
  Say "installed $f`: $(Test-Path (Join-Path $dir $f))"
}
Say "files under data: $((Get-ChildItem (Join-Path $dir 'data') -Recurse -File).Count)"

# The installed service, on the installed data root.
$env:REFLUX_DATA = Join-Path $dir 'data'
& (Join-Path $dir 'reflux.exe') solve (Join-Path $share 'reference.toml') --json (Join-Path $share 'reference.json') |
  Select-Object -First 4 | ForEach-Object { Say "solve: $_" }
Say "solve exit: $LASTEXITCODE"
Remove-Item Env:REFLUX_DATA

# The Sandbox registers WebView2 but has no runtime it can load (Tauri's
# message: "Could not find the WebView2 Runtime"), so the installer's
# bootstrapper, seeing it registered, adds none. The host's runtime, mapped
# read-only by check.ps1, stands in as a fixed-version runtime: no download.
$env:WEBVIEW2_BROWSER_EXECUTABLE_FOLDER = 'C:\webview2'
Say "WebView2 lent from the host: $(Test-Path 'C:\webview2\msedgewebview2.exe')"
$app = Start-Process (Join-Path $dir 'reflux-app.exe') -PassThru
Start-Sleep -Seconds 20
$app.Refresh()
Say "application running: $(-not $app.HasExited), window: '$($app.MainWindowTitle)'"
foreach ($q in Get-CimInstance Win32_Process | Where-Object { $_.Name -like 'reflux*' }) {
  Say "process $($q.ProcessId) (parent $($q.ParentProcessId)): $($q.CommandLine)"
}

# The flowsheet opened by the Open dialog (Ctrl+O), its path pasted into the
# file name, which has the focus (typed keys race the dialog's autocomplete;
# the Sandbox's clipboard isn't the host's), then solved with F5.
$shell = New-Object -ComObject WScript.Shell
$null = $shell.AppActivate($app.Id)
Start-Sleep -Seconds 1
$shell.SendKeys('^o')
Start-Sleep -Seconds 4
Set-Clipboard -Value (Join-Path $share 'reference.toml')
$shell.SendKeys('^v')
Start-Sleep -Seconds 1
$shell.SendKeys('~')
Start-Sleep -Seconds 10
$null = $shell.AppActivate($app.Id)
$shell.SendKeys('{F5}')
Start-Sleep -Seconds 10

# What the window says of the solve, by UI Automation.
Add-Type -AssemblyName UIAutomationClient, UIAutomationTypes
$A = [System.Windows.Automation.AutomationElement]
$mine = New-Object System.Windows.Automation.PropertyCondition($A::ProcessIdProperty, $app.Id)
foreach ($w in $A::RootElement.FindAll([System.Windows.Automation.TreeScope]::Children, $mine)) {
  if (-not $w.Current.Name) { continue }
  Say "window: '$($w.Current.Name)'"
  foreach ($e in $w.FindAll([System.Windows.Automation.TreeScope]::Descendants, [System.Windows.Automation.Condition]::TrueCondition)) {
    $n = $e.Current.Name
    if ($e.Current.ControlType -eq [System.Windows.Automation.ControlType]::Text -and $n -match '^Solved in|^balance|^Failed|^Not solved') { Say "  status: $n" }
    if ($e.Current.ControlType -eq [System.Windows.Automation.ControlType]::TabItem -and $n -match '^Messages') { Say "  $n" }
  }
}

# The screen, to see it.
Add-Type -AssemblyName System.Windows.Forms, System.Drawing
$b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
$bmp = New-Object System.Drawing.Bitmap $b.Width, $b.Height
[System.Drawing.Graphics]::FromImage($bmp).CopyFromScreen($b.Location, [System.Drawing.Point]::Empty, $b.Size)
$bmp.Save((Join-Path $share 'screen.png'), [System.Drawing.Imaging.ImageFormat]::Png)
Say "done $(Get-Date -Format o)"
Start-Sleep -Seconds 2
Stop-Computer -Force
