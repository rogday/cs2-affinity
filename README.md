# CS2 Affinity

Automatically sets CS2's CPU affinity every time the game starts, without Process Lasso or
any app running in the background. Windows' own Task Scheduler does the work, and you install it once.

## Defaults

- **SMT / Hyper-Threading on for CS2**: CS2 gets both threads of every physical core.
- **Physical core 0 left to Windows**: logical CPUs 0 and 1 (both threads of core 0) are not used by CS2.
- **Applied 120 s after cs2.exe starts**, so the game can finish launching first.

The installer detects your core and thread count, so this works on any CPU.
On an 8-core / 16-thread CPU (e.g. Ryzen 7 7800X3D) the defaults give mask `0xFFFC`:
CS2 runs on logical CPUs 2–15.

## Install

1. Download this folder.
2. Open PowerShell **as Administrator** (Start menu → type `powershell` → *Run as administrator*)
   and go to the folder:
   ```powershell
   cd "C:\path\to\cs2 affinity"
   ```
3. Run the installer:
   ```powershell
   powershell -ExecutionPolicy Bypass -File .\Install-Cs2Affinity.ps1
   ```

CS2 does not need to be running; it is found in your Steam libraries. The installer prints what it set up:

```
CPU     : 8 cores / 16 threads
Mask    : 0xFFFC  (logical CPUs 2,3,4,5,6,7,8,9,10,11,12,13,14,15)
cs2.exe : c:\program files (x86)\steam\steamapps\common\Counter-Strike Global Offensive\game\bin\win64\cs2.exe
Audit   : turned on
Installed as PC\you. Start CS2, wait 120s, then check C:\Users\you\AppData\Local\CS2Affinity\cs2-affinity.log
```

To check it works, start CS2, wait 2 minutes, and open the log. It should say:

```
2026-11-29T20:14:05  PID 12345: affinity set to 0xFFFC
```

You can also confirm it in Task Manager → Details → right-click `cs2.exe` → *Set affinity*.

## Change the defaults

Run the installer again with the options you want. It replaces the previous setup.

```powershell
powershell -ExecutionPolicy Bypass -File .\Install-Cs2Affinity.ps1 -Smt off -DisableCores none -DelaySeconds 60
```

| Option | Default | Meaning |
|---|---|---|
| `-Smt on` / `off` | `on` | `on`: both threads of every core. `off`: CS2 gets one thread per core. |
| `-DisableCores` | `0,1` | Logical CPUs CS2 must not use, comma-separated, or `none`. `0,1` = both threads of physical core 0. |
| `-DelaySeconds` | `120` | Seconds after cs2.exe starts before the affinity is set. |
| `-Mask` | auto | Use this exact mask (e.g. `0xF0`) and ignore `-Smt` / `-DisableCores`. |
| `-Cs2Path` | auto | Full path to `cs2.exe`, if it is not in a Steam library. |

Examples on an 8-core / 16-thread CPU:

| Options | Mask | CS2 runs on logical CPUs |
|---|---|---|
| *(defaults)* | `0xFFFC` | 2–15 |
| `-Smt off` | `0x5554` | 2, 4, 6, 8, 10, 12, 14 |
| `-DisableCores none` | `0xFFFF` | 0–15 |
| `-Smt off -DisableCores none` | `0x5555` | 0, 2, 4, 6, 8, 10, 12, 14 |
| `-DisableCores 0,1,2,3` | `0xFFF0` | 4–15 |
| `-Mask 0xF0` | `0xF0` | 4–7 |

## Uninstall

From an Administrator PowerShell in the same folder:

```powershell
powershell -ExecutionPolicy Bypass -File .\Uninstall-Cs2Affinity.ps1
```

This removes the task and `%LOCALAPPDATA%\CS2Affinity`. Process-creation auditing is turned back
off only if the installer turned it on; if it was already on before you installed, it stays on.

## How it works

- **Process-creation auditing** is turned on (`auditpol`), so Windows writes Security event 4688
  every time a program starts.
- A **scheduled task** named `CS2 Affinity` is registered from `Cs2AffinityTask.xml`. Its trigger
  is event 4688 for exactly your `cs2.exe` path, with a built-in delay to let CS2 finish launching.
  Task Scheduler is part of Windows, so no apps/scripts are resident or polling.
- When it fires, the task runs `Set-Cs2Affinity.ps1 -Mask <mask>` once, **as you, not elevated**
  (S4U logon: no stored password, no window), which sets the CPU mask for CS2. The only access it
  asks for on CS2 is `PROCESS_SET_INFORMATION`, the same as Task Manager's "Set affinity".
- Installed files live in `%LOCALAPPDATA%\CS2Affinity` (the worker script and its log).

### How the mask is worked out

Windows numbers logical CPUs core by core, and a core with SMT/Hyper-Threading gets two adjacent
numbers: CPU 0 and 1 are physical core 0, CPU 2 and 3 are core 1, and so on. On Intel hybrid chips
the P-cores (with Hyper-Threading) come first and the single-thread E-cores after them; the
installer accounts for that.

It takes both threads of every core (only the first if `-Smt off`), then removes the CPUs in
`-DisableCores`. CPUs with more than 64 threads are not handled automatically; use `-Mask`.

### Where cs2.exe is found

1. `-Cs2Path`, if given.
2. Your Steam libraries: the Steam folder from the registry (or `C:\Program Files (x86)\Steam`),
   plus any extra library folders listed in Steam's `libraryfolders.vdf`.
3. A running `cs2.exe`.

If you move CS2 to another drive, run the installer again.

### Files

| File | What it is |
|---|---|
| `Install-Cs2Affinity.ps1` | One-time setup (admin): works out the mask, finds cs2.exe, registers the task. |
| `Set-Cs2Affinity.ps1` | The small script the task runs: sets the mask on CS2 and writes a log line. |
| `Cs2AffinityTask.xml` | The scheduled-task definition. Fields marked `SET BY INSTALLER` are filled in at install; edit the rest freely. |
| `Uninstall-Cs2Affinity.ps1` | Removes everything (admin). |

## Troubleshooting

- **"running scripts is disabled on this system"**: run the installer with the full
  `powershell -ExecutionPolicy Bypass -File ...` command shown above, not as `.\Install-Cs2Affinity.ps1`.
- **No log file after launching CS2**: open Task Scheduler, find `CS2 Affinity`, and check its
  History / Last Run Result. Make sure the `cs2.exe` path the installer printed is the one you
  actually launch; if not, reinstall with `-Cs2Path`.
- **`cs2 not running (closed during the delay?)`** in the log: the game was closed before the
  delay ran out. Nothing to fix.
- **`FAILED - ...`** in the log: the mask could not be applied; the message says why.
