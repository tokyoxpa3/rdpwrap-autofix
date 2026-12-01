# RDP Wrapper AutoFix

> Windows Update broke RDP Wrapper? One double-click fixes it.
> 一次雙擊修好 Windows 更新後的 RDP Wrapper 失效問題。

[繁體中文](README.md) ｜ **English**

[![Platform](https://img.shields.io/badge/platform-Windows%2010%20%7C%2011-0078D6?logo=windows)](https://github.com/tokyoxpa3/rdpwrap-autofix)
[![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE?logo=powershell)](https://github.com/tokyoxpa3/rdpwrap-autofix)
[![License](https://img.shields.io/badge/license-MIT-green)](LICENSE)
[![Release](https://img.shields.io/github/v/release/tokyoxpa3/rdpwrap-autofix)](https://github.com/tokyoxpa3/rdpwrap-autofix/releases)

---

## What is this

Every Windows security update changes the version of `termsrv.dll`. RDP Wrapper then fails to find
matching patch offsets and stops working — the RDP tray icon turns into "not supported".

The manual routine used to be:

1. Grab the latest `rdpwrap.ini` from GitHub
2. Run `uninstall.bat`
3. Run `install.bat`
4. Run `reinstall.bat` (stop service → copy ini → start service)

**This tool turns all of it into one step: double-click `RDPWrap-AutoFix.bat`, press `1`.**

---

## Quick start

### Option 1: download the release (easiest)

1. Download the latest zip from [Releases](https://github.com/tokyoxpa3/rdpwrap-autofix/releases)
2. Extract it anywhere (avoid paths with special characters)
3. Double-click **`RDPWrap-AutoFix.bat`**
4. Click **Yes** on the UAC prompt
5. Press **`1`** in the menu

That's it. Nothing needs to be installed beforehand.

### Option 2: clone the source

```powershell
git clone https://github.com/tokyoxpa3/rdpwrap-autofix.git
cd rdpwrap-autofix
.\RDPWrap-AutoFix.bat
```

---

## The menu

```
============================================================
  RDP Wrapper AutoFix  v1.1.1
============================================================
------------------------------------------------------------
 Windows build       : 26200.9974
 termsrv.dll         : 10.0.26100.9818
 Wrapper status      : installed (C:\Program Files\RDP Wrapper)
 Current ini         : 2026-11-16
 Ini supports build  : yes
 Terminal Services   : Running
------------------------------------------------------------

 1. Check and auto-repair (recommended)
 2. Force re-download and apply the latest ini
 3. Full reinstall (remove -> install -> apply ini)
 4. Restart Terminal Services only
 5. Create auto-fix scheduled task (logon / daily)
 6. Remove auto-fix scheduled task
 0. Exit
```

Normally you only press **`1`** — it decides how much work is actually needed:

| Current state | What the tool does |
| --- | --- |
| ini already supports the installed `termsrv.dll` | Nothing, exits immediately (no pointless service restart) |
| ini is outdated but the wrapper is intact | Replaces the ini and restarts the service (fastest path) |
| Wrapper is incomplete or broken | Falls back to a full install |

---

## Command line

Useful for scripts and scheduled tasks:

```powershell
# Show status only, change nothing
.\RDPWrap-AutoFix.ps1 -Mode Check

# Silent auto-repair: only acts when something is actually broken
.\RDPWrap-AutoFix.ps1 -Mode Auto

# Update the ini (skips the service restart if content is identical and usable)
.\RDPWrap-AutoFix.ps1 -Mode Update

# Force re-download and apply
.\RDPWrap-AutoFix.ps1 -Mode Force -Yes

# Full reinstall
.\RDPWrap-AutoFix.ps1 -Mode Reinstall

# Create / remove the scheduled task
.\RDPWrap-AutoFix.ps1 -Mode RegisterTask
.\RDPWrap-AutoFix.ps1 -Mode UnregisterTask

# Custom ini source
.\RDPWrap-AutoFix.ps1 -Mode Force -Source "https://example.com/rdpwrap.ini"

# Force the UI language (auto / zh-TW / zh-CN / en)
.\RDPWrap-AutoFix.ps1 -Mode Check -Lang en
```

| Parameter | Description |
| --- | --- |
| `-Mode` | `Menu` (default), `Auto`, `Check`, `Update`, `Force`, `Reinstall`, `RegisterTask`, `UnregisterTask` |
| `-Source` | Custom ini URL; built-in mirrors are used when omitted |
| `-Yes` | Skip every confirmation prompt |
| `-Lang` | UI language: `auto` (default, detect from the system), `zh-TW`, `zh-CN`, `en` |

---

## Interface language

The tool picks its UI language from the **system display language** automatically — no configuration needed:

| System display language | UI |
| --- | --- |
| Traditional Chinese (`zh-TW` / `zh-HK` / `zh-MO`) | 繁體中文 |
| Simplified Chinese (`zh-CN` / `zh-SG`) | 简体中文 |
| Anything else (en, ja, de…) | English |

Resolution order: `-Lang` → `RDPWRAP_LANG` environment variable → system display language (read from the registry) → system locale → English.

> **Why read the registry instead of .NET culture?**
> If the console runs `chcp 65001` **before** PowerShell starts (which older versions of the `.bat` did),
> .NET reports `CurrentUICulture` as `en-US` and the UI flips to English.
> The tool now reads `HKCU\Control Panel\Desktop\PreferredUILanguages`, which is unaffected by the
> console code page, and the `.bat` no longer changes the code page — the `.ps1` sets UTF-8 itself.

Force a specific language (e.g. Chinese on an English Windows):

```powershell
.\RDPWrap-AutoFix.ps1 -Mode Menu -Lang zh-TW
```

```bat
set RDPWRAP_LANG=zh-CN
RDPWrap-AutoFix.bat
```

> Why not just render Traditional Chinese on a Simplified Chinese system? The default console font on
> Simplified Windows (SimSun) is missing many Traditional-only glyphs, so those characters would show
> up as boxes. Simplified systems therefore get the Simplified message table.

---

## Fully automatic

Press `5` in the menu to register a scheduled task named `RDPWrap AutoFix`:

- Runs **30 seconds after logon**
- Runs again **every day at 12:00**
- Runs as `SYSTEM`, so no UAC prompt

The trigger condition is deliberately conservative — it only acts when the current ini does **not**
contain the installed `termsrv.dll` version. So it never gets in your way, yet repairs itself after a
Windows update and reboot.

Remove it with `6` in the menu, or `-Mode UnregisterTask`.

---

## How it works

1. Checks for administrator rights and self-elevates through UAC if needed
2. Reads the version of `C:\Windows\System32\termsrv.dll` (e.g. `10.0.26100.9444`)
3. Downloads the latest `rdpwrap.ini` from GitHub, **falling back through mirrors on failure**:
   `raw.githubusercontent.com` → `cdn.jsdelivr.net` → `raw.gitmirror.com` → `ghproxy.net` → `gh-proxy.com`
4. Validates the downloaded content (must contain `[Main]`, `[PatchCodes]` and `Updated=`, and be of a
   sane size) so an error page never ends up in `rdpwrap.ini` and breaks RDP
5. Backs up the old ini into `backup\` (keeps the 10 most recent)
6. Checks whether the new ini contains a section for the installed `termsrv.dll` version
7. Performs a full install only when needed
8. Overwrites `C:\Program Files\RDP Wrapper\rdpwrap.ini`
9. Restarts `Terminal Services` (including dependent services such as `UmRdpService`)
10. Verifies: service state, whether `rdpwrap.dll` is loaded, and whether the ini supports the build

### Why a full uninstall / install is usually unnecessary

RDP Wrapper works by pointing the `ServiceDll` of `TermService` at `rdpwrap.dll`, and that DLL **reads
the ini once, when the service starts**.

So a plain version mismatch only needs a new ini plus a service restart — the DLL itself stays
untouched. The tool only performs a full reinstall when `ServiceDll` does not point at `rdpwrap.dll`,
or when `rdpwrap.dll` is missing.

A full reinstall needs `RDPWInst.exe`. To avoid redistributing third-party binaries, the tool
**downloads it on demand from the official [stascorp/rdpwrap](https://github.com/stascorp/rdpwrap/releases) release**.

---

## FAQ

### Will it disconnect my current Remote Desktop session?

Yes. Restarting `Terminal Services` always disconnects sessions — that is unavoidable (the classic
`reinstall.bat` does the same). When the tool detects that it is running inside an RDP session it warns
you first and asks for confirmation. If RDP is already broken you are working locally anyway, so
nothing is affected.

### It says "The latest ini has no [version] section yet"

That means upstream has not added support for your Windows build yet. Applying it will not help; you
can only wait for upstream, or point `-Source` at another ini. The tool asks whether to continue —
answer `N`.

### Antivirus flags or deletes the files

The whole RDP Wrapper ecosystem (including the official `RDPWInst.exe`) has long been flagged by
antivirus vendors. That is a property of the tool itself, not of this project.

If the tool reports "rdpwrap.dll still not detected after reinstall", add
`C:\Program Files\RDP Wrapper\` to your antivirus exclusions and run it again.

### It still does not work after applying

1. Check `RDPWrap-AutoFix.log` (next to the tool)
2. Open `RDPConf.exe` and look at `Listener state`
3. In rare cases a reboot is required

### Can I restore an older ini?

Yes. `backup\` contains timestamped copies; copy one back over
`C:\Program Files\RDP Wrapper\rdpwrap.ini` and restart the service.

### Requirements

- Windows 10 / 11 (x86 or x64)
- Windows PowerShell 5.1 (built into Windows, nothing to install)
- Administrator rights (the tool requests them)
- An internet connection (to download the ini)

---

## Files

| File | Purpose |
| --- | --- |
| `RDPWrap-AutoFix.bat` | Double-click entry point, self-elevates through UAC |
| `RDPWrap-AutoFix.ps1` | Main program |
| `RDPWrap-AutoFix.log` | Run log — check this when something goes wrong |
| `backup/` | Timestamped backups of the previous ini, keeps the last 10 |
| `rdpwrap.ini` | Local copy of the ini, kept in sync automatically |
| `.gitattributes` | Forces CRLF for `.bat` / `.ps1` so cmd never mis-parses the script |

---

## Credits

This tool is just glue around other people's work. What actually makes RDP work:

- [stascorp/rdpwrap](https://github.com/stascorp/rdpwrap) — RDP Wrapper Library
- [sebaxakerhtc/rdpwrap.ini](https://github.com/sebaxakerhtc/rdpwrap.ini) — actively maintained ini

---

## License

[MIT](LICENSE)

This project does not contain or redistribute any third-party executables or binaries.
