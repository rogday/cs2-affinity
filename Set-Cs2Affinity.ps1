# Run by the "CS2 Affinity" task after the delay, as you (not elevated), with the installer's mask.
# Sets the affinity once and exits; only needs PROCESS_SET_INFORMATION on cs2, like Task Manager.
param([Parameter(Mandatory)][Int64]$Mask)

$log = Join-Path $PSScriptRoot 'cs2-affinity.log'
function Write-Log([string]$m) { "$(Get-Date -Format s)  $m" | Add-Content -Path $log -Encoding UTF8 }

$procs = @(Get-Process cs2 -ErrorAction SilentlyContinue)
if (-not $procs) { Write-Log 'cs2 not running (closed during the delay?)'; exit }

foreach ($p in $procs) {
    try {
        $p.ProcessorAffinity = [IntPtr]$Mask
        Write-Log ('PID {0}: affinity set to 0x{1:X}' -f $p.Id, $Mask)
    } catch {
        Write-Log ('PID {0}: FAILED - {1}' -f $p.Id, $_.Exception.Message)
    }
}
