#Requires -RunAsAdministrator
# Removes the task and installed files. Turns process-creation auditing back off only if
# the installer was the one that turned it on (it leaves a marker file when it does).

$TaskName   = 'CS2 Affinity'
$InstallDir = Join-Path $env:LOCALAPPDATA 'CS2Affinity'
$AuditGuid  = '{0CCE922B-69AE-11D9-BED3-505054503030}'   # "Process Creation"

$weEnabledAudit = Test-Path -LiteralPath (Join-Path $InstallDir 'audit-enabled-by-installer')

Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false -ErrorAction SilentlyContinue
Remove-Item -Recurse -Force -LiteralPath $InstallDir -ErrorAction SilentlyContinue

if ($weEnabledAudit) {
    auditpol /set /subcategory:$AuditGuid /success:disable | Out-Null
    Write-Host 'Process-creation auditing turned back off.'
} else {
    Write-Host 'Process-creation auditing left as it was before install.'
}
Write-Host 'Uninstalled.'
