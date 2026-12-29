param([string]$Exe, [string]$Out, [string]$More = '')
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System; using System.Text; using System.Runtime.InteropServices;
public static class U {
  public delegate bool P(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] public static extern bool EnumWindows(P p, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint id);
  [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out R r);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint f);
  [DllImport("user32.dll")] public static extern IntPtr GetDlgItem(IntPtr h, int id);
  [DllImport("user32.dll")] public static extern IntPtr PostMessage(IntPtr h, uint m, IntPtr w, IntPtr l);
  [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr c);
  public struct R { public int l, t, r, b; }
  public static IntPtr Of(uint pid) { IntPtr f = IntPtr.Zero; EnumWindows((h, l) => { uint i; GetWindowThreadProcessId(h, out i); if (i == pid && IsWindowVisible(h)) { f = h; return false; } return true; }, IntPtr.Zero); return f; }
}
"@
[void][U]::SetThreadDpiAwarenessContext([IntPtr](-4))
function Save-Window($h, $name) {
  $r = New-Object U+R; [void][U]::GetWindowRect($h, [ref]$r)
  $b = New-Object System.Drawing.Bitmap ($r.r - $r.l), ($r.b - $r.t)
  $g = [System.Drawing.Graphics]::FromImage($b); $dc = $g.GetHdc()
  [void][U]::PrintWindow($h, $dc, 2); $g.ReleaseHdc($dc); $g.Dispose()
  $b.Save("$Out\$name.png"); "$name $($b.Width)x$($b.Height)"
}
$p = if ($More) { Start-Process $Exe -ArgumentList $More -PassThru } else { Start-Process $Exe -PassThru }
$h = [IntPtr]::Zero
foreach ($i in 1..60) { Start-Sleep -Milliseconds 100; $h = [U]::Of($p.Id); if ($h -ne [IntPtr]::Zero) { break } }
if ($h -eq [IntPtr]::Zero) { "no window; exited: $($p.HasExited)"; if (-not $p.HasExited) { $p.Kill() }; exit 1 }
Start-Sleep -Milliseconds 600
$tag = $More.Trim('/').Split('=')[0]
Save-Window $h "ready_$tag"
[void][U]::PostMessage([U]::GetDlgItem($h, 1), 0xF5, [IntPtr]::Zero, [IntPtr]::Zero)
Start-Sleep -Milliseconds 1200
Save-Window $h "atwork_$tag"
Start-Sleep -Milliseconds 2600
Save-Window $h "done_$tag"
[void][U]::PostMessage($h, 0x10, [IntPtr]::Zero, [IntPtr]::Zero)
if (-not $p.WaitForExit(3000)) { $p.Kill(); 'had to be stopped' }
