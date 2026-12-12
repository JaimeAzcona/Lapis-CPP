# Drives a running devcpp.exe through Win32 messages, for the IDE acceptance tests
# (tests/ide/test-ide.ps1). It needs no keyboard focus: menu commands are sent as WM_COMMAND,
# text is read with WM_GETTEXT and list views through UI Automation. Only the process the tests
# start is touched.

if (-not ('LapisIde' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
public static class LapisIde {
    public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr lParam);
    [DllImport("user32.dll")] public static extern bool EnumChildWindows(IntPtr parent, EnumProc cb, IntPtr lParam);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr hWnd, out uint pid);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetClassName(IntPtr hWnd, StringBuilder sb, int max);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowText(IntPtr hWnd, StringBuilder sb, int max);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern IntPtr SendMessage(IntPtr hWnd, uint msg, IntPtr w, StringBuilder l);
    [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr hWnd, uint msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr hWnd, uint msg, IntPtr w, IntPtr l);
    [DllImport("user32.dll")] public static extern IntPtr GetMenu(IntPtr h);
    [DllImport("user32.dll")] public static extern int GetMenuItemCount(IntPtr m);
    [DllImport("user32.dll")] public static extern IntPtr GetSubMenu(IntPtr m, int pos);
    [DllImport("user32.dll")] public static extern uint GetMenuItemID(IntPtr m, int pos);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetMenuString(IntPtr m, uint item, StringBuilder sb, int max, uint flags);

    [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint access, bool inherit, uint pid);
    [DllImport("kernel32.dll")] static extern IntPtr VirtualAllocEx(IntPtr p, IntPtr addr, UIntPtr size, uint type, uint protect);
    [DllImport("kernel32.dll")] static extern bool VirtualFreeEx(IntPtr p, IntPtr addr, UIntPtr size, uint type);
    [DllImport("kernel32.dll")] static extern bool WriteProcessMemory(IntPtr p, IntPtr addr, byte[] buf, UIntPtr size, out UIntPtr written);
    [DllImport("kernel32.dll")] static extern bool ReadProcessMemory(IntPtr p, IntPtr addr, byte[] buf, UIntPtr size, out UIntPtr read);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll")] static extern bool IsWow64Process(IntPtr p, out bool wow);
    // Rows of a SysListView32 in another process ("col0 | col1 | ..."), via LVM_GETITEMTEXTW with a
    // buffer allocated in that process. Handles 32-bit (WOW64) and 64-bit targets.
    public static List<string> ListViewRows(IntPtr lv, int columns) {
        var rows = new List<string>();
        uint pid; GetWindowThreadProcessId(lv, out pid);
        IntPtr proc = OpenProcess(0x0008 | 0x0010 | 0x0020 | 0x0400, false, pid); // VM_OPERATION|VM_READ|VM_WRITE|QUERY_INFORMATION
        if (proc == IntPtr.Zero) return rows;
        bool wow; IsWow64Process(proc, out wow);
        bool target32 = wow || IntPtr.Size == 4;
        IntPtr mem = VirtualAllocEx(proc, IntPtr.Zero, (UIntPtr)4096, 0x1000 | 0x2000, 0x04);
        try {
            int count = (int)SendMessage(lv, 0x1004, IntPtr.Zero, IntPtr.Zero); // LVM_GETITEMCOUNT
            long textAddr = mem.ToInt64() + 512; const int cch = 1024;
            for (int i = 0; i < count; i++) {
                var cells = new List<string>();
                for (int c = 0; c < columns; c++) {
                    byte[] item = new byte[target32 ? 60 : 88];
                    BitConverter.GetBytes(1u).CopyTo(item, 0);   // mask = LVIF_TEXT
                    BitConverter.GetBytes(c).CopyTo(item, 8);    // iSubItem
                    if (target32) { BitConverter.GetBytes((uint)textAddr).CopyTo(item, 20); BitConverter.GetBytes(cch).CopyTo(item, 24); }
                    else { BitConverter.GetBytes(textAddr).CopyTo(item, 24); BitConverter.GetBytes(cch).CopyTo(item, 32); }
                    UIntPtr n; WriteProcessMemory(proc, mem, item, (UIntPtr)item.Length, out n);
                    SendMessage(lv, 0x1073, (IntPtr)i, mem); // LVM_GETITEMTEXTW
                    byte[] buf = new byte[cch * 2]; ReadProcessMemory(proc, (IntPtr)textAddr, buf, (UIntPtr)buf.Length, out n);
                    string t = Encoding.Unicode.GetString(buf); int z = t.IndexOf('\0'); cells.Add(z >= 0 ? t.Substring(0, z) : t);
                }
                rows.Add(string.Join(" | ", cells));
            }
        } finally { VirtualFreeEx(proc, mem, UIntPtr.Zero, 0x8000); CloseHandle(proc); }
        return rows;
    }
    // Selects exactly the given rows of a SysListView32 in another process (LVM_SETITEMSTATE with an
    // LVITEM written into that process; state and stateMask sit at the same offsets for 32 and 64 bit).
    public static void SelectListViewRows(IntPtr lv, int[] rows) {
        uint pid; GetWindowThreadProcessId(lv, out pid);
        IntPtr proc = OpenProcess(0x0008 | 0x0010 | 0x0020 | 0x0400, false, pid);
        if (proc == IntPtr.Zero) return;
        IntPtr mem = VirtualAllocEx(proc, IntPtr.Zero, (UIntPtr)4096, 0x1000 | 0x2000, 0x04);
        try {
            byte[] item = new byte[88]; UIntPtr n;
            BitConverter.GetBytes(0u).CopyTo(item, 12); BitConverter.GetBytes(3u).CopyTo(item, 16); // clear selected|focused
            WriteProcessMemory(proc, mem, item, (UIntPtr)item.Length, out n);
            SendMessage(lv, 0x102B, (IntPtr)(-1), mem); // LVM_SETITEMSTATE, all rows
            foreach (int r in rows) {
                BitConverter.GetBytes(3u).CopyTo(item, 12); BitConverter.GetBytes(3u).CopyTo(item, 16);
                WriteProcessMemory(proc, mem, item, (UIntPtr)item.Length, out n);
                SendMessage(lv, 0x102B, (IntPtr)r, mem);
            }
        } finally { VirtualFreeEx(proc, mem, UIntPtr.Zero, 0x8000); CloseHandle(proc); }
    }
    // Captions of the tabs of a SysTabControl32 (or TPageControl) in another process (TCM_GETITEMW)
    public static List<string> TabCaptions(IntPtr tc) {
        var caps = new List<string>();
        uint pid; GetWindowThreadProcessId(tc, out pid);
        IntPtr proc = OpenProcess(0x0008 | 0x0010 | 0x0020 | 0x0400, false, pid);
        if (proc == IntPtr.Zero) return caps;
        bool wow; IsWow64Process(proc, out wow);
        bool t32 = wow || IntPtr.Size == 4;
        IntPtr mem = VirtualAllocEx(proc, IntPtr.Zero, (UIntPtr)4096, 0x1000 | 0x2000, 0x04);
        try {
            long textAddr = mem.ToInt64() + 512; const int cch = 512;
            int count = (int)SendMessage(tc, 0x1304, IntPtr.Zero, IntPtr.Zero); // TCM_GETITEMCOUNT
            for (int i = 0; i < count; i++) {
                byte[] it = new byte[t32 ? 28 : 40]; UIntPtr n;
                BitConverter.GetBytes(1u).CopyTo(it, 0); // TCIF_TEXT
                if (t32) { BitConverter.GetBytes((uint)textAddr).CopyTo(it, 12); BitConverter.GetBytes(cch).CopyTo(it, 16); }
                else { BitConverter.GetBytes(textAddr).CopyTo(it, 16); BitConverter.GetBytes(cch).CopyTo(it, 24); }
                WriteProcessMemory(proc, mem, it, (UIntPtr)it.Length, out n);
                SendMessage(tc, 0x133C, (IntPtr)i, mem); // TCM_GETITEMW
                byte[] buf = new byte[cch * 2]; ReadProcessMemory(proc, (IntPtr)textAddr, buf, (UIntPtr)buf.Length, out n);
                string t = Encoding.Unicode.GetString(buf); int z = t.IndexOf('\0');
                caps.Add(z >= 0 ? t.Substring(0, z) : t);
            }
        } finally { VirtualFreeEx(proc, mem, UIntPtr.Zero, 0x8000); CloseHandle(proc); }
        return caps;
    }
    // Every item of a SysTreeView32 in another process, depth-first, as "  "*depth + text
    // (TVM_GETNEXTITEM, TVM_GETITEMW with a TVITEMW written into that process)
    public static List<string> TreeViewItems(IntPtr tv) {
        var items = new List<string>();
        uint pid; GetWindowThreadProcessId(tv, out pid);
        IntPtr proc = OpenProcess(0x0008 | 0x0010 | 0x0020 | 0x0400, false, pid);
        if (proc == IntPtr.Zero) return items;
        bool wow; IsWow64Process(proc, out wow);
        bool t32 = wow || IntPtr.Size == 4;
        IntPtr mem = VirtualAllocEx(proc, IntPtr.Zero, (UIntPtr)4096, 0x1000 | 0x2000, 0x04);
        try {
            long textAddr = mem.ToInt64() + 512; const int cch = 1024;
            Action<IntPtr, int> walk = null;
            walk = (h, depth) => {
                while (h != IntPtr.Zero) {
                    byte[] it = new byte[t32 ? 40 : 56]; UIntPtr n;
                    BitConverter.GetBytes(1u).CopyTo(it, 0);   // TVIF_TEXT
                    if (t32) { BitConverter.GetBytes((uint)h.ToInt64()).CopyTo(it, 4); BitConverter.GetBytes((uint)textAddr).CopyTo(it, 16); BitConverter.GetBytes(cch).CopyTo(it, 20); }
                    else { BitConverter.GetBytes(h.ToInt64()).CopyTo(it, 8); BitConverter.GetBytes(textAddr).CopyTo(it, 24); BitConverter.GetBytes(cch).CopyTo(it, 32); }
                    WriteProcessMemory(proc, mem, it, (UIntPtr)it.Length, out n);
                    SendMessage(tv, 0x113E, IntPtr.Zero, mem); // TVM_GETITEMW
                    byte[] buf = new byte[cch * 2]; ReadProcessMemory(proc, (IntPtr)textAddr, buf, (UIntPtr)buf.Length, out n);
                    string t = Encoding.Unicode.GetString(buf); int z = t.IndexOf('\0');
                    items.Add(new string(' ', depth * 2) + (z >= 0 ? t.Substring(0, z) : t));
                    walk(SendMessage(tv, 0x110A, (IntPtr)4, h), depth + 1); // TVGN_CHILD
                    h = SendMessage(tv, 0x110A, (IntPtr)1, h);               // TVGN_NEXT
                }
            };
            walk(SendMessage(tv, 0x110A, IntPtr.Zero, IntPtr.Zero), 0);      // TVGN_ROOT
        } finally { VirtualFreeEx(proc, mem, UIntPtr.Zero, 0x8000); CloseHandle(proc); }
        return items;
    }
    [DllImport("user32.dll", CharSet = CharSet.Unicode, EntryPoint = "SendMessageW")] public static extern IntPtr SendMessageStr(IntPtr hWnd, uint msg, IntPtr w, string l);
    // Replaces the whole text of a window (WM_SETTEXT; Windows marshals the string across processes)
    public static void SetText(IntPtr h, string text) { SendMessageStr(h, 0x000C, IntPtr.Zero, text); }
    // Text of status bar part 'index' of a msctls_statusbar32 in another process (SB_GETTEXTW)
    public static string StatusBarText(IntPtr sb, int index) {
        uint pid; GetWindowThreadProcessId(sb, out pid);
        IntPtr proc = OpenProcess(0x0008 | 0x0010 | 0x0020 | 0x0400, false, pid);
        if (proc == IntPtr.Zero) return null;
        IntPtr mem = VirtualAllocEx(proc, IntPtr.Zero, (UIntPtr)4096, 0x1000 | 0x2000, 0x04);
        try {
            int len = (int)SendMessage(sb, 0x040C, (IntPtr)index, IntPtr.Zero) & 0xFFFF; // SB_GETTEXTLENGTHW
            if (len > 2000) len = 2000;
            SendMessage(sb, 0x040D, (IntPtr)index, mem); // SB_GETTEXTW
            byte[] buf = new byte[(len + 1) * 2]; UIntPtr n;
            ReadProcessMemory(proc, mem, buf, (UIntPtr)buf.Length, out n);
            string t = Encoding.Unicode.GetString(buf); int z = t.IndexOf('\0'); return z >= 0 ? t.Substring(0, z) : t;
        } finally { VirtualFreeEx(proc, mem, UIntPtr.Zero, 0x8000); CloseHandle(proc); }
    }
    public static string Cls(IntPtr h) { var sb = new StringBuilder(256); GetClassName(h, sb, 256); return sb.ToString(); }
    public static string Title(IntPtr h) { var sb = new StringBuilder(1024); GetWindowText(h, sb, 1024); return sb.ToString(); }
    // Full text of an edit/memo control (WM_GETTEXTLENGTH + WM_GETTEXT)
    public static string Text(IntPtr h) {
        int n = (int)SendMessage(h, 0x000E, IntPtr.Zero, IntPtr.Zero);
        var sb = new StringBuilder(n + 1); SendMessage(h, 0x000D, (IntPtr)(n + 1), sb); return sb.ToString();
    }
    // Visible top-level windows of a process: "hwnd|class|title"
    public static string[] TopWindows(uint pid) {
        var r = new List<string>();
        EnumWindows((h, l) => { uint p; GetWindowThreadProcessId(h, out p);
            if (p == pid && IsWindowVisible(h)) r.Add(h.ToInt64() + "|" + Cls(h) + "|" + Title(h)); return true; }, IntPtr.Zero);
        return r.ToArray();
    }
    // All descendants of a window: "hwnd|class|title"
    public static string[] Children(IntPtr parent) {
        var r = new List<string>();
        EnumChildWindows(parent, (h, l) => { r.Add(h.ToInt64() + "|" + Cls(h) + "|" + Title(h)); return true; }, IntPtr.Zero);
        return r.ToArray();
    }
    // Menu items as "Top > Sub > Item=id" (captions without '&' and shortcut text)
    public static List<string> MenuItems(IntPtr menu, string prefix) {
        var r = new List<string>(); int n = GetMenuItemCount(menu);
        for (int i = 0; i < n; i++) {
            var sb = new StringBuilder(256); GetMenuString(menu, (uint)i, sb, 256, 0x400);
            string cap = sb.ToString().Replace("&", ""); int tab = cap.IndexOf('\t'); if (tab >= 0) cap = cap.Substring(0, tab);
            IntPtr sub = GetSubMenu(menu, i);
            if (sub != IntPtr.Zero) r.AddRange(MenuItems(sub, prefix + cap + " > "));
            else r.Add(prefix + cap + "=" + GetMenuItemID(menu, i));
        }
        return r;
    }
}
'@
}

function Get-IdeMainWindow([System.Diagnostics.Process]$Process) {
    $Process.Refresh()
    $w = [LapisIde]::TopWindows([uint32]$Process.Id) | Where-Object { ($_ -split '\|')[1] -eq 'TMainForm' } | Select-Object -First 1
    if ($w) { [IntPtr][long](($w -split '\|')[0]) } else { [IntPtr]::Zero }
}

function Get-IdeMenuItems([IntPtr]$Main) {
    if ($Main -eq [IntPtr]::Zero) { throw 'No IDE main window' }
    [LapisIde]::MenuItems([LapisIde]::GetMenu($Main), '')
}

# Sends the menu command whose path matches $Pattern (regex on "Top > Sub > Item")
function Invoke-IdeMenu([IntPtr]$Main, [string]$Pattern) {
    $item = Get-IdeMenuItems $Main | Where-Object { ($_ -replace '=\d+$', '') -match $Pattern } | Select-Object -First 1
    if (-not $item) { throw "No menu item matches '$Pattern'" }
    $id = [int]($item -replace '^.*=', '')
    [void][LapisIde]::PostMessage($Main, 0x0111, [IntPtr]$id, [IntPtr]::Zero)   # WM_COMMAND
    $item
}

# Text of every memo/edit control under the main window, by component class
function Get-IdeControlTexts([IntPtr]$Main, [string]$Class = 'TMemo') {
    if ($Main -eq [IntPtr]::Zero) { throw 'No IDE main window' }
    [LapisIde]::Children($Main) | Where-Object { ($_ -split '\|')[1] -eq $Class } |
        ForEach-Object { [LapisIde]::Text([IntPtr][long](($_ -split '\|')[0])) }
}

# Rows of every list view (TListView) under the main window: "col0 | col1 | ..."
function Get-IdeListRows([IntPtr]$Main, [int]$Columns = 4) {
    if ($Main -eq [IntPtr]::Zero) { throw 'No IDE main window' }
    [LapisIde]::Children($Main) | Where-Object { ($_ -split '\|')[1] -eq 'TListView' } |
        ForEach-Object { [LapisIde]::ListViewRows([IntPtr][long](($_ -split '\|')[0]), $Columns) }
}

# Text of a status bar panel of the main window
function Get-IdeStatusText([IntPtr]$Main, [int]$Panel) {
    if ($Main -eq [IntPtr]::Zero) { throw 'No IDE main window' }
    $sb = [LapisIde]::Children($Main) | Where-Object { ($_ -split '\|')[1] -eq 'TStatusBar' } | Select-Object -First 1
    if (-not $sb) { return $null }
    [LapisIde]::StatusBarText([IntPtr][long](($sb -split '\|')[0]), $Panel)
}

# The editor control (SynEdit) of the active file
function Get-IdeEditorWindow([IntPtr]$Main) {
    if ($Main -eq [IntPtr]::Zero) { throw 'No IDE main window' }
    $all = [LapisIde]::Children($Main) | Where-Object { ($_ -split '\|')[1] -like 'TSynEdit*' }
    $vis = $all | Where-Object { [LapisIde]::IsWindowVisible([IntPtr][long](($_ -split '\|')[0])) } | Select-Object -First 1
    if ($vis) { [IntPtr][long](($vis -split '\|')[0]) } else { [IntPtr]::Zero }
}

Export-ModuleMember -Function Get-IdeStatusText, Get-IdeEditorWindow, Get-IdeMainWindow, Get-IdeMenuItems, Invoke-IdeMenu, Get-IdeControlTexts, Get-IdeListRows
