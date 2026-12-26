// Read the MSI's embedded cabinet without starting an installation or registering a product.
using System;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;

public static class ReleaseCabinet {
    [DllImport("msi.dll", CharSet=CharSet.Unicode)] static extern uint MsiOpenDatabase(string path, IntPtr mode, out uint db);
    [DllImport("msi.dll", CharSet=CharSet.Unicode)] static extern uint MsiDatabaseOpenView(uint db, string sql, out uint view);
    [DllImport("msi.dll")] static extern uint MsiViewExecute(uint view, uint record);
    [DllImport("msi.dll")] static extern uint MsiViewFetch(uint view, out uint record);
    [DllImport("msi.dll")] static extern uint MsiRecordReadStream(uint record, uint field, [Out] byte[] buffer, ref uint length);
    [DllImport("msi.dll")] static extern uint MsiCloseHandle(uint handle);

    static void Check(uint status) {
        if (status != 0) throw new Win32Exception((int)status);
    }
    public static void Extract(string package, string destination) {
        uint db=0, view=0, record=0;
        try {
            Check(MsiOpenDatabase(package, IntPtr.Zero, out db));
            Check(MsiDatabaseOpenView(db, "SELECT Data FROM _Streams WHERE Name='payload.cab'", out view));
            Check(MsiViewExecute(view, 0));
            Check(MsiViewFetch(view, out record));
            using (var output = new FileStream(destination, FileMode.CreateNew)) {
                byte[] bytes = new byte[65536];
                for (;;) {
                    uint size = (uint)bytes.Length;
                    Check(MsiRecordReadStream(record, 1, bytes, ref size));
                    if (size == 0) break;
                    output.Write(bytes, 0, (int)size);
                }
            }
        } finally {
            if (record != 0) MsiCloseHandle(record);
            if (view != 0) MsiCloseHandle(view);
            if (db != 0) MsiCloseHandle(db);
        }
    }
}
