using System.Diagnostics;
using System.IO.Compression;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace RouteSweep.Core;

public sealed record UpdateInstallResult(
    bool Ok,
    bool Restarting,
    string Message,
    string? FallbackUrl = null);

public static class UpdateChecker
{
    public static async Task<UpdateCheckResult> CheckAsync(CancellationToken ct = default)
    {
        var current = BuildInfo.CurrentVersion;
        try
        {
            using var http = CreateHttp(TimeSpan.FromSeconds(10));
            var releaseUrl = $"https://api.github.com/repos/{BuildInfo.RepoOwner}/{BuildInfo.RepoName}/releases/latest";
            using var resp = await http.GetAsync(releaseUrl, ct).ConfigureAwait(false);
            if (resp.IsSuccessStatusCode)
            {
                var body = await resp.Content.ReadAsStringAsync(ct).ConfigureAwait(false);
                using var doc = JsonDocument.Parse(body);
                var root = doc.RootElement;
                var tag = root.TryGetProperty("tag_name", out var tEl) ? (tEl.GetString() ?? "") : "";
                var htmlUrl = root.TryGetProperty("html_url", out var uEl) ? (uEl.GetString() ?? BuildInfo.ReleasesUrl) : BuildInfo.ReleasesUrl;
                var name = root.TryGetProperty("name", out var nEl) ? (nEl.GetString() ?? "") : "";
                var latestClean = tag.TrimStart('v', 'V').Trim();

                var (assetName, downloadUrl, checksumsUrl) = SelectWindowsAsset(root, RuntimeInformation.OSArchitecture);

                if (!string.IsNullOrEmpty(latestClean) && IsNewerVersion(latestClean, current))
                {
                    return new UpdateCheckResult(
                        UpdateAvailable: true,
                        CurrentVersion: current,
                        LatestVersion: latestClean,
                        ReleaseUrl: htmlUrl,
                        Summary: string.IsNullOrWhiteSpace(name) ? $"Version {latestClean} is ready to install." : name,
                        AssetName: assetName,
                        DownloadUrl: downloadUrl,
                        ChecksumsUrl: checksumsUrl);
                }
            }

            else
            {
                var fb = await CheckViaRedirectAsync(current, http, ct).ConfigureAwait(false);
                if (fb != null) return fb;
            }

            return new UpdateCheckResult(
                UpdateAvailable: false,
                CurrentVersion: current,
                LatestVersion: current,
                ReleaseUrl: BuildInfo.ReleasesUrl,
                Summary: $"You are running the latest version (v{current}).");
        }
        catch
        {
            try
            {
                using var http = CreateHttp(TimeSpan.FromSeconds(10));
                var fb = await CheckViaRedirectAsync(current, http, ct).ConfigureAwait(false);
                if (fb != null) return fb;
            }
            catch { }
            return new UpdateCheckResult(
                UpdateAvailable: false,
                CurrentVersion: current,
                LatestVersion: current,
                ReleaseUrl: BuildInfo.ReleasesUrl,
                Summary: $"Could not reach GitHub right now (running v{current}).");
        }
    }

    private static async Task<UpdateCheckResult?> CheckViaRedirectAsync(string current, HttpClient http, CancellationToken ct)
    {
        try
        {
            using var head = new HttpRequestMessage(HttpMethod.Head, BuildInfo.ReleasesUrl);
            using var resp = await http.SendAsync(head, ct).ConfigureAwait(false);
            var finalUrl = resp.RequestMessage?.RequestUri?.ToString() ?? "";
            const string marker = "/releases/tag/";
            var idx = finalUrl.IndexOf(marker, StringComparison.OrdinalIgnoreCase);
            if (idx < 0) return null;
            var rawTag = finalUrl[(idx + marker.Length)..].Split('?')[0].Trim('/');
            var latestClean = rawTag.TrimStart('v', 'V').Trim();
            if (string.IsNullOrEmpty(latestClean)) return null;
            if (!IsNewerVersion(latestClean, current))
                return new UpdateCheckResult(false, current, current, finalUrl, $"You are running the latest version (v{current}).");

            var sumsUrl = $"https://github.com/{BuildInfo.RepoOwner}/{BuildInfo.RepoName}/releases/download/{rawTag}/SHA256SUMS.txt";
            var sumsText = await http.GetStringAsync(sumsUrl, ct).ConfigureAwait(false);
            string preferred = RuntimeInformation.OSArchitecture == Architecture.Arm64 ? "Windows-arm64.zip" : "Windows-x64.zip";
            string? picked = null;
            foreach (var raw in sumsText.Split('\n'))
            {
                var parts = raw.Trim().Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries);
                if (parts.Length < 2) continue;
                var fname = parts[^1].TrimStart('*');
                if (fname.EndsWith(preferred, StringComparison.OrdinalIgnoreCase)) { picked = fname; break; }
                if (picked == null && fname.EndsWith("Windows-x64.zip", StringComparison.OrdinalIgnoreCase)) picked = fname;
            }
            if (picked == null) return null;
            var dlUrl = $"https://github.com/{BuildInfo.RepoOwner}/{BuildInfo.RepoName}/releases/download/{rawTag}/{picked}";
            return new UpdateCheckResult(true, current, latestClean, finalUrl, $"Version {latestClean} is ready to install.", picked, dlUrl, sumsUrl);
        }
        catch { return null; }
    }

    public static (string? AssetName, string? DownloadUrl, string? ChecksumsUrl) SelectWindowsAsset(
        JsonElement releaseRoot,
        Architecture arch)
    {
        if (!releaseRoot.TryGetProperty("assets", out var assetsEl) || assetsEl.ValueKind != JsonValueKind.Array)
            return (null, null, null);

        string preferredSuffix = arch == Architecture.Arm64 ? "Windows-arm64.zip" : "Windows-x64.zip";
        string fallbackSuffix = "Windows-x64.zip";

        string? preferredName = null, preferredUrl = null;
        string? fallbackName = null, fallbackUrl = null;
        string? checksumsUrl = null;

        foreach (var asset in assetsEl.EnumerateArray())
        {
            var name = asset.TryGetProperty("name", out var n) ? (n.GetString() ?? "") : "";
            var url = asset.TryGetProperty("browser_download_url", out var u) ? (u.GetString() ?? "") : "";
            if (string.IsNullOrEmpty(name) || string.IsNullOrEmpty(url)) continue;

            if (name.Equals("SHA256SUMS.txt", StringComparison.OrdinalIgnoreCase) ||
                name.Equals("SHA256SUMS-Windows.txt", StringComparison.OrdinalIgnoreCase))
            {
                checksumsUrl = url;
            }
            else if (name.EndsWith(preferredSuffix, StringComparison.OrdinalIgnoreCase))
            {
                preferredName = name;
                preferredUrl = url;
            }
            else if (name.EndsWith(fallbackSuffix, StringComparison.OrdinalIgnoreCase))
            {
                fallbackName = name;
                fallbackUrl = url;
            }
        }

        if (preferredUrl is not null)
            return (preferredName, preferredUrl, checksumsUrl);
        return (fallbackName, fallbackUrl, checksumsUrl);
    }

    public static string? ParseExpectedSha256(string checksumsText, string assetName)
    {
        foreach (var raw in (checksumsText ?? "").Replace("\r\n", "\n").Split('\n'))
        {
            var parts = raw.Trim().Split([' ', '\t'], StringSplitOptions.RemoveEmptyEntries);
            if (parts.Length < 2) continue;
            var hash = parts[0].Trim().ToLowerInvariant();
            var file = parts[^1].Trim().TrimStart('*');
            if (file.Equals(assetName, StringComparison.OrdinalIgnoreCase) && hash.Length == 64)
                return hash;
        }
        return null;
    }

    public static bool IsAllowedUpdateUrl(string? rawUrl)
    {
        if (string.IsNullOrWhiteSpace(rawUrl)) return false;
        if (!Uri.TryCreate(rawUrl, UriKind.Absolute, out var uri)) return false;
        if (!uri.Scheme.Equals("https", StringComparison.OrdinalIgnoreCase)) return false;
        var host = uri.Host.ToLowerInvariant();
        return host is "github.com" or "objects.githubusercontent.com" or "release-assets.githubusercontent.com";
    }

    /// <summary>
    /// Downloads the matching Windows release zip from an official GitHub HTTPS host,
    /// strictly requires and verifies its SHA-256 checksum against SHA256SUMS.txt,
    /// extracts RouteSweep.exe, and spawns a detached silent batch helper that waits for this process
    /// to exit, atomically swaps RouteSweep.exe (with automatic rollback on error), and relaunches.
    /// </summary>
    public static async Task<UpdateInstallResult> DownloadAndStageWindowsUpdateAsync(
        string? currentExePath,
        int currentPid,
        CancellationToken ct = default)
    {
        var check = await CheckAsync(ct).ConfigureAwait(false);
        if (!check.UpdateAvailable)
            return new UpdateInstallResult(true, false, check.Summary);

        if (string.IsNullOrWhiteSpace(check.DownloadUrl) || string.IsNullOrWhiteSpace(check.AssetName))
            return new UpdateInstallResult(false, false, "No Windows package was attached to this release.", check.ReleaseUrl);

        if (!IsAllowedUpdateUrl(check.DownloadUrl))
            return new UpdateInstallResult(false, false, "Update download URL is not an official GitHub HTTPS host; update aborted.", check.ReleaseUrl);

        if (string.IsNullOrWhiteSpace(check.ChecksumsUrl) || !IsAllowedUpdateUrl(check.ChecksumsUrl))
            return new UpdateInstallResult(false, false, "This release is missing a verified SHA256SUMS.txt file; refusing to install an unverified update.", check.ReleaseUrl);

        if (string.IsNullOrWhiteSpace(currentExePath) || !File.Exists(currentExePath) ||
            !currentExePath.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))
        {
            return new UpdateInstallResult(false, false, "In-app replacement only runs from a packaged RouteSweep.exe build.", check.ReleaseUrl);
        }

        var stageDir = Path.Combine(Path.GetTempPath(), $"RouteSweep-Update-{Guid.NewGuid():N}");
        Directory.CreateDirectory(stageDir);
        var zipPath = Path.Combine(stageDir, check.AssetName);
        var extractDir = Path.Combine(stageDir, "extracted");

        try
        {
            using var http = CreateHttp(TimeSpan.FromMinutes(5));
            using (var resp = await http.GetAsync(check.DownloadUrl, HttpCompletionOption.ResponseHeadersRead, ct).ConfigureAwait(false))
            {
                resp.EnsureSuccessStatusCode();
                await using var netStream = await resp.Content.ReadAsStreamAsync(ct).ConfigureAwait(false);
                await using var fileStream = File.Create(zipPath);
                await netStream.CopyToAsync(fileStream, ct).ConfigureAwait(false);
            }

            // Strictly verify SHA-256 checksum against release SHA256SUMS.txt (fail-closed).
            var sums = await http.GetStringAsync(check.ChecksumsUrl, ct).ConfigureAwait(false);
            var expected = ParseExpectedSha256(sums, check.AssetName);
            if (expected is null)
                return new UpdateInstallResult(false, false, "Could not verify SHA-256 checksum from release; update aborted safely.", check.ReleaseUrl);
            var actual = ComputeFileSha256(zipPath);
            if (!string.Equals(actual, expected, StringComparison.OrdinalIgnoreCase))
                return new UpdateInstallResult(false, false, "Downloaded update failed SHA-256 verification and was discarded.", check.ReleaseUrl);

            ZipFile.ExtractToDirectory(zipPath, extractDir, overwriteFiles: true);
            var newExe = Directory.GetFiles(extractDir, "RouteSweep.exe", SearchOption.AllDirectories).FirstOrDefault();
            if (newExe is null || new FileInfo(newExe).Length < 1024 * 1024)
                return new UpdateInstallResult(false, false, "Downloaded archive did not contain a valid RouteSweep.exe.", check.ReleaseUrl);

            // Verify write access to target directory before exiting.
            var targetDir = Path.GetDirectoryName(currentExePath)!;
            var probeFile = Path.Combine(targetDir, $".routesweep-write-test-{Guid.NewGuid():N}");
            try
            {
                File.WriteAllText(probeFile, "ok");
                File.Delete(probeFile);
            }
            catch
            {
                return new UpdateInstallResult(false, false, "RouteSweep's folder is read-only. Move RouteSweep.exe to Desktop or Documents to update in 1 click.", check.ReleaseUrl);
            }

            var scriptPath = Path.Combine(stageDir, "apply-update.cmd");
            var backupPath = currentExePath + ".old";
            var script = $"""
                @echo off
                setlocal
                set "PID={currentPid}"
                set "TARGET={currentExePath}"
                set "BACKUP={backupPath}"
                set "NEWEXE={newExe}"
                set "STAGE={stageDir}"
                set /a tries=0
                :waitloop
                tasklist /FI "PID eq %PID%" 2>NUL | find /I "%PID%" >NUL
                if "%ERRORLEVEL%"=="0" (
                  set /a tries+=1
                  if %tries% LSS 30 (
                    timeout /t 1 /nobreak >NUL
                    goto waitloop
                  )
                )
                if exist "%BACKUP%" del /f /q "%BACKUP%" >NUL 2>&1
                move /Y "%TARGET%" "%BACKUP%" >NUL 2>&1
                copy /Y "%NEWEXE%" "%TARGET%" >NUL 2>&1
                if errorlevel 1 (
                  if exist "%BACKUP%" move /Y "%BACKUP%" "%TARGET%" >NUL 2>&1
                  exit /b 1
                )
                if exist "%BACKUP%" del /f /q "%BACKUP%" >NUL 2>&1
                start "" "%TARGET%"
                rmdir /s /q "%STAGE%" >NUL 2>&1
                """;
            await File.WriteAllTextAsync(scriptPath, script, Encoding.ASCII, ct).ConfigureAwait(false);

            Process.Start(new ProcessStartInfo("cmd.exe", $"/c \"{scriptPath}\"")
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                WindowStyle = ProcessWindowStyle.Hidden
            });

            return new UpdateInstallResult(true, true, $"RouteSweep v{check.LatestVersion} downloaded and verified. Restarting now…");
        }
        catch (Exception ex)
        {
            try { Directory.Delete(stageDir, recursive: true); } catch { }
            return new UpdateInstallResult(false, false, $"Update download did not finish: {ex.Message}", check.ReleaseUrl);
        }
    }

    public static string ComputeFileSha256(string path)
    {
        using var sha = SHA256.Create();
        using var stream = File.OpenRead(path);
        return Convert.ToHexString(sha.ComputeHash(stream)).ToLowerInvariant();
    }

    private static HttpClient CreateHttp(TimeSpan timeout)
    {
        var http = new HttpClient { Timeout = timeout };
        http.DefaultRequestHeaders.UserAgent.ParseAdd($"RouteSweep/{BuildInfo.CurrentVersion}");
        http.DefaultRequestHeaders.Accept.ParseAdd("application/vnd.github+json");
        return http;
    }

    public static bool IsNewerVersion(string candidate, string current)
    {
        var a = ParseSemver(candidate);
        var b = ParseSemver(current);
        for (int i = 0; i < 3; i++)
        {
            if (a[i] > b[i]) return true;
            if (a[i] < b[i]) return false;
        }
        return false;
    }

    private static int[] ParseSemver(string raw)
    {
        var clean = (raw ?? "").Trim().TrimStart('v', 'V').Split('-', '+')[0];
        var parts = clean.Split('.');
        int[] nums = [0, 0, 0];
        for (int i = 0; i < Math.Min(3, parts.Length); i++)
            _ = int.TryParse(parts[i], out nums[i]);
        return nums;
    }
}
