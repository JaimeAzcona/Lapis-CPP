# M8.2 · Manual acceptance checks

These seven checks need a person. None has been done or confirmed. Allow about 25 minutes. Record **pass**, **fail** or **not done** for each, with a short note on anything odd.

## Setup

Run this in PowerShell from `C:\Users\jazco\.codex\worktrees\m8-wip\Lapis-CPP`. It opens the final product build, `e08ebee`, on a small project, with separate settings.

```powershell
& .\third_party\out\IDE\devcpp.exe -c "$pwd\third_party\out\m82\manual\profile" "$pwd\third_party\out\m82\manual\demo\Manual.dev"
```

- `main.cpp` opens. Its line `int   total` has extra spaces on purpose, so any formatting is easy to see.
- Do not use the Git panel. The sample folder is inside this repository.
- "Show the graph" means **View > Spiderweb**. The **Source** and **Spiderweb** tabs above the editor area switch views.

## 1. Terminal beside the graph

1. Show the graph. Press Ctrl+` once or twice until the terminal has opened.
2. Click in the terminal, type `echo hello` and press Enter.
3. Press Ctrl+` to hide the terminal, then again to show it.

**Pass:** the graph stays visible throughout, `hello` is printed, the typing goes only to the terminal, and no error appears.

## 2. Hidden source stays unchanged

1. Click `main.cpp` in the editor, then show the graph and click an empty part of it.
2. Press Ctrl+Shift+I, Ctrl+R, F3 and F4, one at a time.
3. Type `abc`, then press Delete and Ctrl+V.
4. Click the **Source** tab.

**Pass:** no dialog opened. `int   total` still has its extra spaces, no text was added or removed, there is no breakpoint, and the file is not marked as changed.

## 3. Mouse on the graph

1. Show the graph. Click a file, then a folder.
2. Drag an empty area to pan.
3. Turn the wheel both ways with the pointer over a file.
4. Drag a file to a new place, then click **Reset layout**.
5. Double-click `helper.cpp`.

**Pass:** each click highlights the item and describes it at the lower right. Panning follows the pointer. Zoom keeps the item under the pointer. The dragged file stays where you drop it until the reset. The double-click opens `helper.cpp` in Source.

## 4. Breakpoints in the gutter

1. In `main.cpp`, click the gutter beside the `return` line. Click it again.
2. Open `check.py` from the same folder with Ctrl+O. Do the same beside `total = a + b`.

**Pass:** in both files the first click shows a breakpoint on that line and the second removes it.

## 5. Opening on screen

1. Click **Close Spiderweb**, then choose **View > Spiderweb**. Do this ten times and watch the editor area.
2. On two of them, click a file as soon as the structure appears.

**Pass:** the structure appears first and the controls follow at once, including the **Source** and **Spiderweb** tabs above it. No blank or half-drawn area stays on screen, and the early click selects the file.

## 6. Screen reader

1. Start Narrator with Ctrl+Win+Enter, and show the graph.
2. Press Tab through the toolbar, the grouping box, the search box, the results and the canvas.
3. On the canvas, press the arrow keys, then Space.
4. Turn Narrator off with Ctrl+Win+Enter.

**Pass:** every button is read by its caption. The others are read as "Group structure by", "Find files by name or path", "Spiderweb results" and "Workspace structure". Each arrow key reads the newly selected item, and Space reads the membership edge. Tab reaches every control and leaves each one.

## 7. Display scaling and themes

1. Note your current value in Windows **Settings > System > Display > Scale**.
2. Set 100%, close and reopen the IDE with the setup command, and show the graph.
3. Look at it in **View > Lapis++ Light** and **View > Lapis++ Dark**.
4. Repeat at 150% and 200%, then restore your own value.

**Pass:** at each scale and in both themes, no button or label is cut off, text is sharp and readable, and the results list shows at least three rows.

## Result

| Check | Result | Note |
|---|---|---|
| 1 Terminal | | |
| 2 Hidden source | | |
| 3 Mouse | | |
| 4 Gutter | | |
| 5 Opening | | |
| 6 Screen reader | | |
| 7 Scaling | | |
