# CS2 Affinity

Sets CS2's CPU affinity automatically every time the game starts, so you can keep it off
chosen cores (by default physical core 0) without Process Lasso or a tool running in the background.

Windows itself does the watching: a scheduled task fires when `cs2.exe` starts, waits a
configurable delay, sets the affinity once and exits.

## Files

| File | What it is |
|---|---|
| `Install-Cs2Affinity.ps1` | One-time setup (admin). Works out the mask, finds cs2.exe, registers the task. |
| `Set-Cs2Affinity.ps1` | The small script the task runs. Sets the mask on `cs2` and writes a log line. |
| `Cs2AffinityTask.xml` | The scheduled-task definition. Fields marked `SET BY INSTALLER` are filled in at install time; edit the rest freely. |
| `Uninstall-Cs2Affinity.ps1` | Removes everything (admin). |

## Install

Open PowerShell **as Administrator** in this folder and run:

```powershell
powershell -ExecutionPolicy Bypass -File .\Install-Cs2Affinity.ps1
```

The `-ExecutionPolicy Bypass` part is only there because Windows blocks `.ps1` files by default.
Alternatively, run `Set-ExecutionPolicy -Scope Process Bypass` once in that window and then
call `.\Install-Cs2Affinity.ps1` directly.

The installer prints what it detected and the mask it chose:

```
CPU     : 8 cores / 16 threads
Options : SMT off, disabled logical CPUs 0,1
Mask    : 0x5554  (logical CPUs 2,4,6,8,10,12,14)
cs2.exe : c:\program files (x86)\steam\steamapps\common\Counter-Strike Global Offensive\game\bin\win64\cs2.exe
Audit   : process-creation auditing turned on
Installed. Runs as PC\you (non-elevated), 120s after cs2.exe starts.
```

Start CS2, wait for the delay, then check `%LOCALAPPDATA%\CS2Affinity\cs2-affinity.log`:

```
2026-11-29T20:14:05  PID 12345: affinity set to 0x5554
```

To change settings, just run the installer again with new options; it replaces the existing task.

## Options

| Option | Default | Meaning |
|---|---|---|
| `-Smt on\|off` | `off` | `off`: CS2 gets one thread per core. `on`: both threads of every core. |
| `-DisableCores 0,1` | `0,1` | Logical CPUs CS2 must not use, comma-separated, or `none`. `0,1` is both threads of physical core 0. |
| `-DelaySeconds N` | `120` | How long after cs2.exe starts the affinity is set. |
| `-Cs2Path "..."` | auto | Full path to `cs2.exe`, if auto-detection picks the wrong one or finds none. |
| `-Mask 0x...` | auto | Use this exact mask and ignore `-Smt` / `-DisableCores`. |

Examples on an 8-core / 16-thread CPU (e.g. Ryzen 7 7800X3D):

| Command | Mask | CS2 runs on |
|---|---|---|
| *(defaults)* | `0x5554` | 2, 4, 6, 8, 10, 12, 14 |
| `-Smt on` | `0xFFFC` | 2–15 |
| `-DisableCores none` | `0x5555` | 0, 2, 4, 6, 8, 10, 12, 14 |
| `-Smt on -DisableCores 0,1,2,3` | `0xFFF0` | 4–15 |
| `-Mask 0xF0` | `0xF0` | 4–7 |

### How the mask is worked out

The installer reads the core and thread counts from WMI. Windows numbers logical CPUs core by
core, and a core with SMT/Hyper-Threading gets two adjacent numbers, so CPU 0 and 1 are physical
core 0, CPU 2 and 3 are core 1, and so on. On Intel hybrid chips the cores with Hyper-Threading
(P-cores) come first and single-thread E-cores after them; the installer accounts for that.

It takes every core's first thread (plus the second one if `-Smt on`), then removes the CPUs
listed in `-DisableCores`. CPUs with more than 64 threads are not handled automatically; use `-Mask`.

### Where cs2.exe is found

1. `-Cs2Path`, if given.
2. Your Steam libraries: the Steam folder from the registry (or `C:\Program Files (x86)\Steam`)
   plus any extra library folders listed in Steam's `libraryfolders.vdf`.
3. A running `cs2.exe`.

If CS2 moves to another drive, run the installer again.

## How it works

1. **Process-creation auditing** is turned on (`auditpol`), so Windows writes Security event 4688
   every time a program starts. If it was already on, it is left alone.
2. A **scheduled task** named `CS2 Affinity` is registered from `Cs2AffinityTask.xml`. Its trigger
   is event 4688 for exactly your `cs2.exe` path, with a built-in delay. Task Scheduler is part
   of Windows, so nothing of ours is resident or polling.
3. When it fires, the task runs `Set-Cs2Affinity.ps1 -Mask <mask>` once, **as you, not elevated**
   (S4U logon: no stored password, no window). The only access it asks for on CS2 is
   `PROCESS_SET_INFORMATION`, the same as Task Manager's "Set affinity".

Installed files live in `%LOCALAPPDATA%\CS2Affinity` (the worker script and its log).

## Uninstall

From an Administrator PowerShell:

```powershell
powershell -ExecutionPolicy Bypass -File .\Uninstall-Cs2Affinity.ps1
```

This removes the task and `%LOCALAPPDATA%\CS2Affinity`. Process-creation auditing is turned back
off only if the installer was the one that turned it on (it leaves the marker file
`audit-enabled-by-installer` when it does); if it was already on before you installed, it stays on.

## Troubleshooting

- **No log file after launching CS2**: open Task Scheduler, find `CS2 Affinity`, and check its
  History / Last Run Result. Check that the `cs2.exe` path the installer printed is the one you
  actually launch; if not, reinstall with `-Cs2Path`.
- **`cs2 not running (closed during the delay?)`** in the log: the game was closed before the delay
  ran out. Nothing to fix.
- **`FAILED - ...`** in the log: the mask could not be applied; the message says why.
- **"running scripts is disabled on this system"**: use the `-ExecutionPolicy Bypass` command shown above.
