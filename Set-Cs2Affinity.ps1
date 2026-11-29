# Set-Cs2Affinity.ps1
# Started by the "CS2 Affinity" scheduled task (already delayed after cs2.exe launched),
# with the mask the installer calculated. Sets it once and exits. Runs as you, not elevated.
# Only access requested on cs2: PROCESS_SET_INFORMATION (same as Task Manager / Process Lasso).

param([Parameter(Mandatory)][Int64]$Mask)

$log = Join-Path $PSScriptRoot 'cs2-affinity.log'
function Write-Log([string]$m) { "$(Get-Date -Format s)  $m" | Add-Content -Path $log -Encoding UTF8 }

$procs = @(Get-Process -Name cs2 -ErrorAction SilentlyContinue)
if ($procs.Count -eq 0) { Write-Log 'cs2 not running (closed during the delay?)'; exit 0 }

foreach ($p in $procs) {
    try {
        $p.ProcessorAffinity = [IntPtr]$Mask
        Write-Log ('PID {0}: affinity set to 0x{1:X}' -f $p.Id, $Mask)
    } catch {
        Write-Log ('PID {0}: FAILED - {1}' -f $p.Id, $_.Exception.Message)
    }
}
