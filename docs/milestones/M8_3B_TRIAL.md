# M8.3b · A week of ordinary use

**For the operator. Nothing here has been done yet.** Item 12 of the [acceptance contract](M8_ACCEPTANCE.md) asks for about a week of ordinary use on at least three real projects. No automated test replaces it. Only what you report counts as passed.

## Start

**The candidate of M8.3b is already built:** `third_party/out/SpiderPreview-M8.3b/devcpp.exe`, a copy of the preview of `28c411c`, whose program source is that of `cb9f5ac`. SHA-256 `2bc105bef073a0da21e5f1d382b14ed47af81a5231eeedd96b04a99b300ca177`. The original is in `third_party/out/SpiderPreview` until the script below builds there again.

The branch now also contains M8.4. This command builds what is checked out, so today it gives the newer program with the additional views. Note in the record which commit you used:

```powershell
powershell -ExecutionPolicy Bypass -File scripts/build-spider-preview.ps1 -Start
```

- The program is `third_party/out/SpiderPreview/devcpp.exe`. The commit is in `commit.txt` beside it.
- It has its own settings, so an installed Lapis++ keeps its own. Both language servers are switched on.
- **This is a test build.** Ordinary builds have no part of semantic discovery. Keep your projects under version control during the week.

## Use

Work as usual, with a C, a C++ and a Python project among the three. Several times a day, open **View > Spiderweb**, put the cursor on a function and press **Analyze symbol at cursor**.

| Text in the list | Meaning |
| --- | --- |
| direct use, validated with its settings | The code at this place names this function. It does not say that a call happens. **A wrong one is the most serious problem there is.** |
| possible call, not validated | The language server says so. Nobody checked it. |
| Not fully known | What was not asked, not answered or refused, with the reason |

## Watch for

1. **A validated use that is wrong.** Open the line and compare.
2. **Hitches** while typing, scrolling, switching tabs or resizing with the graph open. Do they stop when Spiderweb is closed?
3. **Old results** after an edit, a save, or a change from outside such as `git checkout`.
4. **Completion, diagnostics or go to definition** that fail or come late.
5. **An analysis that does not end,** or an exit that takes long. After the exit no `clangd.exe` or `node.exe` of this program should remain.
6. **Memory** of `devcpp.exe` in the evening against the morning.
7. **Your files.** After a build or *Clean*, no file that you wrote may be missing or changed.

## Known limits, no need to report

- Validated uses exist only inside of one open file. In Python few are validated, mostly plain functions and `self.name()`.
- Constructors, operators and names in templates stay reports in C++.
- While any C or C++ file is unsaved, uses in the others are not validated. Save it and analyze again.
- Reports into a closed file that another program changed are shown as outdated. Open the file for the new place.
- Two programs with functions of the same name can confuse clangd across files. The list says so.
- A library of somebody else named `lib<name>.a` in the output folder of project `<name>` is overwritten by the build. Give it another name.

## Record

One line for each day and each problem is enough.

| Date | Commit | Project and language | Hours | Problem, with file and line, or "none" |
| --- | --- | --- | --- | --- |
| | | | | |

At the end: which three projects, any wrong validated use, any lost work, and whether you would leave it switched on.
