# M8.2 · Manual acceptance checks

The operator did the first round on build `e08ebee`. It found real defects. They are fixed in `a9e3cab`, and this page now holds the first results and a short retest. **Nothing below counts as passed until the operator confirms it.**

## First round · build `e08ebee`

| Check | Result | What was found |
|---|---|---|
| 1 Terminal | **Fail** | Letters did not arrive in either view. Enter did |
| 2 Hidden source | **Blocked** | **Source** showed a blank editor, so the file could not be inspected |
| 3 Mouse | Partial pass | Everything worked except opening a file, which led to the blank editor |
| 4 Gutter | Pass | C++ and Python |
| 5 Opening | Pass | |
| 6 Screen reader | Partial pass | Space was not announced, and names included the full path |
| 7 Scaling and themes | Partial pass | Good at 100%, 150% and 175%. 200% was not offered. Light was not checked at every scale. White strip in the dark menu bar, white tab arrows at 175%, faint search hint |

## Retest · about 10 minutes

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

200% scaling is not offered on this display. Only a simulated 200% has been tested.

### Retest result

| Check | Result | Note |
|---|---|---|
| 1 Views and files | | |
| 2 Terminal | | |
| 3 Hidden source | | |
| 4 Screen reader | | |
| 5 Appearance | | |
