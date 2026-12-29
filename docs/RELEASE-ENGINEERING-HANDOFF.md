# Lapis++ release engineering handoff

## Continuation, 29 December 2026

**NO-GO for public release.** The clean release worktree and the remote release branch both started at 78ca264. The M8.3b checkout, shared tools and SDK stayed outside this work. Verification suites ran serially. Paths in this section are relative to the release worktree.

### Unicode compiler discovery and CMake

* Reproduced CMake's GNU ABI-link failure and the resulting DebugCMake failure with the **original extracted ZIP** in `third_party/out/pkg 東-af8c2940/Lapis++`. The executable hash was D0B2D95A66429F8EF67F155AAA0C9143CCAEA710E05761C020345D001CD930A0, matching the existing `dist/integration` candidate. The ordinary two-profile GDB fixture passed. The Dev and NewProject programs ran with exit code zero, but the fixture expected the toolchain name omitted by the full DOS alias. See `third_party/out/functional-1d8b34db` and the CMake configure log under `third_party/out/ui-39a5d3d130f94e34b63ec0f19f7dc0f6`.
* Direct probes in `third_party/out/cmake-probe-5f02686f` isolated the failure. The Unicode path failed with either `-fno-use-linker-plugin` or `-no-canonical-prefixes` alone. The existing alias alone still failed to load the linker plugin. The alias with `-no-canonical-prefixes` configured and built the mixed C/C++ Ninja fixture. This is still a DOS-alias dependency for bundled GNU in this layout. A Unicode installation without an alias remains unverified for Clang and a known limitation for this GCC path.
* Native CMake now passes the GNU driver and its required option as a compiler list and retains the regular UTF-8 driver path for Clang. The shared CMake tool finder uses wide Windows PATH lookup. The fallback aliases only the prefix through the last non-ASCII directory component, preserving ASCII tool directory names. The Windows PowerShell fixture reads UTF-8 compilation databases explicitly and still checks the actual driver and executable.
* Offline Win64 build `third_party/out/build-release-a1` passed. Its executable SHA-256 is 71C21D016795E4380E1530831530FDC53E3F3C676FED301B5EC58D59306781CF. A **development overlay** at `third_party/out/verify-cmake-a1/IDE 東` uses that executable and a private copy of the prior verified ZIP payload. CMake and DebugCMake passed on the overlay in `functional-f43243b9`. Dev and NewProject passed after the fixture's UTF-8 read correction in `functional-c47b1af9`. Both profiles built and ran, and the CMake and Dev fixtures confirmed clean clangd diagnostics. NewProject also verified reopen, version resource, search, save and rebuild. Window passed all six assertions in the same directory. There is no confirmed window implementation defect from this repeat.
* The CMake checkpoint was pushed as 198107d. `third_party/out/dec29-final/path-and-project/path.log` independently verified wide PATH tool discovery. Direct probes in `third_party/out/dec29-unicode-probes` configured, built and ran the mixed-language CMake fixture from a Unicode project root with both compilers installed in ASCII paths. WinLibs Make passed with a raw Unicode working directory and tool path. LLVM-MinGW Make failed with `readdir .: Invalid argument`.
* Raw Unicode WinLibs GDB paths failed to load the bundled Python module. Explicit child-only `PYTHONHOME` and `PYTHONPATH` restored the embedded Python import of GDB 18.1, but left the vendor data-directory path unresolved. The direct debug probes also failed to launch a dynamically linked inferior with that Unicode PATH and to open a Unicode executable supplied on the command line. This was diagnostic evidence only. The product still uses the existing alias for bundled GDB in the Unicode layout.

### DLL paths and staged publication

* Reproduced a nested DLL build failure when the configured output directory contained a comma. The compiler split the quoted definition and import library paths within `-Wl,`. Their switches and path values now travel as individual `-Xlinker` pairs. The project fixture checks a nested DLL and definition, links its import library and runs the host from the same directory.
* Staged archive and executable publication first attempts the existing wide rename. On `ERROR_NOT_SAME_DEVICE` it copies into a private directory beside the target, then replaces the target by rename. This keeps the previous output in place if the copy or replace fails. The focused suite verified locked-output and compiler-failure recovery, including preservation of the archive and removal of staging. Only the C volume was available, so the cross-volume branch still needs a real second writable volume.
* The focused project suite used the private toolchain copy from the extracted ZIP. See `third_party/out/projects-dll-comma-before.log` for the baseline and `projects-dll-comma-after.log` for 82 generation/safety, 9 Python 3.14, 44 GNU and 40 Clang checks passed. These are development coordinator tests against extracted tools.
* Direct DLL probes in `third_party/out/dll-probe-東` showed GNU ld turning the non-ASCII leaf into `?` and failing to open it. Clang produced the DLL and import library with their exact names. Runtime import of a Unicode DLL leaf remains unverified. Continue with project output protection and packaging input rejection. Retest staged publication on a second volume when one is available.

### Project input preservation

* Reproduced actual deletion of a disposable handwritten C file. A .dev override output of `handwritten main.c.` bypassed the string comparison during Clean even though Windows deleted `handwritten main.c`. See `third_party/out/project-alias-reproduction.log`.
* The shared build and clean guard now compares normalized Win32 paths and expands generated DOS aliases when present. Tests rejected a trailing period on the file, a trailing period on the parent directory and a real DOS alias. They verified the source bytes survived each attempt. The targeted checks address lexical path aliases and generated short names. File identity through reparse points and hard links remains unqualified.
* `third_party/out/project-alias-verified.log` passed 88 generation/safety, 9 Python 3.14, 44 GNU and 40 Clang checks. This run used the same private extracted-tool copy as the DLL checkpoint. The DLL checkpoint is 4ab0f4a and the path comparison checkpoint is c19c830.

### Packaging input rejection and fresh IDE-only candidates

* The baseline packaged a copy of ConsolePauser truncated to 4,096 bytes. The invalid ZIP and MSI in `third_party/out/package-truncated-baseline/invalid-output` are negative test evidence only. The packager now checks the AMD64 PE32+ headers, expected subsystem and file-backed section bounds of the staged IDE and helper before authoring. It also retains the existing version, signature-option and pinned archive checks.
* `test-release-package-inputs.ps1` passed missing and truncated helper plus missing, corrupt and locked pinned archive rejection. Every case left the output absent and removed its private stage. See `third_party/out/package-inputs.log` and `package-inputs-673f2241`. Abrupt process or guest power interruption needs separate verification.
* The Win64 build in `third_party/out/dec29-final/build` used native source c19c830. The executable SHA-256 is DF8398665A58CA5493221ADC965DA5D0184CDA04406EFFC54BAEF820A4FB3207 and the helper is AA708896E7895286D6251B430927D2B1A83D3968665C95D1FE88B6A4C9AD47D5. Logs in `third_party/out/dec29-final` record the build, first packaging run, verification and the identical-input repeat.

| Unsigned file | Bytes | SHA-256 |
| --- | ---: | --- |
| `dist/dec29-ide/Lapis++-0.1.0-win64-portable-ide.zip` | 3951951 | 3147787AD5B6E73BD578132ABFF5A6C0C1AD1241BCD5F8E580E4B12F23C624BC |
| `dist/dec29-ide/Lapis++-0.1.0-win64.msi` | 4124672 | 4C1F34ADABC04EE840A47D5780DF4F08348F37E4588B1921E70069D9B3394EA4 |
| `dist/dec29-ide-repeat/Lapis++-0.1.0-win64-portable-ide.zip` | 3951951 | 3147787AD5B6E73BD578132ABFF5A6C0C1AD1241BCD5F8E580E4B12F23C624BC |
| `dist/dec29-ide-repeat/Lapis++-0.1.0-win64.msi` | 4124672 | 3D8E9A201253785DF9F196FFB0DB734FF66E967C68307B97F9458AE4A7180651 |

* The first candidates passed all 72 ZIP file hashes, MSI static checks, comparison of all 72 cabinet files and six launches across portable and simulated installed layouts. They covered settings preservation and a Unicode explicit configuration path. The verified extraction is `third_party/out/pkg 東-878b54fa`. The portable copy in it now contains test settings. Both IDE-only ZIP runs had identical bytes on this host with the same inputs. Full ZIP repeatability and real MSI transactions remain open. No new full ZIP was produced while M8.3b was active.
* Packaging changes and the negative fixture were pushed as 75aa7b6. Live checks of the extracted IDE-only ZIP passed with the local optional tools. In `third_party/out/dec29-final/profile-run1/results.log`, the picker preserved configuration on trust refusal, added GCC, replaced it with Clang under the same profile key, built and ran a mixed C/C++ project with each compiler, and removed the active profile while keeping the editor and project open. `python-run1/results.log` and `python-console.log` verified interpreter selection and persistence, Python 3.14 execution, optional local Pyright diagnostics, Unicode console I/O, pause, cancellation, repeated runs and worker shutdown. The tools and language server came from the existing local kits.

### New Project destination failure and current candidate

* Reproduced a destination collision closing the project and editor that were open. The existing files survived, but the active project was lost from the window. The preceding package baseline is in `third_party/out/dec29-final/newproject-refusal-before/results.log`. The close confirmation and any requested saves now happen before creating the new files. The current project and its editors close only after successful creation.
* The updated NewProject fixture passed with both compiler profiles on the development overlay in `third_party/out/functional-190bbead`. The latest extracted portable ZIP also passed destination cancellation and collision, creation, reopen, unit add and remove, run parameters and Project Options with an existing GCC profile. See `third_party/out/dec29-project-fix/packaged-project/results.log`.
* The final extracted ZIP passed the isolated fullscreen and maximized window fixture in `third_party/out/functional-5c439558`. The two isolated repeats this session passed. The previously intermittent failure remains without a reproduction in these runs.
* `third_party/out/dec29-project-fix/active-profile/results.log` verified Toolchain Setup deferral during a real custom Make recipe and a live GDB breakpoint in the final extracted IDE. Aborting the build stopped the recipe process. The inferior completed after continuing from the breakpoint.
* The current Win64 build in `third_party/out/dec29-project-fix/build` contains the close-order fix pushed as 3ef914a. Its executable SHA-256 is 4F15745F42C3E09705B4EEA6A8DF9A422A4E3421D13365BD284E6E1CBD27C730 and its helper is 1222B8BF5BEA66581831A8A4200F819466D4AF55C642C684EFF6C07B3BF73947. The extraction in `third_party/out/pkg 東-c769c151` passed 72 ZIP hashes, all 72 MSI cabinet files, static installer checks and six launches. The portable copy now contains disposable test settings.

| Current unsigned file | Bytes | SHA-256 |
| --- | ---: | --- |
| `dist/dec29-project-ide/Lapis++-0.1.0-win64-portable-ide.zip` | 3951945 | CE8F6D4B8E81EF7F19C0CCB2A7273AFC0FA3CCA6CC4750D233E65ED4A3CE834F |
| `dist/dec29-project-ide/Lapis++-0.1.0-win64.msi` | 4124672 | D8A88A4D8D32FC3FF0839D446E2790BCA145FE71010430A74863C294D49A8D42 |

* The first 0.1.1 guest fixture run under `dist/dec29-project-guest` reproduced the rollback database staying locked until PowerShell exited. The fixture author now releases its views, writable database and Installer COM object before returning. The repeat under `dist/dec29-guest-ready` hashed both files in the same process and confirmed the type 19 rollback action and its position after InstallExecute and before InstallFinalize. See `third_party/out/dec29-project-fix/guest-ready.log`. No MSI lifecycle action was run.

| Test-only guest file | SHA-256 |
| --- | --- |
| `dist/dec29-guest-ready/upgrade.msi` | AA474985FE6A08E866D17668E7D1E3E5934BDD4AAA9B7C46E2E0137ED7B02C13 |
| `dist/dec29-guest-ready/rollback.msi` | C72BAD407557B3495002843DF309081244097AA7342CD3E94E21755CDCBD6824 |

* Resume in an approved disposable Windows guest with the current MSI and the test-only upgrade and rollback fixtures. Use [Installer validation](INSTALLER-VALIDATION.md) for actual transactions. A second writable volume and a Unicode path without a usable DOS alias are needed to verify cross-volume publication and qualify GNU compatibility. Then build and verify a fresh full portable candidate when the machine is available. Toolbar profile switching during an active task, Narrator, high contrast, mixed-monitor DPI and the redistribution clearances remain open.

## Second controlled wind-down, 26 December 2026

**NO-GO for public release or promotion.** The current candidate is ready to begin comprehensive verification. See the remaining gates below. This section supersedes the earlier snapshot retained below. The operator requested immediate wind-down with about 20% usage left. No new qualification, production graph requests, downloads, signing, registry changes, installation or publication. M8 remains independent and off limits.

### Source and custody

Origin https://github.com/JaimeAzcona/Lapis-CPP.git. Latest application and packaging source **6f6950386930f81454afaa3c845324daff5dcddb** on **lapis-release-engineering**, pushed. Remote release tip verified before this documentation update was **42933489c1149cc0c285529b80ae13437cf01b42**, test harness and theme locator only. This handoff commit changes the tip again. Resolve it with the commands below. Remote **m8-wip** remains **ac1027bb3733595bacaa997f4ea00b721559da4f**. Do not reset or merge any branches. Preserve the earlier worktrees and dist directories below.

| Worktree | State at consolidation |
| --- | --- |
| C:\Users\jazco\Projects\Lapis-CPP\.worktrees\release | Lead and only active release branch |
| C:\Users\jazco\Projects\Lapis-CPP\.worktrees\rc-icons | Clean detached 131ddf199e45f7ae73c8a61861582da16ecac46c, integrated as 55105ed16df24fbf01ca815423981bf635f7c473 |
| C:\Users\jazco\Projects\Lapis-CPP\.worktrees\rc-projects | Clean detached 53ece3c7aac89d7dfc2d1be84e05e15ba8c53d24, integrated as 829dcb23aa34dd8fd89b8d41644aed827d91909f |
| C:\Users\jazco\Projects\Lapis-CPP\.worktrees\rc-profiles | Clean detached 53b9846fe0be9ba735a62da274324190b15d3ef5, integrated in 6f69503 with third_party\out\main.patch and lead edits. Do not reapply. |

All three agents completed. No pending merges. The release worktree now has private untracked-by-design test copies in third_party\toolchains from the four verified local ZIPs. Shared SDK and downloads remain at C:\Users\jazco\Projects\Lapis-CPP\third_party. Never recursively delete a worktree or shared junction. All evidence paths below are relative to the lead unless otherwise specified. **E** means third_party\out\rc1. Outputs are local and ignored. Preserve E and third_party\out\functional-* including failed runs.

### Integrated work and evidence

* **Profiles and debugger** — 6f69503 adds stable user GUID keys alongside legacy numbered sets and indexes, active selection with unavailable-profile fallback to bundled tools or none, atomic replacement/removal and selection persistence, missing-entry recovery and refusal of damaged drivers. Compiler Options edits programs and directories. Replace resets flags and programs after confirmation. The bounded worker checks GCC/Clang family, target and version pairs only on explicit trust. Saved custom profiles are inspected without starting their programs. Local drive-rooted paths only, no semicolons or UNC. CompilerProfile.GdbPath shares explicit/default-only bundled fallback between status and debugger. WinLibs GDB 18.1 looked for Python modules under its build-time staging path. With an existing DOS alias and adjacent share\gdb passed explicitly, direct import reported 18.1 in a Unicode bundle. Integrated live debugging passed for both profiles on the private ASCII development layout, including breakpoints, evaluation, watches, CPU view, step, edits, save and process shutdown. Still exercise the actual add/replace picker and trust rejection, profile removal with open editors, and live debugging from the final Unicode extraction. E\profiles.log passed 64 checks including the no-probe canary. Also see rc-profiles\third_party\out\check-6.log.
* **Projects** — 829dcb2 and 6f69503 implement custom clean and sequential rebuild, compiler defaults for make, staged static archives, preservation of handwritten resource files and makefiles, Unicode tool invocation and nested output, template corrections and the active compiler label. Cancelling the destination keeps the old project open. E\projects.log and third_party\out\projects-dc9798ce passed 82 generation/safety, 9 Python (local Python 3.14), 40 GCC and 36 Clang checks with the compiler trees extracted from stream1 and a restricted PATH. Includes multi-file C/C++, actual execution, DLL import and static library linking, bitmap resources, OpenMP and custom make. In rc-projects\third_party\out, before3.log recorded eight failures, unicode1.log and unicode3.log isolated collect2 and make failures, after1.log showed a worker shutdown access violation despite exit 0. Harness drains callbacks. unicode-final.log, local-final.log and integrated rerun clean. WinLibs Unicode installation and LLVM GNU make Unicode working folders still depend on existing DOS aliases. GCC uses -no-canonical-prefixes. No guarantee for volumes without aliases, non-ASCII DLL basenames, cross-volume staging, arbitrary recipes, or CMake with Unicode compiler paths. Check Python interpreter selection in the live picker.
* **Visuals** — 55105ed embeds 16 existing assets, shared toolbar, project tree and project tab image indexes, file/folder mapping, accessible button captions and names, optional light/dark overrides, neutral fallback and cached LCL resolutions. No new branding. Python reuses a source bitmap. E\icons.log passed visibility, alpha, selected nodes and toolbar checks at 96/120/144/192/288 DPI in both modes. E\settings.log passed 19 checks. Real mixed-monitor transitions, keyboard navigation, Narrator, high contrast and operator artwork remain manual. An interim diagnostic-only icon run was blocked by automatic review. The committed test reads the actual alpha field and passed with assertions enforced.
* **Packaging and provenance** — 243e6f4756b627794936faeb72ad0965c7218276 adds scripts/windows-payload.v1.json and PortableArchive.cs. Pinned archive handles stay open through compression. No installed tool directory is copied. Keeps previous x86/x64 scope and all included vendor files including runtimes. Allows listed templates and pinned SDK notices, LLVM notice and formatter. ZIP uses ordinal order, fixed timestamps, per-file payload.sha256 and distribution.json. SHA256SUMS is external. Full size fell 160,975,264 bytes (23.4%) from candidate1. No bit-reproducibility claim. MSI package IDs vary. A short-lived authoring process fixed the stream1 cleanup lock. New runs remove only owned staging unless -KeepStage. Repeat-input, corrupt/missing-input and failure cleanup negative tests remain pending.
* **Installer** — 243e6f4 adds stable HKCU component key paths, uninstall-only empty product directory removal, versioned executable rows, maintenance-safe launch condition, database assertions and guest fixtures. See docs/INSTALLER-VALIDATION.md. Host-only static checks and fixture authoring passed. No approved disposable guest was used. Actual non-admin install, upgrade/downgrade, rollback, interrupted recovery, repair/reinstall, uninstall, shortcut, Open With behavior, Unicode profiles and settings preservation across real transactions are **unexecuted**.
* **Licensing and metadata** — docs/REDISTRIBUTION.md inventories components, notices, source assembly and open grants. Embedded Win64 application FileVersion 0.1.0.0, ProductVersion 0.1.0 and existing application/MSI icons. Optional -SignerThumbprint verifies pre-signed IDE/helper inputs. No certificates used, no signatures or matching source kits supplied. Require exact sources, license and artwork clearance, approved signing and retesting before redistribution. The extracted SDK itself has not been independently authenticated in this run.

### Current unsigned outputs from 6f69503

E\int.log records successful offline Win64 build in E\int before the integration commit, with the same application source. devcpp.exe is 6,869,504 bytes, SHA-256 D0B2D95A66429F8EF67F155AAA0C9143CCAEA710E05761C020345D001CD930A0, matching both extracted ZIP executables. ConsolePauser.exe is 257,536 bytes, BBCCA2C7F269EAC4207507827D2902E2AB8CC083E9AE937A0907AF4E13E73AB3. The previous third_party\out\Release is older. E\artifacts.csv records measured sizes and hashes including exploratory outputs. Both MSIs below are IDE-only.

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| dist\integration\Lapis++-0.1.0-win64-portable.zip | 527760901 | A49CA84D36E64B20D5846BFD1E233476A1BA10793B7855FFDE8EAB998637F41F |
| dist\integration\Lapis++-0.1.0-win64.msi | 4124672 | B039CC731BF6E24FE21D6BDBF5CDE3A30F5B8562B14D70D1ED5007CD235CDE5D |
| dist\integrated-ide\Lapis++-0.1.0-win64-portable-ide.zip | 3951160 | B17AB99D6FD047A05E18EBE59381E31F179617BD51A6C44329CBC412AD1AC6FE |
| dist\integrated-ide\Lapis++-0.1.0-win64.msi | 4124672 | AEF9E6753CE23F88EE0B14611CD9A15E74BFA384F9EA215986ED6F1A8D5C5030 |

* E\integrated-ide.log and E\verify-ide.log passed. third_party\out\pkg 東-0b3641fb, 72 file hashes and cabinet files, MSI structure, clean PATH, three launches per mode, unknown INI sentinel and explicit Unicode -c. Installed layout is simulated in a private copy. Launch evidence in third_party\out\launch-f60d70641c3549adb04c975b64ef1ae0 and launch-dbd2003b654e49509213b320436dd939.
* E\integration.log and E\verify-int.log passed. Full ZIP extraction in third_party\out\pkg 東-af8c2940, 28,525 extracted file hashes, MSI structure and all 72 cabinet files. Direct portable launch from that folder with a clean PATH found two compilers, opened Toolchain Setup, preserved settings and closed successfully. Both layouts passed all three startup scenarios. See third_party\out\launch-47a4fde52925428792adf396c30d82f8 and launch-70d7941e920443e8b49f692b75218423. Both verified portable extractions now contain disposable test settings. Do not reuse them as pristine verification inputs.
* **Earlier exploratory artifacts** dist\stream1 and dist\trial2 use the pre-integration 2754715 application plus VERSIONINFO in E\build. stream1 printed completion then failed cleanup due to an MSI handle. Preserve its partial sibling. E\verify1.log stopped at the unlisted-file assertion because direct GDB tests wrote 64 Python bytecode files into third_party\out\pkg 東-ee53ccb9 before verification finished. Do not use this extraction for pristine integrity checks. trial2 passed static and cleanup checks, E\trial2.log, E\verify2.log and third_party\out\pkg 東-1dc1cf5a. dist\vm1 holds test-only higher-version and deliberately failing databases authored from trial2, E\vm1.log. Never ship those. Prior candidate1, wind-down and all previous evidence below are retained.

### Regression status at stop

**Passed.** Core --toolchains passed 2,223 checks in third_party\out\functional-ab94689f\Core.log. EditorTests --toolchains passed with 638 PASS lines in functional-dfec2e85\EditorTests.log. These are ordinary functional tests, no qualification campaign. Unless prefixed with E, functional-* directories are under third_party\out. The actual development IDE used by the UI tests is third_party\out\rc-development\devcpp.exe copied from E\int. It uses the private test toolchains. Live GDB passed in functional-9e05a209\debug.log. All nine repeat fixtures in functional-e9a9b7fa\results.txt passed on hidden desktops, with per-case logs. They cover NewProject cancellation including keeping the prior project, overwrite refusal, creation, reopening, builds, search, formatting and settings, Dev legacy multi-file, CMake, options, theme, window, tools, external and diagnostics. Distinguish this from direct execution of debug and build scenarios inside the final portable extraction, which is pending.

**Failed attempts retained.** The first EditorTests compile in functional-ab94689f picked Free Vision Menus instead of LCL. The rerun fixed unit search order. In functional-9e05a209 the Windows PowerShell fixtures lacked Get-FileHash for NewProject, Dev, CMake and options, and theme expected the old Ready string. 4293348 restores the standard module path and recognizes onboarding without changing color thresholds. Window failed once on maximized state after full screen. The base passed in functional-3b301ebd, and the integrated repeat passed unchanged. Treat as intermittent until repeated without other load. No window implementation change was made. Earlier stream1 failures are detailed above. The first base export collided on case-only VCL icon names. E\base and base.zip are incomplete for this purpose.

**Interrupted or unexecuted.** No running suite was abandoned, no owned background job or subordinate remains. Wind-down deferred performance measurement, final packaged build/debug workflow matrix, DebugCMake, full optional integration matrix, operator UI checks and all real installer actions. No performance result or reproducibility guarantee. The prepared immutable base export E\ref.zip excludes unrelated Source/VCL. Its private build succeeded in E\ref\third_party\out\Release, log E\ref-build.log, devcpp.exe SHA-256 E80910C238C11AED60C8754D2857F623CCF60D922295D93F016941F50050AF35. Draft E\compare-release.ps1, SHA-256 6DA920DE1ECA204577D97BB005F4B5C0D1534B369AC4AF3598D0B7AD209EAC45, is preserved locally outside the committed tree. Syntax parsed, never executed. No uncommitted product patches.

### Resume here

**GO to start comprehensive product verification on this branch. NO-GO to distribute.** There is no known implementation prerequisite for starting verification. No accepted fix yet for the intermittent full-screen symptom. Unicode paths without short aliases remain a concrete compatibility limitation. Do not treat structural installer checks as transaction evidence.

1. **Automated first.** Use the existing final ZIP extraction for the live debug, Dev, NewProject and CMake cases below. Confirm C/C++ execution, GDB data, runtime DLL lookup and compiler switching with a clean PATH. Verify ANSI-sensitive logs against actual paths. Use the project suite against that extraction. Avoid running tests inside an extraction while its hash verifier is active. The UI development layout is the control. Repeat the window case in isolation. No need to redo detached implementation reviews.
2. **Engineering if reproduced.** Prioritize GNU tools on Unicode folders without usable short paths and CMake compiler paths, then any reproducible maximized-placement or worker shutdown failure. Keep trust explicit and scheduling bounded. Add corruption, missing dependency and staging-cleanup regression fixtures. Compare ZIP hashes using identical inputs before making any reproducibility claim. Avoid broad installer redesign until guest evidence is available.
3. **Performance.** Review the local draft, copy it back to tests/lazarus as below and run serially only when unrelated workers and builds are stopped. It compares fresh settings, two private compilers, alternating launches and three-second idle working set and private bytes. Keep raw data, evaluate any material regression and commit only after verifying the harness.
4. **Operator gates.** Follow docs/INSTALLER-VALIDATION.md with new fixtures from the latest installed extraction, a separate approved guest and disposable user. Check actual keyboard and Narrator flows, high contrast, mixed DPI, trust rejection, live Python interpreter selection and Unicode native debugging. Complete docs/REDISTRIBUTION.md including exact source archives, missing vendor notices, rights to existing icons and approved signing before any public distribution. No automatic downloads or signing.

PowerShell 7.3+ in the lead. Use new output names for any repeat. The existing private compiler copies are required for the functional Core and Editor suites. SDK and cache inputs remain read-only.

~~~powershell
Set-Location -LiteralPath 'C:\Users\jazco\Projects\Lapis-CPP\.worktrees\release'
git status -sb
git log -1 --format='%H %s'
git ls-remote origin refs/heads/lapis-release-engineering refs/heads/m8-wip
$deps = (Resolve-Path ../../third_party).Path
$sdk = "$deps\lazarus\sdk\{app}"
$e = 'third_party/out/rc1'
$app = 'third_party/out/pkg 東-af8c2940/Lapis++'
$python = 'C:\Users\jazco\AppData\Local\Python\pythoncore-3.14-64\python.exe'
./tests/lazarus/test-release-functional.ps1 -Dependencies $deps -Exe "$app/devcpp.exe" -Cases debug,Dev,NewProject,CMake,DebugCMake
./tests/lazarus/test-release-projects.ps1 -ThirdParty $deps -Toolchains -ToolchainRoot "$app/Toolchains" -Python $python
./tests/lazarus/test-release-functional.ps1 -Dependencies $deps -Exe third_party/out/rc-development/devcpp.exe -Cases window
# After review, run separately on an idle system
Copy-Item -LiteralPath "$e/compare-release.ps1" -Destination tests/lazarus/compare-release.ps1
./tests/lazarus/compare-release.ps1 -Base "$e/ref/third_party/out/Release/devcpp.exe" -Candidate "$e/int/devcpp.exe"
~~~

Rebuild only when needed. E\int holds the current application binaries. The old default Release folder is stale.

~~~powershell
$id = [guid]::NewGuid().ToString('N')
$bin = "third_party/out/build-$id"
./scripts/build-release.ps1 -Dependencies $deps -Output $bin
./tests/lazarus/test-toolchain-setup.ps1 -Sdk $sdk -Toolchains "$deps\toolchains"
./tests/lazarus/test-release-icons.ps1 -Dependencies $deps
./tests/lazarus/test-release-settings.ps1 -Sdk $sdk
./tests/lazarus/test-release-functional.ps1 -Dependencies $deps -Exe "$bin/devcpp.exe" -Cases Core,EditorTests
./scripts/make-release.ps1 -Dependencies $deps -Binaries $bin -Output "dist/ide-$id" -IdeOnly
./scripts/make-release.ps1 -Dependencies $deps -Binaries $bin -Output "dist/full-$id"
./tests/lazarus/test-release-package.ps1 -Directory "dist/ide-$id" -Launch
./tests/lazarus/test-release-package.ps1 -Directory "dist/full-$id" -Launch
./tests/lazarus/new-msi-fixtures.ps1 -Installed 'third_party/out/pkg 東-0b3641fb/installed' -Output "dist/guest-$id"
~~~

The last command uses the verified current IDE-only extraction. Substitute a fresh printed installed path for future builds. Keep the test databases separate. Do not run test-msi-disposable.ps1 on the operator host.

---

## Historical first session snapshot

## Controlled wind-down, 26 December 2026

**Development candidates only. Public release readiness is unproven.** No releases, registry installation, promotion, merge to M8, qualification campaign, graph requests, or dependency downloads were performed. Continue only on **lapis-release-engineering**. The authoritative M8_3A_BATON.md at the base says NO-GO. Leave its gate, worker, evidence, rules, worktrees, SDKs and junctions alone.

Remote origin is https://github.com/JaimeAzcona/Lapis-CPP.git. Remote heads verified during wind-down before this documentation commit:

| Ref | Exact commit |
| --- | --- |
| lapis-release-engineering, last implementation | 8157f2073823574d23376654625d6a2811625fd9 |
| m8-wip, unchanged base | ac1027bb3733595bacaa997f4ea00b721559da4f |

The closing handoff itself is a documentation-only commit. Resolve that changing tip with the commands below. The implementation hash above is the source of the final small packages. No uncommitted implementation patches remain. No test run was interrupted during wind-down. All three subordinate agents have finished. Their detached worktrees are clean and retained for evidence. No agent branches require merging.

| Worktree | Location | Detached source or active branch |
| --- | --- | --- |
| Lead | C:\Users\jazco\Projects\Lapis-CPP\.worktrees\release | lapis-release-engineering |
| Settings | C:\Users\jazco\Projects\Lapis-CPP\.worktrees\re-ui | 003d9111887d1b3adcf45178cdb9f879b21a094e |
| Toolchains | C:\Users\jazco\Projects\Lapis-CPP\.worktrees\re-tools | d6e713a65afea8a29c14fc241a218efbab3bc9ec |
| Projects | C:\Users\jazco\Projects\Lapis-CPP\.worktrees\re-project | e71d734777cb5dd51a7a4a79e39deb07ea89dc22 |

The independent M8 checkout at C:\Users\jazco\.codex\worktrees\m8-wip\Lapis-CPP is off limits. Never recursively delete any worktree containing shared junctions. Run all commands below in the lead worktree. Paths in this document are relative to it unless absolute.

## Implemented checkpoints

| Commit | Scope and design |
| --- | --- |
| 57e42dfa9e21267510f56129c78b4d9d7995e37b | scripts/build-release.ps1 calls the pinned FPC 3.2.2, windres and WinLibs C++ compiler against precompiled Lazarus 4.6 packages. Private units and executables, no SDK updates or machine-specific fpc.cfg paths. |
| a109514e4a70b7f3ea8b354cb0c42e0495aac968 | AppLayout, LclMain, FormatSupport and LclProjectOptions. Installed marker uses Unicode LOCALAPPDATA\Lapis++\config-lazarus. Portable and unmarked development builds keep existing config-lazarus beside the executable. Explicit -c wins. Packaged tools avoid development fallbacks. Portable Projects suggested on save. About shows actual settings and distribution. LapisPalette.rc embeds existing devcpp.ico and manifest. |
| 6ca84c96ace9375d4853579071cebf0cf7b7fb08 | LclOptions, LclShortcuts, LclPythonOptions, LclExternalTools. Ctrl+1 through Ctrl+6, Revert, file pickers, default project language, accessible controls, searchable shortcuts, atomic persistence and validation. |
| 22e3f739ce0d9699667c3db83ed364d576d35faa and 88c51c2e1a81ceb31342e54186e7dc9de8ac6ccc | CompilerProfile, ToolchainProbe, LclToolchainSetup and main form integration. First-launch status and Tools > Toolchain Setup for trusted custom GCC or Clang pairs, architecture, version and GDB checks. Manual probes run on a bounded worker. Existing bundled startup probes are bounded. Custom profiles restore without running the saved executable. Stable profile key plus legacy index. Python and language server file availability reuses existing optional paths. No additional server launch. Failed shortcut saves roll back live bindings. |
| dc21478ecc38db345590263a63d0761a8feb5684 and ceeb1885631746c9098b3b98a7c4b9348f86801b | LclNewProject, ProjectTemplates, LclMain, Templates, DevProject and LclBuild. Strict new destinations, standalone source option, categorized starters, multi-file C and C++, template fixes. Existing confirmed-replace API retained for compatibility. WinLibs ld mis-encoded Unicode names. Direct GCC builds now use relative arguments and privately stage Unicode executable names before a wide rename. |
| 6e8455e9b06ecbeac78e6c32397e476a1c1df3e6 | FpcFiles, ProjectTemplates, PythonProject and LclPythonFold. Shared CREATE_NEW writer, empty-folder requirement for new Python projects, partial write rollback, reusable extension check independent of SynEdit. Existing folders use File > Open Folder. |
| 8157f2073823574d23376654625d6a2811625fd9 | scripts/make-release.ps1 and new-lapis-msi.ps1, docs/WINDOWS-DISTRIBUTION.md, tests/lazarus/ReleaseCabinet.cs and test-release-package.ps1. Uses Windows Installer COM and makecab already on Windows, no new installer SDK. Native per-user MSI with Start menu shortcut, optional .dev Open With feature, upgrade and downgrade rules. No wildcard removal or settings components. ZIP can include bundled C/C++ tools. Existing Delphi NSIS and make-portable.ps1 workflows retained. |

Use git diff --name-status ac1027b..8157f20 for the complete file list including dedicated test programs and templates.

## Evidence and artifacts

All local outputs are ignored by git. Keep them. No binaries were pushed.

- **Latest** dist\wind-down\Lapis++-0.1.0-win64.msi (4,096,000 bytes) and dist\wind-down\Lapis++-0.1.0-win64-portable-ide.zip (5,037,190 bytes), with SHA256SUMS. Both are IDE-only and unsigned. Final build in third_party\out\Release includes devcpp.exe (SHA-256 E87BAF8AD4EAD1BB0505AE625FABA2A913939961AB4EC8767D4A74C216201C45) and ConsolePauser.exe. Build success was observed in console. No full compiler transcript was saved for the IDE build.
- **Passed** final hash verification, ZIP extraction, MSI database checks for scope and actions, extraction of all 70 cabinet files and shared payload comparison. See third_party\out\wind-down-package.log and third_party\out\pkg 東-1229f772. Earlier IDE-only set under dist\test unicode 東 also passed. The .partial-* siblings hold staging and cabinet logs, including after successful output. No automatic deletion.
- **Earlier full bundle** dist\candidate1\Lapis++-0.1.0-win64-portable.zip (688,736,165 bytes, SHA-256 E40CED1D57F66F8E03C7EAD9388588343028A9145BB0DBDC78CD4772615E48D1) and accompanying IDE-only MSI. This run finished normally. It used the application source at ceeb188, before the final Python starter changes, and the packaging scripts subsequently committed at 8157f20. Its devcpp.exe matches the earlier Unicode test build. Both artifact checksums and the ZIP index of 28,594 entries with required tool names passed, see third_party\out\wind-down-index.log. Full extraction, individual tool contents and launch from that archive remain unverified. Keep the separate staging area dist\candidate1.partial-4187ca574cec465c90692ea103980838. No interrupted packaging job or owned test process remains.
- **Passed** six hidden-desktop startup checks after integration of setup at 88c51c2. Portable and installed marker fixtures covered fresh startup, preservation of an unknown INI key, Unicode and spaces, explicit -c, opening and closing Toolchain Setup with no compiler. Evidence in third_party\out\launch-8752bbb9b5fe4e969690ce62ea082cc5 and launch-fa75d3082f6f4a9383b3afc16ecf1bdc. Earlier launch-0cd2df61d6f24eee90d653a2e5dbeba7 failed with Unicode LocalAppData. Fixed using GetEnvironmentVariableUTF8. These tests used isolated application copies, not an actual installed product. They predate final project edits.
- **Passed** integrated toolchain checks 27, settings checks 19 including synthetic 192 DPI bounds, with logs third_party\out\check-tools.log and check-settings.log. WinLibs GCC 16.2.0, GDB 18.1 and LLVM-MinGW Clang 23.1.7. Probe failures, stale paths, shortcut conflicts and failed saves exercised. Compiler warnings remain in logs.
- **Passed** third_party\out\check-starters.log and projects-5faaa637 on final application source. Missing template fallback, 78 generation and safety checks, 8 Python checks including actual Python 3.14 execution via TBuild, 14 GCC and 10 Clang checks. Eight representative single/multi-file C and C++ programs compiled and ran with spaces, accented and CJK paths. Includes forced failed builds preserving old targets. Earlier check-projects.log predates Python changes. Generation and reopening cover more templates than execution.
- **Resolved during development** sandbox windres startup failed, native build succeeded with execution approval. Initial Python fixture compilation hit a FindClose namespace collision and a SynEdit widget linkage issue. Both fixed and rerun. Initial MSI verification script emitted null COM results and failed before assertions. Fixed and rerun. No failed exploratory output should be treated as evidence of acceptance.
- **Unexecuted** actual MSI installation, upgrade, downgrade, rollback, repair, uninstall, optional registry entries and shortcut behavior. Static MSI inspection proves none of those workflows. No full Core/Editor/M8 suites. No live debugger session, language server integration, new project picker automation or screen reader tests. No measured startup or idle resource comparison. No qualification evidence produced.

## Reproduction and continuation

PowerShell on this host, with the existing cache as a read-only input. Use a fresh suffix for each package. Some native commands require sandbox approval. HiddenDesktop.cs is required for GUI runs.

```powershell
Set-Location -LiteralPath 'C:\Users\jazco\Projects\Lapis-CPP\.worktrees\release'
git status -sb
git log -1 --format='%H %s'
git ls-remote origin refs/heads/lapis-release-engineering refs/heads/m8-wip
$deps = (Resolve-Path ../../third_party).Path
$sdk = "$deps\lazarus\sdk\{app}"
./scripts/build-release.ps1 -Dependencies $deps
./tests/lazarus/test-release-projects.ps1 -ThirdParty $deps -Toolchains -Python 'C:\Users\jazco\AppData\Local\Python\pythoncore-3.14-64\python.exe'
./tests/lazarus/test-toolchain-setup.ps1 -Sdk $sdk -Toolchains "$deps\toolchains"
./tests/lazarus/test-release-settings.ps1 -Sdk $sdk
$out = "dist\ide-$([guid]::NewGuid().ToString('N'))"
./scripts/make-release.ps1 -Dependencies $deps -IdeOnly -Output $out
./tests/lazarus/test-release-package.ps1 -Directory $out -Launch
```

Omit -IdeOnly with a different fresh output for a full portable ZIP alongside the same IDE-only MSI. The script copies multiple GB. The -Launch fixture copies the IDE and selected resources, deliberately excluding toolchains. It does not verify a full bundle in place. Scripts use some fixed output names. Preserve current logs and avoid concurrent builds.

## Priority next steps and release blockers

1. Verify the pushed head and preserve the evidence. Exercise the latest small packages with the focused hidden launcher. Verify actual full ZIP extraction to a short, writable location and the packaged IDE with its bundled compilers in place. Check DLL discovery with a clean PATH. No extra language-server processes without explicit approval.
2. Validate MSI authoring and lifecycle only in a disposable VM or sandbox with a disposable user. Check double-click experience, non-admin and Unicode profile, actual shortcut, no default association changes, opted-in Open With and uninstall cleanup. Test two different version numbers, downgrade rejection, interrupted setup, failed upgrade rollback, reinstall, settings and project sentinels. Do not run msiexec on the operator host.
3. Verify picker interactions, trust confirmation, compiler switching after removing a set, version compatibility and live GDB. There is a 32-custom-profile cap and no removal UI. Check the new project dialogs end to end, cancellation, native debugger and existing project compatibility. Unicode compiler install paths, custom Makefiles, DLLs, CMake and resource-heavy targets remain unverified. Tests used installed local toolchains at ASCII paths.
4. Remaining visual work includes toolbar, project and folder icons, replacement artwork, dark/light asset choices and DPI checks. Only the existing executable icon, MSI icon, file icon payload and About changes were delivered. Check real keyboard, Narrator, high contrast and mixed DPI. No splash screen or new logo.
5. Before public distribution, validate toolchain provenance and licensing, corresponding sources, asset approvals, signatures and version metadata. Full packaging currently copies installed tool directories. Consider streaming verified pinned archives to reduce staging I/O and exclude local changes. This optimization is unimplemented. No bit-for-bit reproducibility claim. Preserve legacy workflows.
