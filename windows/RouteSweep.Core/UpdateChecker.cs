using System.Text.Json;

namespace RouteSweep.Core;

public static class UpdateChecker
{
    public static async Task<UpdateCheckResult> CheckAsync(CancellationToken ct = default)
    {
        var current = BuildInfo.CurrentVersion;
        try
        {
            using var http = new HttpClient { Timeout = TimeSpan.FromSeconds(8) };
            http.DefaultRequestHeaders.UserAgent.ParseAdd($"RouteSweep/{current}");
            http.DefaultRequestHeaders.Accept.ParseAdd("application/vnd.github+json");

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

                if (!string.IsNullOrEmpty(latestClean) && IsNewerVersion(latestClean, current))
                {
                    return new UpdateCheckResult(
                        UpdateAvailable: true,
                        CurrentVersion: current,
                        LatestVersion: latestClean,
                        ReleaseUrl: htmlUrl,
                        Summary: string.IsNullOrWhiteSpace(name) ? $"Version {latestClean} is ready to download." : name);
                }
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
            // Never alarm the user on offline/filtered checks.
            return new UpdateCheckResult(
                UpdateAvailable: false,
                CurrentVersion: current,
                LatestVersion: current,
                ReleaseUrl: BuildInfo.ReleasesUrl,
                Summary: $"Could not reach GitHub right now (running v{current}).");
        }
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
