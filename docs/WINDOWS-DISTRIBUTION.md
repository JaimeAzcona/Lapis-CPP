# Lapis++ for Windows x64

Local development candidate. The packages are unsigned. Do not redistribute.

## Start here

* **Installer** runs for your account. It installs the IDE under %LOCALAPPDATA%\Programs\Lapis++ and adds a Start menu shortcut. Use Tools > Toolchain Setup to select a trusted MinGW GCC or LLVM-MinGW compiler. The MSI contains no compiler. Use Windows Installed apps to uninstall. Settings stay under %LOCALAPPDATA%\Lapis++\config-lazarus. Keep projects outside the application folder.
* **Portable** includes GCC, GDB, LLVM-MinGW, clangd, CMake and Ninja. The smaller portable-ide variant uses your own compiler. Extract the entire ZIP to a short, writable path. Open Lapis++\devcpp.exe. Keep lapis-portable.txt and config-lazarus alongside it. Move the entire folder together. To upgrade, close the IDE, extract into a fresh folder and copy your backed-up config-lazarus and Projects folders separately. Never extract over an existing project.
* **Other settings location** works in both editions. Launch devcpp.exe -c "D:\My settings". Help > About shows the actual settings file.
* **File associations** are unchanged by default. For an optional Open With entry for .dev projects, install with msiexec /i "Lapis++-0.1.0-win64.msi" ADDLOCAL=IDE,OpenWith. No system PATH changes are required.

Open Tools > Toolchain Setup for file availability and an optional compiler and debugger version check. Use File > New Project for a console program, standalone source or multi-file starter. Choose a fresh destination. Press F11 to compile and run. Configure keyboard shortcuts and external tools from Tools. In Environment Options, Ctrl+1 through Ctrl+6 select categories. Revert undoes edits since opening the dialog.

For Python use File > New Python Project in an empty folder, or save a Python script. Use Tools > Python Interpreter to select your own Python 3. Pyright, Node and debugpy are optional and not bundled. No automatic downloads are required.

## Components and notices

Lapis++ is derived from Embarcadero, Orwell and Bloodshed Dev-C++. GPL version 2 or later, see COPYING.txt.
Built with Lazarus 4.6 and Free Pascal 3.2.2. See licenses for the LCL and LazUtils modified LGPL terms and FPC runtime and FCL terms.
SynEdit and SynHighlighterCpp use the GPL v2 or later option. Copyright 1998 Martin Waldenburg. Original C++ highlighter by Michael Trier. See SynEdit-Contributors.txt. TRegExpr copyright 1999-2004 Andrey V. Sorokin, modified LGPL option. Project JEDI API bindings include Microsoft and Marcel van Brakel copyrights, LGPL option.
clang-format 12.0.0 from Dev-C++ uses Apache-2.0 with LLVM exceptions. See licenses\llvm-mingw-LICENSE.txt.

Full portable edition also contains the following tools.

* [WinLibs GCC, GDB, GNU make and binutils](https://github.com/brechtsanders/winlibs_mingw) under GPL-3.0 with applicable GCC runtime exception. MinGW-w64 runtime under ZPL and public domain, GDB Python runtime under PSF.
* [LLVM-MinGW](https://github.com/mstorsjo/llvm-mingw) under Apache-2.0 with LLVM exceptions. See Toolchains\llvm-mingw\LICENSE.TXT.
* [CMake](https://github.com/Kitware/CMake) under BSD-3-Clause with additional libraries under their respective licenses. See Tools\cmake\doc\cmake.
* [Ninja](https://github.com/ninja-build/ninja) under Apache-2.0.

Supply corresponding sources and complete the component and artwork license review before public distribution.
