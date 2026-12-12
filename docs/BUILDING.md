# Building Lapis++

There are two separate builds:

1. **The IDE** (`devcpp.exe`): a Delphi VCL application. It needs Embarcadero Delphi.
2. **The toolchain tests**: C/C++ fixtures built with real GCC and Clang toolchains. They need only
   PowerShell 5.1+ and an internet connection for the first download.

## 1. The IDE

### Status

> **The IDE has not yet been built in the Lapis++ fork.** No Delphi compiler was available on the
> development machine. Every Pascal change since the fork is marked **UNVERIFIED** in
> [PROGRESS.md](PROGRESS.md) until a build succeeds.

### Requirements

| Item | Notes |
|---|---|
| Embarcadero Delphi, **10.4 Sydney or later** | The free **Community Edition** works for individuals and small organisations (see its licence terms). You need an Embarcadero account to register it. The project file is 10.4 (`ProjectVersion 19.2`); newer IDEs upgrade it when it is opened. |
| VCL style **Windows10 Blue Whale** | From GetIt: <https://getitnow.embarcadero.com/VCLStyle-Windows10BlueWhale-1.0/>. The other styles listed in `devcpp.dproj` (`Custom_Styles`) ship with Delphi in `$(BDSCOMMONDIR)\Styles`. |
| Windows 10/11 | The IDE target is Win32. |

**Known risk on Delphi versions newer than 10.4:** the vendored SynEdit (`Source/VCL/SynEdit/Packages`)
and SVGIconImageList (`Source/VCL/SVGIconImageList/Packages`) packages only provide project files up
to 10.4 Sydney. On a newer Delphi, either open the Sydney/D10_4 package projects and let the IDE
upgrade them, or update those libraries from upstream (TurboPack SynEdit, EtheaDev SVGIconImageList).
Record whichever you do in [PROGRESS.md](PROGRESS.md).

### Steps (Delphi IDE)

These steps come from `Source/README.txt` (upstream).

1. Install the **Windows10 Blue Whale** style from GetIt.
2. Compile and install these design-time packages, in this order:
   - `Source\VCL\DevCpp.dpk`
   - `Source\VCL\SynEdit\Packages\Sydney\Delphi\SynEditDelphi.groupproj`
   - `Source\VCL\ClassBrowsing\ClassBrowsing.dpk`
   - `Source\VCL\SVGIconImageList\Packages\D10_4\SVGIconImageListGroupPackages.groupproj`
3. Compile the resources by running `Source\CompileResources.bat` (it runs `brcc32` on
   `DefaultFiles.rc` and `Icons.rc`; `brcc32` comes with Delphi).
4. Open `Source\devcpp.dpr` and build the **Release / Win32** configuration.
   There should be no "Module not found" or "Resource not found" errors.
5. `Source\CleanSource.bat` removes build output before you diff or commit.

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

To update a toolchain, change its URL and SHA-256 in `fetch-toolchains.ps1`. Take the hash from the
`digest` field of the GitHub release asset, or compute it with `Get-FileHash` on a download you
trust. Then rerun both scripts.
