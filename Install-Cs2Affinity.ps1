#Requires -RunAsAdministrator
<#
  One-time setup. Run from an elevated PowerShell.
  cs2.exe is looked up in your Steam libraries, then in a running CS2;
  or pass it yourself with -Cs2Path "...\game\bin\win64\cs2.exe".

    powershell -ExecutionPolicy Bypass -File .\Install-Cs2Affinity.ps1
    powershell -ExecutionPolicy Bypass -File .\Install-Cs2Affinity.ps1 -Smt on -DisableCores 0 -DelaySeconds 60

  Options:
    -Smt          off (default) = one thread per core;  on = both threads of every core
    -DisableCores 0,1 (default) = logical CPUs left to the OS (comma list, or none);
                                  0,1 = both threads of physical core 0
    -Mask         0x...         = skip the options above and use this exact mask

  How it works:
    1. Detects cores/threads and builds the affinity mask from the toggles.
    2. Enables "Process Creation" auditing, so Windows logs Security event 4688 on every process start.
    3. Registers the task from Cs2AffinityTask.xml: triggered by 4688 for exactly this cs2.exe,
       after a delay it runs Set-Cs2Affinity.ps1 -Mask <mask> once, as you, non-elevated.
#>
param(
    [ValidateSet('on', 'off')][string]$Smt          = 'off',
    [ValidatePattern('^(none|\d+(,\d+)*)$')][string]$DisableCores = '0,1',
    [int]$DelaySeconds = 120,
    [string]$Cs2Path,
    [Int64]$Mask = 0
)
$ErrorActionPreference = 'Stop'
$TaskName   = 'CS2 Affinity'
$InstallDir = Join-Path $env:LOCALAPPDATA 'CS2Affinity'
$Worker     = Join-Path $InstallDir 'Set-Cs2Affinity.ps1'
$AuditGuid  = '{0CCE922B-69AE-11D9-BED3-505054503030}'   # "Process Creation", works on any Windows language

# --- 1. Affinity mask -------------------------------------------------------------------------
$cpu     = Get-CimInstance Win32_Processor
$cores   = ($cpu | Measure-Object NumberOfCores -Sum).Sum
$threads = ($cpu | Measure-Object NumberOfLogicalProcessors -Sum).Sum
Write-Host "CPU     : $cores cores / $threads threads"

if ($Mask -eq 0) {
    if ($threads -gt 64) { throw 'More than 64 threads (multiple processor groups) - pass -Mask yourself.' }

    $disabled = @($DisableCores -split ',' | Where-Object { $_ -ne 'none' } | ForEach-Object { [int]$_ })
    $disabled | Where-Object { $_ -ge $threads } | ForEach-Object { throw "No logical CPU $_ (CPUs are 0-$($threads - 1))." }

    # Windows numbers logical CPUs core by core; an SMT core gets two adjacent numbers (CPU 0,1 = core 0).
    # SMT cores come first (on Intel hybrid chips: P-cores), single-thread cores (E-cores) after them.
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
    Write-Host "Options : SMT $Smt, disabled logical CPUs $DisableCores"
}
if ($Mask -eq 0) { throw 'Mask is empty.' }
$cpuList = (0..63 | Where-Object { $Mask -band (1L -shl $_) }) -join ','
Write-Host ('Mask    : 0x{0:X}  (logical CPUs {1})' -f $Mask, $cpuList)

# --- 2. Exact cs2.exe path (the event filter matches the full path; letter case does not matter) --
if (-not $Cs2Path) {
    # Steam libraries: the main Steam folder, plus any listed in libraryfolders.vdf
    $steam = (Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue).SteamPath
    if (-not $steam) { $steam = "${env:ProgramFiles(x86)}\Steam" }
    $libraries = @($steam)
    $vdf = Join-Path $steam 'steamapps\libraryfolders.vdf'
    if (Test-Path -LiteralPath $vdf) {
        $libraries += [regex]::Matches((Get-Content -Raw -LiteralPath $vdf), '"path"\s+"([^"]+)"') |
            ForEach-Object { $_.Groups[1].Value -replace '\\\\', '\' }
    }
    $Cs2Path = $libraries |
        ForEach-Object { Join-Path $_ 'steamapps\common\Counter-Strike Global Offensive\game\bin\win64\cs2.exe' } |
        Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
}
if (-not $Cs2Path) {
    $Cs2Path = (Get-Process -Name cs2 -ErrorAction SilentlyContinue | Select-Object -First 1).Path
}
if (-not $Cs2Path) { throw 'cs2.exe not found. Start CS2 and rerun, or pass -Cs2Path "...\game\bin\win64\cs2.exe".' }
if (-not (Test-Path -LiteralPath $Cs2Path)) { throw "Not found: $Cs2Path" }
$Cs2Path = [IO.Path]::GetFullPath($Cs2Path)   # forward slashes from the registry -> backslashes
Write-Host "cs2.exe : $Cs2Path"

# --- 3. Copy the worker script ------------------------------------------------------------------
New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null
Copy-Item -Force -LiteralPath (Join-Path $PSScriptRoot 'Set-Cs2Affinity.ps1') -Destination $Worker

# --- 4. Process-creation auditing (Security event 4688) -----------------------------------------
# Turn it on only if it is off, and leave a marker so the uninstaller reverts only our own change.
# (auditpol /backup writes a numeric "Setting Value", so this works on any Windows language.)
$marker = Join-Path $InstallDir 'audit-enabled-by-installer'
$backup = Join-Path $env:TEMP 'cs2affinity-auditpol.csv'
auditpol /backup /file:$backup | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'auditpol /backup failed' }
$row = Import-Csv -LiteralPath $backup | Where-Object { $_.'Subcategory GUID'.Trim('{}') -eq $AuditGuid.Trim('{}') }
Remove-Item -LiteralPath $backup

if ($row -and ([int]$row.'Setting Value' -band 1)) {
    Write-Host 'Audit   : process-creation auditing was already on'
} else {
    auditpol /set /subcategory:$AuditGuid /success:enable | Out-Null
    if ($LASTEXITCODE -ne 0) { throw 'auditpol /set failed' }
    New-Item -ItemType File -Force -Path $marker | Out-Null
    Write-Host 'Audit   : process-creation auditing turned on'
}

# --- 5. Register the task from the XML template -------------------------------------------------
$user  = [System.Security.Principal.WindowsIdentity]::GetCurrent().Name
$xpath = "*[System[EventID=4688]] and *[EventData[Data[@Name='NewProcessName']='$Cs2Path']]"

$xml  = [xml](Get-Content -Raw -LiteralPath (Join-Path $PSScriptRoot 'Cs2AffinityTask.xml'))
$task = $xml.Task
$task.RegistrationInfo.Description   = 'Sets CS2 CPU affinity to 0x{0:X}, {1}s after cs2.exe starts.' -f $Mask, $DelaySeconds
$task.Triggers.EventTrigger.Subscription = "<QueryList><Query Id='0' Path='Security'><Select Path='Security'>$xpath</Select></Query></QueryList>"
$task.Triggers.EventTrigger.Delay    = "PT${DelaySeconds}S"
$task.Principals.Principal.UserId    = $user
$task.Actions.Exec.Arguments         = "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$Worker`" -Mask $Mask"

Register-ScheduledTask -TaskName $TaskName -Xml $xml.OuterXml -Force | Out-Null

Write-Host "Installed. Runs as $user (non-elevated), ${DelaySeconds}s after cs2.exe starts."
Write-Host "Restart CS2, wait for the delay, then check: $InstallDir\cs2-affinity.log"
