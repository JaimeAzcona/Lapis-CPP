# Building Lapis++

The repository retains the Delphi reference and the Lazarus modernization:

1. **Delphi reference IDE** (`devcpp.exe`): a VCL application. It needs Embarcadero Delphi.
2. **Lazarus IDE** (`devcpp.exe`): the active modernization, built with the pinned local Lazarus/FPC SDK.
3. **The toolchain tests**: C/C++ fixtures built with real GCC and Clang toolchains. They need only
   PowerShell 5.1+ and an internet connection for the first download.

## 1. The IDE

The Delphi steps in this section apply to the reference VCL project. The
Lazarus build uses the repository's local SDK and is described in
[LAZARUS_MIGRATION.md](LAZARUS_MIGRATION.md).

### Status

Builds with **Delphi 13 Community Edition** (Studio 37.0), verified 2026-12-12. The project files
are Delphi 10.4 format; the IDE upgrades them in memory and the build script declines to save them.

### Requirements

| Item | Notes |
|---|---|
| Embarcadero Delphi, 10.4 Sydney or later | The free **Community Edition** works for individuals and small organisations (see its licence terms). It needs an Embarcadero account. |
| Windows 10/11 | The IDE target is Win32. |

The separate Lazarus target is x86_64 Win64 with the Win32 LCL widgetset. Its
integrated terminal needs Windows 10 version 1809 or later for ConPTY. ConPTY
is resolved dynamically, so this terminal requirement does not raise the IDE's
minimum Windows version. Windows 7 was not tested for this milestone.

The five GetIt-only VCL styles that upstream used (Calypso, Flat UI Light, Material Patterns Blue,
Windows10 BlackPearl, Windows10 Blue Whale) are no longer required: they were removed from
`devcpp.dproj` because installing them needs a GetIt licence acceptance. If you install them, you
can restore their `Custom_Styles` entries. `Windows10 Dark` (from `$(BDSCOMMONDIR)\Styles`, installed
with Delphi) is embedded as the base of the Lapis++ Dark style; `Windows10` is the base of Lapis++ Light.

### Steps

All steps run without prompts. Close Delphi before step 2.

```powershell
# 1. Design-time packages, in this order (each must print "Success")
$b = 'scripts\delphi-build.ps1'
$v = 'Source\VCL'
powershell -NoProfile -ExecutionPolicy Bypass -File $b -Project "$v\SynEdit\Packages\Sydney\Delphi\SynEditDR.dproj"
powershell -NoProfile -ExecutionPolicy Bypass -File $b -Project "$v\SynEdit\Packages\Sydney\Delphi\SynEditDD.dproj"
powershell -NoProfile -ExecutionPolicy Bypass -File $b -Project "$v\SVGIconImageList\Packages\D10_4\SVGIconPackage.dproj"
powershell -NoProfile -ExecutionPolicy Bypass -File $b -Project "$v\SVGIconImageList\Packages\D10_4\SVGIconImageList.dproj"
powershell -NoProfile -ExecutionPolicy Bypass -File $b -Project "$v\SVGIconImageList\Packages\D10_4\dclSVGIconImageList.dproj" -CancelFormReadErrors
powershell -NoProfile -ExecutionPolicy Bypass -File $b -Project "$v\ClassBrowsing\ClassBrowsing.dproj"
powershell -NoProfile -ExecutionPolicy Bypass -File $b -Project "$v\DevCpp.dproj"
# 2. Register the design-time packages (once; from a normal PowerShell window)
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\register-delphi-packages.ps1
# 3. Resources (brcc32)
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\compile-resources.ps1
# 4. The IDE; devcpp.exe is written to the repository root
powershell -NoProfile -ExecutionPolicy Bypass -File $b -Project Source\devcpp.dproj
# 5. Acceptance tests of the built IDE (needs scripts\fetch-toolchains.ps1 first)
powershell -NoProfile -ExecutionPolicy Bypass -File tests\ide\test-ide.ps1
```

Notes:
- `dclSVGIconImageList` needs `-CancelFormReadErrors`: its own property-editor forms use the classes it
  registers, so the IDE cannot open them before the package is installed. Cancel opens no form and
  changes no file.
- `SVGIconImageList.inc` defines the version symbols for Delphi 12 and later (VER360+). Upstream
  stopped at Delphi 11, so newer compilers dropped the `Scaled` property and `DataFrm.dfm` failed to load.
- `Source\CleanSource.bat` removes build output before you diff or commit.

### Unattended builds (`scripts/delphi-build.ps1`)

**The Community Edition has no command-line compiler.** `dcc32.exe` prints "This version of the
product does not support command line compiling", and `msbuild devcpp.dproj` finishes without
compiling anything (tested with Delphi 13 CE, Studio 37.0). The IDE can still build without a
person, in batch mode:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts\delphi-build.ps1 -Project Source\devcpp.dproj
```

The script runs `bds.exe -pDelphi -ns -b <project>`, which compiles the project, writes
`<project>.err` and exits. Exit codes: 0 = log ends in `Success`; 1 = build failed or timed out;
2 = an unknown dialog blocked the build; 3 = a licence dialog needs a person.

The IDE can show dialogs in batch mode. The script watches only the IDE instance it started:

| Dialog | What the script does |
|---|---|
| Community Edition **EULA Reminder** (informational; reviewed by the maintainer) | Dismissed, but only in its known shape: one OK/Close button, no accept wording, no checkbox. An image is kept as `<project>.eula-reminder-<time>-0.png`. |
| The same reminder as a notification window (`TCENotificationDialog`, empty title, text painted rather than held by a control) | Its text is read from an image with Windows' built-in OCR (`Windows.Media.Ocr`; nothing installed). Dismissed only if it reads "Community Edition EULA Reminder", has one OK button and no other control, and contains no whole-word accept/agree/decline. If it asks to accept, exit code 3. Otherwise the unknown-dialog rule applies. Image: `<project>.eula-reminder-<time>.png`. |
| Any other dialog whose title mentions a licence, EULA, agreement or terms, or that asks to accept, agree or decline (a checkbox alone does not count: the build progress window has one) | **Never answered.** The instance is closed; exit code 3. A person must handle it in Delphi. |
| "Save changes to project …?" (old-format `.dproj` upgraded in memory) | Answered **No** once the log is complete, so no project file changes. `-SaveProject` answers Yes (to store the project in the current format once). |
| "Error Reading Form" (a component class is not registered) | Build stops (exit 2), unless `-CancelFormReadErrors`: then Cancel, never Ignore (Ignore can drop properties from a form). The IDE's follow-up "Error creating form in X.dfm" (OK only) is then acknowledged. Use the switch only for a design-time package whose own editor forms need the classes it is about to register. |
| Build progress window with an OK button (the compile failed) | Closed, so the IDE writes the log and exits; exit 1. |
| Anything else open for 10 s | Image saved as `<project>.dialog<n>.png`, instance closed, exit 2. |

`-TimeoutSeconds` (default 900) limits the whole build; the instance is then closed (exit 1).

Design-time packages must be registered before `devcpp.dproj` can be built, because its forms use
their components. After building them, close every Delphi window and run
`scripts\register-delphi-packages.ps1` from a normal PowerShell window. It backs up and then adds to
`HKCU\Software\Embarcadero\BDS\<ver>\Known Packages`, the list Component → Install Packages uses.

### Running the IDE

`devcpp.exe` expects to sit next to `Lang\`, `Templates\`, `Help\`, `AStyle\`, `ClangFormat\` and
`ConsolePauser.exe` (build it from `Source\Tools\ConsolePauser\ConsolePauser.dev`, or copy it from a
Dev-C++ 6.3 install). Configuration is stored in `%APPDATA%\Dev-Cpp`. To keep configuration in the
program folder instead, start it with `devcpp.exe -c <folder>`, or through `devcppPortable.exe`.

**To try other toolchains:** put a toolchain folder (with `bin\gcc.exe` or `bin\clang.exe`) under
`<exe folder>\Toolchains\`, or put its `bin` folder on `PATH`. Then open Tools → Compiler Options →
"Find compilers". Detection is described in [ARCHITECTURE.md](ARCHITECTURE.md).

## 2. Toolchains and toolchain tests (no Delphi needed)

```powershell
powershell -ExecutionPolicy Bypass -File scripts\fetch-toolchains.ps1
```

```powershell
powershell -ExecutionPolicy Bypass -File scripts\test-toolchains.ps1
```

`fetch-toolchains.ps1` downloads these tools into `third_party\toolchains\` (git-ignored, about 1.5 GB
extracted). Each archive is verified against a pinned SHA-256. Nothing is installed system-wide.

| Tool | Version | Licence |
|---|---|---|
| llvm-mingw | 20261202: Clang/clangd/lldb 23.1.7, UCRT, x86_64; also includes `mingw32-make` and `windres` | Apache-2.0 with LLVM exception; mingw-w64 licences |
| WinLibs GCC | GCC 16.2.0, mingw-w64 14.0.0 r3 (POSIX threads, SEH, UCRT); includes GDB and `mingw32-make` | GPLv3 with GCC Runtime Library Exception; mingw-w64 |
| CMake | 4.5.1 | BSD-3-Clause |
| Ninja | 1.13.2 | Apache-2.0 |

`test-toolchains.ps1` also uses the TDM-GCC 9.2 inside an existing Dev-C++ 6.3 install, if one is
present (default: `C:\Program Files (x86)\Embarcadero\Dev-Cpp`; change it with `-DevCppDir`). It
writes `tests\toolchain\out\results.md` and exits non-zero if any test fails. The test list is at
the top of the script.

### vcpkg (optional; for the `vcpkg-*` IDE tests and for trying vcpkg projects)

```powershell
powershell -ExecutionPolicy Bypass -File scripts\fetch-vcpkg.ps1
```

This clones vcpkg release 2026.10.16 (MIT) into `third_party\vcpkg` (git-ignored), checks the
commit, and downloads `vcpkg.exe` 2026-09-26 itself. vcpkg's own Windows bootstrap checks no hash,
so the script does not use it: `vcpkg.exe` must match the SHA-256 GitHub publishes for the release
asset and carry a valid Microsoft Authenticode signature. Telemetry is off (`vcpkg.disable-metrics`;
the IDE also sets `VCPKG_DISABLE_METRICS=1` for the processes it starts).

The IDE looks for vcpkg in the folder set on Environment Options > Tools (`VcpkgPath`), then `%VCPKG_ROOT%`, then
`<IDE folder>\vcpkg` and `<IDE folder>\third_party\vcpkg`. vcpkg keeps its binary cache in
`%LOCALAPPDATA%\vcpkg\archives` unless `VCPKG_DEFAULT_BINARY_CACHE` says otherwise; the tests point
it at `third_party\vcpkg-binary-cache` (kept between runs, so a package is built once per compiler).

To update a toolchain, change its URL and SHA-256 in `fetch-toolchains.ps1`. Take the hash from the
`digest` field of the GitHub release asset, or compute it with `Get-FileHash` on a download you
trust. Then rerun both scripts.

## 3. Portable package

```
powershell -ExecutionPolicy Bypass -File scripts\make-portable.ps1 [-IncludeVcpkg] [-Zip] [-Force]
```

This assembles `dist\Lapis++` (git-ignored) from the built `devcpp.exe` and the project-local
toolchains: the IDE and its data folders, `ConsolePauser.exe` (built with the bundled GCC),
`Toolchains\winlibs-gcc` and `Toolchains\llvm-mingw` (x86_64 and i686 targets), `Tools\cmake`,
`Tools\ninja`, with `-IncludeVcpkg` a `vcpkg` folder (ports and `vcpkg.exe`, no downloads or
builds), `THIRD_PARTY_NOTICES.md` and a `licenses` folder. The file `lapis-portable.txt` makes the
IDE keep its settings in `config` and new projects in `Projects` next to `devcpp.exe`. On first
start the configuration wizard detects the sets in `Toolchains`; clangd comes from llvm-mingw,
CMake and Ninja from `Tools`, vcpkg from `vcpkg`. Nothing is needed on PATH.

To check a package without the developer machine's tools:

```
powershell -ExecutionPolicy Bypass -File tests\ide\test-ide.ps1 -Exe dist\Lapis++\devcpp.exe -CleanPath
```

`-CleanPath` gives the IDE only Windows' own folders on PATH and removes `VCPKG_ROOT`. The `git`
groups still need Git for Windows installed (the IDE does not bundle Git).

Before publishing a package, check the licences in `THIRD_PARTY_NOTICES.md`: GCC, binutils, GDB
and make are GPL-licensed, so whoever distributes them must also offer their corresponding source
(the notices point to the upstream and WinLibs sources).

## Lazarus integrated terminal

The Lazarus IDE's View > Toggle Integrated Terminal action opens one persistent
interactive shell session. Ctrl+backtick toggles the panel and can be changed
through Tools > Keyboard Shortcuts. Hiding the panel leaves the shell running.
Tools > Terminal provides explicit restart and terminate actions. Ctrl+C sends
an interrupt when there is no selection and copies selected text; Ctrl+Shift+C
copies, Ctrl+V or Ctrl+Shift+V pastes, and Shift+Insert pastes. Bracketed paste
is sent only when requested by the shell application.

Windows PowerShell 5.1 is the default when present, followed by `cmd.exe`. A
user-configured absolute executable path can select another shell such as
`pwsh.exe`. Settings are personal in `devcpp.ini`. The initial shell directory
follows the active project or Python root, then the saved file directory, then
the user profile. The session keeps its initial directory after launch.

ConPTY requires Windows 10 version 1809. Its APIs are resolved at runtime so
the IDE can launch on systems without ConPTY, where it reports terminal
unavailability. This does not raise the IDE's Windows baseline. The terminal
uses a native cell-grid renderer and supports common shell VT sequences, ANSI
16/256/true colors, selection, clipboard and bounded scrollback. It is not a
complete xterm implementation. Grapheme clusters, emoji presentation and
complex-script shaping have limitations.
The input queue is bounded. Input that cannot be accepted is reported in the
IDE status bar, including a paste that exceeds available queue capacity.

For an active Python project, the selected usable interpreter's directory is
prepended to the terminal child's PATH by default. Virtual environments also
set VIRTUAL_ENV. Tools > Terminal > Configure Shell can disable this. The
change affects new sessions after restart. Shell profiles and environment
managers such as Conda remain shell-managed. No activation script or package
installation runs automatically.

## Python packages in the Lazarus IDE

Tools > Python Package Manager displays the active Python project's selected
interpreter and installed packages. It runs pip through that exact interpreter
with `-E`, preserving user-site discovery and shared-install fallback. Ordinary
pip commands use `-m pip` from the interpreter directory. Requirements installs
run from the selected file's directory so `-e .` and relative package paths
resolve there. A fixed `-c` script removes the implicit working directory from
the import path before loading pip with `runpy`. This prevents a local `pip.py`
or `pip` package from taking precedence. Open a
Python folder to select among its existing per-project interpreter settings.
If no interpreter is selected or the path is no longer valid, configure it in
Tools > Python Interpreter; the package manager does not choose a replacement.

Refresh and package detail inspection are local. Check for Updates is explicit
and may contact package indexes configured for pip. Dependency health runs
`pip check` and reports conflicts without attempting repairs. Install, upgrade
and single-package uninstall are explicit actions. Shared installations
require confirmation. Installing packages or a requirements file can execute
build code, so install only trusted inputs. Requirements files are selected
and confirmed by the user; they may contain URLs, local paths, index settings
and other pip directives. The IDE never installs one just because it exists.
Uninstall warns about dependents, does not remove dependencies, and cannot
guarantee that every installed file is removed. Cancelling pip stops its
process tree, but an interrupted operation may have made partial changes; the
package list is refreshed afterwards. Missing pip is reported and disables
pip operations; the IDE does not bootstrap pip or bypass externally managed
environment protections. The manager does not search PyPI or manage Conda,
Poetry or uv environments.

## Python debugging in the Lazarus IDE

Install regular x64 CPython 3.14 and select it under **Tools > Python
Interpreter** for the project or file. Unpack the optional Lapis++
debugpy **1.8.22** ZIP beside the Lazarus IDE. Keep its
`Tools\PythonDebug\1.8.22` directory layout intact. The kit is offline
and shared across selected virtual environments on that IDE installation.

Use **Debug > Start Debugging** (F5) for a project's entry point, or
**Debug > Debug Current Python File** for the editor's file. Confirm the
target, selected interpreter and working directory in the trust dialog.
Use **Toggle Breakpoint** (F4) or the gutter to set a breakpoint. Continue,
Pause, step, inspect threads, frames and variables, and manage
session-local watches from the Debug menu. Evaluate and watches execute
expressions in the paused process and can change its state. Uncaught
exceptions pause by default. Break on raised exceptions is available
when the adapter advertises it.

Program output and interactive input use the separate debuggee console.
The IDE's Python Debug pane shows adapter diagnostics and the exit code.
The Python Inspection pane displays the selected paused frame. Breakpoints
are stored in personal Python debugger settings. During a session, edits
to breakpoints inside the launch root use the captured breakpoint store.
A rejected update is reported in the debugger log.

For offline maintainer packaging, place the approved native and universal
wheels, source archive and EPL notice in
`third_party\out\python-debug-1.8.22\artifacts`. Run
`scripts\make-python-debug.ps1` with the local artifacts staged.
Maintainers can acquire the approved pins with `-Acquire` before offline
verification. The script checks the pinned hashes and stages the ZIP with the
MIT and EPL notices, corresponding debugpy source, wheels and Lapis++
launch scripts. Build the portable IDE separately with
`scripts\make-portable.ps1 -Lazarus -IncludeVcpkg` into a fresh
`dist\Lapis++-Lazarus` directory.

For the full Windows verification, stage the Pyright kit used by
`test-python.ps1` and use the root of the extracted optional debugpy kit.

```powershell
powershell.exe -NoProfile -NonInteractive -File tests\lazarus\test-migration.ps1 -IncludeVcpkg -IncludePython -PythonDebugInterpreter C:\path\to\python.exe -PythonDebugKit C:\stage\Tools\PythonDebug\1.8.22
```

Add `-Portable` to exercise the staged portable IDE. The Python matrix
requires actual completion of the live widget, debugger security and
direct live adapter suites. It builds disposable virtual environments
without pip. The result records physical foreground input separately
from LCL and Win32-message fallbacks.

Release verification used CPython 3.14.3 on Windows with both shipped
adapter builds. Other CPython minors and Windows 7 remain unverified.
The adapter's unpaged variable replies are subject to the 8 MiB DAP
message cap. [Architecture and M7 verification](LAZARUS_MIGRATION.md#m7-native-python-debugging).
