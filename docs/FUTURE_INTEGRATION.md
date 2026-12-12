# Future integration (Doitall): architecture notes only

Lapis++ may later work with **Doitall**, an external desktop assistant. **Nothing here is
implemented**, and nothing should be until that work is scheduled. Lapis++ has no LLM, chatbot, AI
sidebar, model provider, API key or network service, and must not gain one as part of the
modernization.

This file records where Lapis++'s operations live today, so that later work can call those
operations without going through UI event handlers. The aim is the separation the modernization
wants anyway: *an operation is a method you can call, not a button click*.

## Current integration points

| Capability | Where it lives now | Coupling to fix (when touched anyway) |
|---|---|---|
| Compile / build | `TMainForm.actCompileExecute` → `PrepareForCompile` → `TCompiler.Compile` (`main.pas`, `Compiler.pas`) | `PrepareForCompile` (UI: saves editors, opens the log sheet, sets PATH) decides the target. Move target selection and PATH setup into `TCompiler`. |
| Run, compile & run, rebuild, clean, syntax check | `TCompiler.Run/RebuildAll/Clean/CheckSyntax` | `TCompiler` calls `MainForm.*` directly (`UpdateAppTitle`, `actCompRunExecute`, message boxes). Replace with events. |
| Abort a build | `TCompiler.AbortThread` | Only sets a flag (see Phase 3: Job Objects). |
| Build output and diagnostics | `TCompiler.OnLogEntry/OnOutput/OnResOutput/OnCompEnd/OnCompSuccess` events; `ErrorCount`, `WarningCount` | Already event-based. Diagnostics are passed as untyped strings (`line, col, file, message`). A typed `TDiagnostic` record would serve the UI, clangd and any outside caller. |
| Compiler configuration | `devCompilerSets` (`devCFG.pas`): `CompilationSet`, `Sets[]`, options | UI-independent, except that `Validate` shows a `MessageDlg`. |
| Open documents and active editor | `TEditorList` (`EditorList.pas`): `GetEditor`, `Editors[]`, `PageCount`, `FileIsOpen`, `GetEditorFromFileName` | `TEditor` wraps SynEdit. Text, selection and caret are available through `TEditor.Text` (a `TSynEdit`). |
| Open a file or project | `TMainForm.OpenFile`, `OpenProject`, `OpenFileProject` | Lives on the form. |
| Project structure | `TProject` (`Project.pas`): `Units`, `Options`, `Folders` | Mostly UI-free; it updates the project tree view directly. |
| Language intelligence | `TCppParser` (`Source/VCL/ClassBrowsing`), later the clangd client (Phase 2) | The parser runs on the UI thread. |
| Debugger state | `TDebugger` (`Debugger.pas`): breakpoints, watches; `TDebugReader` output | Commands are raw GDB text (`SendCommand`). GDB/MI (Phase 6) gives structured state. |

## Rules for future work

- Each new feature (clangd, CMake, vcpkg, Git) adds an operation class with methods and events.
  The form only wires those to actions.
- Do not add an IPC server, a plugin framework or an extra abstraction layer "for Doitall" before
  the integration is designed. When it is designed, it should be a thin, local-only, opt-in layer
  over the operations above, and it should ask the user to confirm source edits and build actions.
