#Requires -RunAsAdministrator
<#
  One-time setup, run as admin. See README.md.

    powershell -ExecutionPolicy Bypass -File .\Install-Cs2Affinity.ps1
    powershell -ExecutionPolicy Bypass -File .\Install-Cs2Affinity.ps1 -Smt off -DisableCores 0 -DelaySeconds 60

    -Smt          on (default)  = both threads of every core;  off = one thread per core
    -DisableCores 0,1 (default) = logical CPUs left to the OS (comma list, or none)
    -Mask         0x...         = use this exact mask instead
    -Cs2Path      "...\cs2.exe" = if it is not in a Steam library
#>
param(
    [ValidateSet('on', 'off')][string]$Smt = 'on',
    [ValidatePattern('^(none|\d+(,\d+)*)$')][string]$DisableCores = '0,1',
    [int]$DelaySeconds = 120,
    [string]$Cs2Path,
    [Int64]$Mask = 0
)
$ErrorActionPreference = 'Stop'
$TaskName   = 'CS2 Affinity'
$InstallDir = Join-Path $env:LOCALAPPDATA 'CS2Affinity'
$Worker     = Join-Path $InstallDir 'Set-Cs2Affinity.ps1'
$AuditGuid  = '{0CCE922B-69AE-11D9-BED3-505054503030}'   # "Process Creation", on any Windows language

# --- 1. Affinity mask ---------------------------------------------------------------------------
$cpu     = Get-CimInstance Win32_Processor
$cores   = ($cpu | Measure-Object NumberOfCores -Sum).Sum
$threads = ($cpu | Measure-Object NumberOfLogicalProcessors -Sum).Sum
Write-Host "CPU     : $cores cores / $threads threads"

if ($Mask -eq 0) {
    if ($threads -gt 64) { throw 'More than 64 threads - pass -Mask yourself.' }
    $disabled = if ($DisableCores -eq 'none') { @() } else { [int[]]($DisableCores -split ',') }
    foreach ($c in $disabled) { if ($c -ge $threads) { throw "No logical CPU $c (CPUs are 0-$($threads - 1))." } }

    # Windows numbers logical CPUs core by core: an SMT core gets two adjacent numbers (CPU 0,1 = core 0).
    # SMT cores come first (Intel hybrid: P-cores), single-thread cores (E-cores) after them.
    $smtCores = $threads - $cores
    $cpuIndex = 0
    for ($core = 0; $core -lt $cores; $core++) {
        $threadCount = if ($core -lt $smtCores) { 2 } else { 1 }
        for ($thread = 0; $thread -lt $threadCount; $thread++) {
            $skip = ($disabled -contains $cpuIndex) -or ($thread -eq 1 -and $Smt -eq 'off')
            if (-not $skip) { $Mask = $Mask -bor (1L -shl $cpuIndex) }
            $cpuIndex++
        }
    }
}
if ($Mask -eq 0) { throw 'Mask is empty.' }
$cpuList = (0..63 | Where-Object { $Mask -band (1L -shl $_) }) -join ','
Write-Host ('Mask    : 0x{0:X}  (logical CPUs {1})' -f $Mask, $cpuList)

# --- 2. cs2.exe path: Steam libraries, then a running CS2 ---------------------------------------
if (-not $Cs2Path) {
    $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
    if (-not $steam) { $steam = "${env:ProgramFiles(x86)}\Steam" }
    $extra = (Select-String -LiteralPath "$steam\steamapps\libraryfolders.vdf" -Pattern '"path"\s+"(.+)"' -ErrorAction SilentlyContinue).Matches
    $libraries = @($steam) + @($extra | ForEach-Object { $_.Groups[1].Value.Replace('\\', '\') })
    $Cs2Path = $libraries |
        ForEach-Object { "$_\steamapps\common\Counter-Strike Global Offensive\game\bin\win64\cs2.exe" } |
        Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
}
if (-not $Cs2Path) { $Cs2Path = (Get-Process cs2 -ErrorAction SilentlyContinue | Select-Object -First 1).Path }
if (-not $Cs2Path -or -not (Test-Path -LiteralPath $Cs2Path)) {
    throw "cs2.exe not found ($Cs2Path). Start CS2 and rerun, or pass -Cs2Path."
}
$Cs2Path = [IO.Path]::GetFullPath($Cs2Path)   # normalizes slashes; the event filter ignores letter case
Write-Host "cs2.exe : $Cs2Path"

# --- 3. Copy the worker script ------------------------------------------------------------------
New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
Copy-Item -Force -LiteralPath "$PSScriptRoot\Set-Cs2Affinity.ps1" -Destination $Worker

# --- 4. Process-creation auditing (Security event 4688) -----------------------------------------
# Enable only if off, and leave a marker so the uninstaller reverts only our own change.
# auditpol /backup has a numeric "Setting Value" (bit 1 = success), unlike the localized /get output.
$backup = "$env:TEMP\cs2affinity-auditpol.csv"
auditpol /backup /file:$backup | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'auditpol /backup failed' }
$row = Import-Csv -LiteralPath $backup | Where-Object 'Subcategory GUID' -match $AuditGuid.Trim('{}')
Remove-Item -LiteralPath $backup

if ($row -and ([int]$row.'Setting Value' -band 1)) {
    Write-Host 'Audit   : already on'
} else {
    auditpol /set /subcategory:$AuditGuid /success:enable | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'auditpol /set failed' }
    New-Item -ItemType File -Force -Path "$InstallDir\audit-enabled-by-installer" | Out-Null
    Write-Host 'Audit   : turned on'
}

# --- 5. Register the task from the XML template -------------------------------------------------
$user  = [Security.Principal.WindowsIdentity]::GetCurrent().Name
$xpath = "*[System[EventID=4688]] and *[EventData[Data[@Name='NewProcessName']='$Cs2Path']]"

$xml  = [xml](Get-Content -Raw -LiteralPath "$PSScriptRoot\Cs2AffinityTask.xml")
$task = $xml.Task
$task.RegistrationInfo.Description       = 'Sets CS2 CPU affinity to 0x{0:X}, {1}s after cs2.exe starts.' -f $Mask, $DelaySeconds
$task.Triggers.EventTrigger.Subscription = "<QueryList><Query Id='0' Path='Security'><Select Path='Security'>$xpath</Select></Query></QueryList>"
$task.Triggers.EventTrigger.Delay        = "PT${DelaySeconds}S"
$task.Principals.Principal.UserId        = $user
$task.Actions.Exec.Arguments             = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$Worker`" -Mask $Mask"
Register-ScheduledTask -TaskName $TaskName -Xml $xml.OuterXml -Force | Out-Null

Write-Host "Installed as $user. Start CS2, wait ${DelaySeconds}s, then check $InstallDir\cs2-affinity.log"
