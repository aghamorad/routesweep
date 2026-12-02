using System.Diagnostics;
using System.Net.NetworkInformation;

namespace RouteSweep.Core;

/// <summary>
/// Update-resilient Windows VPN client discovery (Program Files, Program Files (x86),
/// LocalAppData, optional Registry uninstall lookup, PATH, PE FileVersionInfo, and
/// read-only active VPN adapter detection).
/// </summary>
public static class VpnClientLocator
{
    /// <summary>
    /// Optional host-supplied Windows Registry lookup (injected by RouteSweep.Windows
    /// so RouteSweep.Core stays 100% pure net8.0 with zero NuGet packages).
    /// Given app name fragments (e.g. ["Windscribe"]), returns InstallLocation if found.
    /// </summary>
    public static Func<string[], string?>? RegistryInstallLocationLookup { get; set; }

    public static string? FindInstallDirectory(string[] folderNames, string[] registryKeywords)
    {
        var roots = new List<string>();
        void AddIfSet(string? p)
        {
            if (!string.IsNullOrWhiteSpace(p) && Directory.Exists(p))
                roots.Add(p);
        }

        AddIfSet(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles));
        AddIfSet(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86));
        AddIfSet(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData));
        AddIfSet(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs"));
        AddIfSet(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData));

        foreach (var root in roots)
        {
            foreach (var name in folderNames)
            {
                var candidate = Path.Combine(root, name);
                if (Directory.Exists(candidate))
                    return candidate;
            }
        }

        try
        {
            var regLoc = RegistryInstallLocationLookup?.Invoke(registryKeywords);
            if (!string.IsNullOrWhiteSpace(regLoc) && Directory.Exists(regLoc))
                return regLoc;
        }
        catch { }

        return null;
    }

    public static string? FindExecutable(string? installDir, string[] relativeCandidates, string[] pathNames)
    {
        if (!string.IsNullOrWhiteSpace(installDir) && Directory.Exists(installDir))
        {
            foreach (var rel in relativeCandidates)
            {
                var full = Path.Combine(installDir, rel);
                if (File.Exists(full))
                    return full;
            }

            // Shallow traversal (max depth 2) in case a vendor update moved the CLI into a subfolder.
            var targetNames = new HashSet<string>(pathNames, StringComparer.OrdinalIgnoreCase);
            try
            {
                foreach (var file in EnumerateShallowFiles(installDir, maxDepth: 2))
                {
                    if (targetNames.Contains(Path.GetFileName(file)))
                        return file;
                }
            }
            catch { }
        }

        var pathEnv = Environment.GetEnvironmentVariable("PATH") ?? "";
        foreach (var dir in pathEnv.Split(Path.PathSeparator, StringSplitOptions.RemoveEmptyEntries))
        {
            var cleanDir = dir.Trim().Trim('"');
            if (!Directory.Exists(cleanDir)) continue;
            foreach (var name in pathNames)
            {
                var full = Path.Combine(cleanDir, name);
                if (File.Exists(full))
                    return full;
            }
        }

        return null;
    }

    public static string? FindResourceFile(string? installDir, string fileName)
    {
        if (string.IsNullOrWhiteSpace(installDir) || !Directory.Exists(installDir))
            return null;

        try
        {
            foreach (var file in EnumerateShallowFiles(installDir, maxDepth: 3))
            {
                if (string.Equals(Path.GetFileName(file), fileName, StringComparison.OrdinalIgnoreCase))
                    return file;
            }
        }
        catch { }

        return null;
    }

    public static string? ReadFileVersion(string? exePath)
    {
        if (string.IsNullOrWhiteSpace(exePath) || !File.Exists(exePath))
            return null;
        try
        {
            var info = FileVersionInfo.GetVersionInfo(exePath);
            var raw = !string.IsNullOrWhiteSpace(info.ProductVersion) ? info.ProductVersion : info.FileVersion;
            if (string.IsNullOrWhiteSpace(raw)) return null;
            // Strip build metadata after '+' or whitespace if present (e.g. "4.31.0+abc" -> "4.31.0")
            var clean = raw.Split(['+', ' '], StringSplitOptions.RemoveEmptyEntries).FirstOrDefault()?.Trim();
            return string.IsNullOrWhiteSpace(clean) ? null : clean;
        }
        catch
        {
            return null;
        }
    }

    /// <summary>
    /// 100% read-only detection of active Windows VPN network interfaces (WireGuard, OpenVPN TAP/Wintun,
    /// Surfshark, Windscribe, ExpressVPN Lightway). Never alters any adapter.
    /// </summary>
    public static (bool IsActive, string? AdapterName) DetectActiveVpnAdapter(params string[] keywords)
    {
        try
        {
            foreach (var nic in NetworkInterface.GetAllNetworkInterfaces())
            {
                if (nic.OperationalStatus != OperationalStatus.Up) continue;
                var combined = $"{nic.Name} {nic.Description}".ToLowerInvariant();
                if (keywords.Length == 0)
                {
                    if (combined.Contains("surfshark") || combined.Contains("windscribe") ||
                        combined.Contains("expressvpn") || combined.Contains("lightway") ||
                        combined.Contains("wintun") || combined.Contains("wireguard") ||
                        combined.Contains("amnezia") || combined.Contains("tap-windows"))
                    {
                        return (true, nic.Name);
                    }
                }
                else if (keywords.Any(k => combined.Contains(k.ToLowerInvariant())))
                {
                    return (true, nic.Name);
                }
            }
        }
        catch { }
        return (false, null);
    }

    private static IEnumerable<string> EnumerateShallowFiles(string root, int maxDepth)
    {
        var queue = new Queue<(string Dir, int Depth)>();
        queue.Enqueue((root, 0));

        while (queue.Count > 0)
        {
            var (dir, depth) = queue.Dequeue();
            string[] files;
            try { files = Directory.GetFiles(dir); }
            catch { continue; }

            foreach (var f in files)
                yield return f;

            if (depth >= maxDepth) continue;

            string[] subdirs;
            try { subdirs = Directory.GetDirectories(dir); }
            catch { continue; }

            foreach (var sub in subdirs)
                queue.Enqueue((sub, depth + 1));
        }
    }
}
