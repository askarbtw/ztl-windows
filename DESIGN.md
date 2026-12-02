# Design

## Build

- `Tork Latin.klc` is the only source of the letters. `klc.py` turns it into the C
  tables of a Windows keyboard layout DLL (`kbd.h` structures, one export,
  `KbdLayerDescriptor`), its resource script and its export list, plus the
  expectations the tests compare against. It refuses what this layout does not use
  (dead keys, SGCAPS, remapped scan codes), so meeting one means the file changed.
- `build.ps1` compiles with the Visual Studio and Windows SDK preinstalled on
  GitHub's Windows machines, found with `vswhere`; nothing is downloaded. Four files
  ship: amd64, x86, the 32-bit companion for 64-bit Windows (`SysWOW64`), and ARM64X
  (see below). Every DLL is inspected: machine type, a single export, no shared
  section, version, product name and the layout's display name.
- `package.ps1` builds the installer with Inno Setup. Between the two scripts the
  shipped files can be replaced by their signed copies.

## What the installer does

- Asks for administrator rights. Picks the layout file for the machine's processor,
  checking ARM first, copies it into `System32`, and on 64-bit Windows the companion
  into `SysWOW64`.
- Registers the layout under `HKLM\SYSTEM\CurrentControlSet\Control\Keyboard Layouts`:
  it reuses the entry that already names `kbdztl.dll`, otherwise takes the first free
  `A0nn043F` and a `Layout Id` no other layout uses.
- Adds the layout to the keyboards of the person who started it, under Kazakh, with
  Windows' own `InstallLayoutOrTip`. It never rewrites the language list. This step
  runs as that person (not as the elevating administrator), through `ztlsetup.exe`,
  which carries an `asInvoker` manifest: without one, UAC's installer detection would
  refuse to start a program named "setup" unelevated.
- An older Törk Latin layout (`tlatin.dll`) is reported and left in place.
- Uninstall takes the layout out of that person's keyboards, deletes its registration
  and its files (at the next restart when in use).

## Tests

On `windows-latest` (x64) and `windows-11-arm`, on the installer the build made:

1. The generator's tests.
2. Tables: every DLL is read back (`kbddump`) and compared with the `.klc`.
3. Typing: after a silent install, `kbdtest` asks Windows what every key types in
   every state, with Caps Lock off and on, from 64-bit, 32-bit and (on ARM) ARM
   programs, after proving that Windows loaded this layout and did not fall back to
   another. With Ctrl held, Windows supplies control codes for letter keys itself, so
   the Ctrl state is compared where the `.klc` names a value and only logged elsewhere.
4. Installing twice leaves one registration.
5. Uninstall leaves no file and no registry entry, and the language list equals the
   one before, both with Kazakh absent and with Kazakh present with Windows' own
   Kazakh keyboard (which must survive).
6. A stand-in registration naming `tlatin.dll` is reported and left untouched.

## Measured on ARM

Measured on GitHub's Windows 11 ARM machine (and re-measured on every run):

- Windows' own `kbdus.dll` is ARM64X. A plain ARM64 layout file types correctly from
  ARM and 32-bit programs, but a 64-bit Intel program running on ARM cannot load it
  and falls back to another layout. ARM64X types correctly from all three, so ARM64X
  ships. The rule: the flavour that types correctly from all three; if both do, the
  one Windows itself uses.
- Without the `SysWOW64` companion, 32-bit programs fall back to another layout.
- When Kazakh is absent, `InstallLayoutOrTip` adds it with Törk Latin as its only
  keyboard, and Windows adds no keyboard of its own. Its removal call takes the
  language out again only while nothing else stands under it, and leaves Kazakh and
  Windows' Kazakh keyboard alone when that keyboard is there. That is the uninstall
  rule wanted, so the helper never removes a language itself.

## What the tests cannot cover

- Windows 10 (the machines run Windows 11 and Windows Server 2025). One install on a
  real Windows 10 22H2 PC has been checked by hand.
- 32-bit Windows (tables only).
- Real key presses into real programs, sign-out and restart.
- Smart App Control and UAC, both off on those machines. The UAC gap hid the missing
  `asInvoker` manifest until the real-PC install; the build now fails without it.
