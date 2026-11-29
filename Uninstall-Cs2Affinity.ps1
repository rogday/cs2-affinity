#Requires -RunAsAdministrator
# Removes the task and installed files. Turns process-creation auditing back off unless -KeepAudit is passed.
param([switch]$KeepAudit)

$TaskName   = 'CS2 Affinity'
$InstallDir = Join-Path $env:LOCALAPPDATA 'CS2Affinity'
$AuditGuid  = '{0CCE922B-69AE-11D9-BED3-505054503030}'   # "Process Creation"

Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
Remove-Item -Recurse -Force -LiteralPath $InstallDir -ErrorAction SilentlyContinue

if (-not $KeepAudit) {
    auditpol /set /subcategory:$AuditGuid /success:disable | Out-Null
}
Write-Host 'Uninstalled.'
