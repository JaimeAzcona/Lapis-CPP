// SPDX-License-Identifier: GPL-2.0-or-later
using System;
using System.IO;
using System.IO.Compression;
using System.Collections.Generic;
using System.Security.Cryptography;
using System.Text;

// Hold read-only archive handles from verification through compression. Never
// materialize an installed toolchain (or its local additions) in staging.
public sealed class PortableArchive : IDisposable {
    readonly List<ZipArchive> inputs = new List<ZipArchive>();
    readonly SortedDictionary<string,Func<Stream>> files =
        new SortedDictionary<string,Func<Stream>>(StringComparer.Ordinal);
    readonly HashSet<string> names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
    static readonly DateTimeOffset Epoch = new DateTimeOffset(2000,1,1,0,0,0,TimeSpan.Zero);

    static string Hex(byte[] bytes) { return BitConverter.ToString(bytes).Replace("-", ""); }
    void Add(string name, Func<Stream> open) {
        foreach (string part in name.Split('/'))
            if (part.Length == 0 || part.TrimEnd('.', ' ') != part ||
                part.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0)
                throw new InvalidDataException("Unsafe path " + name);
        if (!names.Add(name)) throw new InvalidDataException("Duplicate file " + name);
        files.Add(name, open);
    }
    public void Include(string path, string name) {
        Add(name, () => File.OpenRead(path));
    }
    public void IncludeZip(string path, string expected, string prefix, string dest, string[] excluded) {
        var stream = File.OpenRead(path);
        ZipArchive archive;
        try {
            using (var sha = SHA256.Create())
                if (!String.Equals(Hex(sha.ComputeHash(stream)),expected,StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("SHA-256 mismatch " + path);
            stream.Position = 0;
            archive = new ZipArchive(stream, ZipArchiveMode.Read);
            inputs.Add(archive);
        } catch { stream.Dispose(); throw; }
        foreach (var entry in archive.Entries) {
            if (!entry.FullName.StartsWith(prefix,StringComparison.Ordinal))
                throw new InvalidDataException("Unexpected archive root " + entry.FullName);
            string rel = entry.FullName.Substring(prefix.Length);
            if (entry.Name.Length == 0 ||
                Array.Exists(excluded, p => rel.StartsWith(p,StringComparison.Ordinal))) continue;
            string name = dest + "/" + rel;
            Add(name, entry.Open);
            if (name == "Toolchains/llvm-mingw/share/make/COPYING.txt")
                Add("licenses/GPL-3.0.txt",entry.Open);
            if (name == "Tools/cmake/doc/cmake/LICENSE.rst")
                Add("licenses/CMake-LICENSE.rst",entry.Open);
        }
    }
    static Stream Create(ZipArchive output, string name) {
        var entry = output.CreateEntry("Lapis++/" + name, CompressionLevel.Optimal);
        entry.LastWriteTime = Epoch;
        entry.ExternalAttributes = 0;
        return entry.Open();
    }
    public int Write(string path, string[] required) {
        foreach (string name in required)
            if (!files.ContainsKey(name)) throw new InvalidDataException("Missing " + name);
        var buffer = new byte[131072];
        var sums = new StringBuilder();
        using (var output = ZipFile.Open(path, ZipArchiveMode.Create)) {
            foreach (var file in files) {
                using (var input = file.Value())
                using (var member = Create(output,file.Key))
                using (var sha = IncrementalHash.CreateHash(HashAlgorithmName.SHA256)) {
                    int read;
                    while ((read = input.Read(buffer,0,buffer.Length)) != 0) {
                        member.Write(buffer,0,read);
                        sha.AppendData(buffer,0,read);
                    }
                    sums.Append(Hex(sha.GetHashAndReset())).Append("  ").Append(file.Key).Append('\n');
                }
            }
            using (var member = Create(output,"payload.sha256")) {
                byte[] data = Encoding.UTF8.GetBytes(sums.ToString());
                member.Write(data,0,data.Length);
            }
        }
        return files.Count;
    }
    public void Dispose() {
        foreach (var input in inputs) input.Dispose();
    }
}
