# M14's criterion 13: DWSIM's application starting, and opening the reference
# flowsheet (tools/gen_m14_dwsim.py), timed by its windows
# (testdata/m14_dwsim_app.json). Windows only.
#
# Logs DWSIM's windows as they change: visible top-level windows and the main
# window's visible children with a title, read by InternalGetWindowText (which
# sends no message, so a busy UI thread can't block the poll; UI Automation
# was held up to 55 s), and whether the main window answers a message within
# 50 ms. -Start starts DWSIM (with -File, opening it); otherwise it watches
# the running DWSIM, from its "ready" line: press Open in DWSIM's dialog
# after it, and an open runs from the dialog's going. Stops when nothing has
# changed for $QuietMs once -Until's text is in a title and the window
# answers, or after $Seconds. Solves are timed by DWSIM's own Messages panel.
#
#   pwsh tools/watch_dwsim.ps1 -Start -File C:\path\reference.dwxmz -Until reference
#   pwsh tools/watch_dwsim.ps1 -Until "reference (C:"
param([switch]$Start, [string]$File = "", [string]$Until = "DWSIM", [int]$Seconds = 120, [int]$QuietMs = 4000)

Add-Type @"
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class W {
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc f, IntPtr l);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr p, EnumProc f, IntPtr l);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int InternalGetWindowText(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern IntPtr SendMessageTimeout(IntPtr h, uint msg, IntPtr w, IntPtr l, uint flags, uint ms, out IntPtr r);
    public static string Text(IntPtr h) { var s = new StringBuilder(512); InternalGetWindowText(h, s, 512); return s.ToString(); }
    public static List<IntPtr> Tops(uint pid) {
        var o = new List<IntPtr>();
        EnumWindows((h, l) => { uint p; GetWindowThreadProcessId(h, out p); if (p == pid && IsWindowVisible(h)) o.Add(h); return true; }, IntPtr.Zero);
        return o;
    }
    public static List<string> Kids(IntPtr top) {
        var o = new List<string>();
        EnumChildWindows(top, (h, l) => { if (IsWindowVisible(h)) { var t = Text(h); if (t.Length > 0 && t.Length < 200) o.Add(t); } return true; }, IntPtr.Zero);
        return o;
    }
    public static bool Answers(IntPtr h) { IntPtr r; return SendMessageTimeout(h, 0, IntPtr.Zero, IntPtr.Zero, 2, 50, out r) != IntPtr.Zero; }
}
"@

"ready"
$exe = Join-Path $env:LOCALAPPDATA "DWSIM\DWSIM.exe"
$sw = [Diagnostics.Stopwatch]::StartNew()
if ($Start) {
    if ($File) { $p = Start-Process -FilePath $exe -ArgumentList "`"$File`"" -WorkingDirectory (Split-Path $exe) -PassThru }
    else { $p = Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) -PassThru }
} else {
    $p = Get-Process -Name DWSIM | Select-Object -First 1
}
$procId = [uint32]$p.Id
$last = ""; $lastChange = 0; $prev = 0; $gap = 0; $done = $false
while ($sw.ElapsedMilliseconds -lt $Seconds * 1000) {
    $parts = @()
    $ok = $true
    $seen = $false
    foreach ($h in [W]::Tops($procId)) {
        $t = [W]::Text($h)
        $parts += "top:'" + $t + "'"
        if ($t -like "DWSIM*") {
            $answers = [W]::Answers($h)
            if (-not $answers) { $ok = $false }
            $parts += "answers:" + $answers
            foreach ($k in [W]::Kids($h)) { if ($k -like "*$Until*") { $seen = $true }; if ($k -like "*reference*" -or $k -like "*Open*") { $parts += "in:'" + $k + "'" } }
            if ($t -like "*$Until*") { $seen = $true }
        }
    }
    $now = $parts -join " "
    $ms = $sw.ElapsedMilliseconds
    if ($prev -gt 0) { $gap = [math]::Max($gap, $ms - $prev) }
    $prev = $ms
    if ($now -ne $last) { "{0,8:N0} ms  {1}" -f $ms, $now; $last = $now; $lastChange = $ms }
    if ($seen -and $ok -and $ms - $lastChange -gt $QuietMs) { break }
    Start-Sleep -Milliseconds 10
}
"pid $procId, worst gap between polls $gap ms"
