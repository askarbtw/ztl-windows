# Törk Latin (ZTL) keyboard layout for Windows

A Windows keyboard layout for typing Kazakh in Törk Latin (ZTL), a Latin script for
Kazakh. On a standard US key arrangement, Y types ı and Shift+I types İ, and AltGr (the
right Alt key) adds ä, ö, ü, ş, ç, ŋ, ħ, ƶ, ś, é, è, í, ì, ú, ų, the Cyrillic schwa ә,
g̨ and k̨, the two signs ʽ and ʹ, the tenge sign ₸ and the quotes « ».

The installer, `ZTL-Windows-<version>.exe`, runs on Windows 10 and 11, on x64, ARM64
and 32-bit PCs. It is built and tested by this repository's GitHub Actions workflow on
GitHub's own Windows machines; no Microsoft layout tool (MSKLC, `kbdutool`) is used.

- **Code signing policy:** [see below](#code-signing-policy)
- **Privacy:** [see below](#privacy)
- **Licence:** MIT ([LICENSE](LICENSE))

## Install

1. Download `ZTL-Windows-<version>.exe` from [Releases](../../releases) and run it.
   It asks for administrator rights.
2. The layout is added under **Kazakh** in your keyboards. If Kazakh is not among your
   languages, the installer adds it, with Törk Latin as its keyboard. Nothing else in
   your language list changes.
3. Sign out of Windows and sign in again. Switch keyboards with **Win+Space**.

An older Törk Latin layout (`tlatin.dll`, 2025) is left in place if it is installed;
the installer says so, and you can remove it in Settings › Apps.

## Uninstall

Settings › Apps › **Törk Latin (ZTL) keyboard layout** › Uninstall. This removes the
layout from your keyboards, its registry entry and its files (at the next restart if
they are in use). Kazakh is removed from your languages again if nothing else was
added under it. Restart before installing again.

## What a key types

| Key | Plain | Shift | AltGr | AltGr+Shift |
|---|---|---|---|---|
| Q | q | Q | ә | Ә |
| W | w | W | ú | Ú |
| E | e | E | è | È |
| Y | ı | I | ₸ | ₸ |
| U | u | U | ų | Ų |
| I | i | İ | ì | Ì |
| O | o | O | ö | Ö |
| [ | [ | { | ʽ | |
| ] | ] | } | ʹ | |
| \ | \ | \| | « | » |
| A | a | A | ä | Ä |
| S | s | S | ş | Ş |
| G | g | G | g̨ | G̨ |
| H | h | H | ħ | Ħ |
| K | k | K | k̨ | K̨ |
| Z | z | Z | ƶ | Ƶ |
| X | x | X | ś | Ś |
| C | c | C | ç | Ç |
| N | n | N | ŋ | Ŋ |
| 4 | 4 | $ | é | É |
| 8 | 8 | * | ü | Ü |
| 9 | 9 | ( | í | Í |

Every other key types what it types on a US keyboard.

The source of this table is [`Tork Latin.klc`](Tork%20Latin.klc) (UTF-16; its
`LAYOUT` section lists every key in the order Plain, Shift, Ctrl, AltGr, AltGr+Shift).

## How it is built

| File | What it does |
|---|---|
| `Tork Latin.klc` | the layout: the only source of its letters |
| `klc.py` | turns the `.klc` into C tables, a resource script and an export list, and writes the expectations the tests check against |
| `tests/` | the generator's tests: `python -m unittest discover -s tests` |
| `build.ps1` | generate, compile the layout DLL for amd64, x86, the 32-bit companion (wow64) and ARM64X, compile the helper, inspect every file |
| `package.ps1` | build the installer with Inno Setup from those files (signed or not) |
| `installer/ztl.iss` | the installer: copies the files, registers the layout as `kbdztl.dll` under Kazakh, adds it to the reader's keyboards with Windows' own `InstallLayoutOrTip` |
| `tools/` | `ztlsetup` (the installer's per-user step), and for the tests `kbdtest` (what every key types, through Windows) and `kbddump` (a DLL's tables read back) |
| `ci/` | the workflow's table, installer and ARM measurement scripts |
| `signing/` | the SignPath artifact configurations |
| `DESIGN.md` | why it is built this way, what the tests cover and what they cannot |

The workflow, [`.github/workflows/build.yml`](.github/workflows/build.yml), runs on every
push and pull request: generator tests, the build, every DLL's tables read back and
compared with the `.klc`, then on x64 and ARM64 machines a silent install, every key in
every state typed through Windows from 64-bit, 32-bit and ARM programs, a second install,
an uninstall, and the same with Kazakh already present and beside an older layout.

To change a letter: edit the `.klc` (keep it UTF-16LE), update `BODY_SHA256` and the
tests that name the letter in `tests/test_klc.py`, and open a pull request.

## Code signing policy

Free code signing provided by [SignPath.io](https://about.signpath.io), certificate by [SignPath Foundation](https://signpath.org).

**Status:** the project is applying to SignPath Foundation. Until it is accepted,
releases are not signed: Windows shows a SmartScreen warning ("More info", then "Run
anyway"), and PCs with Smart App Control switched on cannot run the installer.

- **What is signed:** the files the installer ships (`kbdztl.dll` for each processor,
  `ztlsetup.exe`) and the installer itself, `ZTL-Windows-<version>.exe`. All are built
  from this repository by the workflow above, on GitHub-hosted machines. Inno Setup's
  own uninstaller (`unins000.exe`), which the installer writes at install time, is not
  signed yet.
- **Team roles:**
  - Committers and reviewers: [askarbtw](https://github.com/askarbtw)
  - Approvers: [askarbtw](https://github.com/askarbtw)
- Changes from anyone else come as pull requests and are reviewed before they are merged.
  Every signing request is approved by hand.

## Privacy

This program will not transfer any information to other networked systems unless specifically requested by the user or the person installing or operating it.

The installer writes only to the places listed under Install and Uninstall above, and
its own log in `C:\ProgramData` while it runs.

## Credit

© 2025–2026 zeinkakim.kz. The build route (own generator, current MSVC, ARM64X, WOW64,
testing through `ToUnicodeEx`) follows the Apache-2.0 project
[trukhinyuri/phonetic-ru-keyboard-windows8](https://github.com/trukhinyuri/phonetic-ru-keyboard-windows8),
used as a reference for compiler flags and for the test; no code was copied from it.
The table layout follows Microsoft's `kbd.h` and its `kbdus` sample. The installer is
made with [Inno Setup](https://jrsoftware.org/isinfo.php).
