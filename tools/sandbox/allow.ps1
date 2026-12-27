# Turns Smart App Control off inside Windows Sandbox (M15's step 13). The Sandbox's
# Windows starts with it on, whatever the machine outside has, and it blocks every
# program without a signature: reflux's, and Python's. check.ps1 and downloads.ps1
# put this in the folder they share, and what they start inside calls it first.
# The Sandbox and the setting go when it closes. It refuses to run anywhere else:
# on a real machine that setting is its owner's.
if ($env:USERNAME -ne 'WDAGUtilityAccount') { throw 'allow.ps1 runs only inside Windows Sandbox' }
$policy = 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy'
function Mode { (Get-ItemProperty $policy -ErrorAction SilentlyContinue).VerifiedAndReputablePolicyState }
$before = Mode
Set-ItemProperty $policy -Name VerifiedAndReputablePolicyState -Value 0 -Type DWord
# -json, or it waits for a key.
$null = CiTool.exe --refresh -json
"Smart App Control in the Sandbox: $before, now $(Mode) (0 off, 1 on, 2 evaluation); refreshed: $LASTEXITCODE"
