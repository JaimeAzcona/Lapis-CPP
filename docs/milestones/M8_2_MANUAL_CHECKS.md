# M8.2 · Manual acceptance checks

**The operator confirmed all five retest checks on build `a9e3cab` on 2026-12-23.** The first round, on `e08ebee`, had found real defects, which `a9e3cab` fixes. Everything marked Pass here was reported by the operator. Nothing is inferred from an automated test.

## Retest · build `a9e3cab`

| Check | Result | What the operator confirmed |
|---|---|---|
| 1 Views and files | **Pass** | **Source** shows the editor again without closing Spiderweb. A double-click on `helper.cpp` in the graph opens it. Double-clicks in the project tree activate the right editor. Ctrl+O opens a file or activates its tab |
| 2 Terminal | **Pass**, AltGr not tested | Characters arrive, and `echo hello` runs in both views. Hiding the terminal does not disturb Spiderweb |
| 3 Hidden source | **Pass** | Ctrl+Shift+I, Ctrl+R, F3, F4, typing `abc`, Delete and Ctrl+V on the graph changed no source and opened no dialog |
| 4 Screen reader | **Pass** | Narrator announces nodes on the arrow keys, without whole paths. Space announces the membership, such as "App contains main.cpp" |
| 5 Appearance | **Pass** at 100% and 175% | No white menu strip, dark tab arrows at 175%, a clearer search hint, both themes good. Dragging nodes works. **Reset layout** restores the positions and keeps the zoom. **Fit all** reframes the graph |

**Earlier results that still count.** These were confirmed on `e08ebee` and not repeated on `a9e3cab`:

- Gutter breakpoints with physical clicks, in C++ and Python.
- Opening the graph feels responsive.
- 150% scaling. The light theme was not checked at 150%.

**Not tested by a person:**

- AltGr characters in the terminal. An automated test covers which keys pass.
- 200% scaling, which this display does not offer. Only a simulated 200% has been tested.

**Observed, deferred.** Clicking an empty part of the graph does not clear the selection. This is a refinement for later Spiderweb work and does not reopen M8.2.

**Observed, cause not established.** In the first round `main.cpp` appeared twice. Two different files with one name are the likely explanation, but that was inferred from the profile history and never shown to be the cause. A duplicate document was not demonstrated either.

## First round · build `e08ebee` · superseded where retested

| Check | Result | What was found |
|---|---|---|
| 1 Terminal | **Fail** | Letters did not arrive in either view. Enter did |
| 2 Hidden source | **Blocked** | **Source** showed a blank editor, so the file could not be inspected |
| 3 Mouse | Partial pass | Everything worked except opening a file, which led to the blank editor |
| 4 Gutter | Pass | C++ and Python |
| 5 Opening | Pass | |
| 6 Screen reader | Partial pass | Space was not announced, and names included the full path |
| 7 Scaling and themes | Partial pass | Good at 100%, 150% and 175%. 200% was not offered. Light was not checked at every scale. White strip in the dark menu bar, white tab arrows at 175%, faint search hint |

## Retest steps

Run this in PowerShell from `C:\Users\jazco\.codex\worktrees\m8-wip\Lapis-CPP`:

```powershell
& .\third_party\out\IDE\devcpp.exe -c "$pwd\third_party\out\m82\manual\profile" "$pwd\third_party\out\m82\manual\demo\Manual.dev"
```

`main.cpp` opens. Its line `int   total` has extra spaces on purpose. Do not use the Git panel.

### 1. Views and files

1. Choose **View > Spiderweb**, then click **Source** above the editor. Do this three times.
2. Show the graph and double-click `helper.cpp` in it.
3. Double-click `main.cpp` in the project tree on the left. Show the graph, then double-click `helper.cpp` in the tree.
4. Show the graph and open `check.py` with Ctrl+O.

**Pass:** each time you see the text of the right file and can type in it at once. The **Source** and **Spiderweb** buttons stay above the editor, and no file gets a second tab.

### 2. Terminal

1. Show the graph and press Ctrl+` until the terminal has opened. Click in it, type `echo hello` and press Enter.
2. Click **Source** and do the same again.
3. If your keyboard has AltGr, type `@` or `\` with it.

**Pass:** the characters appear as you type and `hello` is printed, in both views.

### 3. Hidden source

1. Click in `main.cpp`, show the graph and click an empty part of it.
2. Press Ctrl+Shift+I, Ctrl+R, F3 and F4, one at a time. Type `abc`, then press Delete and Ctrl+V.
3. Click **Source**.

**Pass:** no dialog opened. `int   total` still has its extra spaces, nothing was added or removed, there is no breakpoint, and the tab has no `*`.

### 4. Screen reader

1. Start Narrator with Ctrl+Win+Enter, show the graph and press Tab until you reach the canvas.
2. Press the arrow keys, then Space. Turn Narrator off with Ctrl+Win+Enter.

**Pass:** an arrow key reads a short phrase such as "helper.cpp, file in Library". Space reads the membership, such as "Library contains helper.cpp". No full path is read without asking.

### 5. Appearance

1. In the dark theme, show the graph and look at the menu bar right of **Help**, and at the hint in the search box.
2. Make the window narrow until arrows appear beside the tabs.
3. Choose **View > Lapis++ Light** and look at the graph, at 100% and at 175% scaling.

**Pass:** no white strip, dark arrows, a readable hint, and nothing cut off in the light theme.
