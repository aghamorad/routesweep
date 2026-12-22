using System.Globalization;
using System.Text;

namespace RouteSweep.Core;

public static class SweepLog
{
    public const string Preamble = """
        # RouteSweep log

        One section per sweep, oldest first. Each section gives the date and time,
        the provider, and every route that was tried — country, city, and the
        protocol and port it was reached over. The routes that carried traffic come
        first, best first; the ones that did not are listed under them with the
        reason.

        This file is yours. Read it, keep it, delete it — the app only ever adds.

        ---

        """;

    public static string Append(SweepRun run, string? targetPath = null)
    {
        var path = targetPath ?? AppPaths.LogFile;
        var dir = Path.GetDirectoryName(path);
        if (!string.IsNullOrEmpty(dir)) Directory.CreateDirectory(dir);

        string existing = File.Exists(path) ? File.ReadAllText(path) : "";
        var sb = new StringBuilder(string.IsNullOrEmpty(existing) ? Preamble : existing);
        if (sb.Length > 0 && sb[^1] != '\n') sb.Append('\n');
        sb.Append(FormatSection(run));

        File.WriteAllText(path, sb.ToString(), new UTF8Encoding(encoderShouldEmitUTF8Identifier: false));
        return path;
    }

    public static string FormatSection(SweepRun run)
    {
        var worked = run.Results
            .Where(r => r.Verdict != RouteVerdict.Failed)
            .OrderBy(r => r.Score)
            .ToList();
        var failed = run.Results
            .Where(r => r.Verdict == RouteVerdict.Failed && r.Outcome != RouteOutcome.Skipped && r.Outcome != RouteOutcome.Canceled)
            .OrderBy(r => r.Target.Location.Country, StringComparer.OrdinalIgnoreCase)
            .ThenBy(r => r.Target.Location.City, StringComparer.OrdinalIgnoreCase)
            .ToList();
        var skippedOrCanceled = run.Results
            .Where(r => r.Outcome is RouteOutcome.Skipped or RouteOutcome.Canceled)
            .ToList();
        bool isDirect = run.Results.Count > 0 && run.Results.All(r => r.VerificationMode == VerificationMode.DirectReachability);
        int attempted = worked.Count + failed.Count;

        var sb = new StringBuilder();
        sb.AppendLine($"## {run.StartedAt.ToLocalTime():yyyy-MM-dd HH:mm} — {run.Provider.DisplayName()}");
        sb.AppendLine();
        sb.AppendLine(isDirect
            ? "_Mode: Direct endpoint reachability (TCP handshake + ping; active VPN untouched, no authenticated tunnel)._"
            : "_Mode: Authenticated live tunnel verification (connect + ping + real page fetch)._");
        sb.AppendLine();

        if (!string.IsNullOrWhiteSpace(run.StopReason))
        {
            sb.AppendLine($"**Run note:** {run.StopReason}");
            sb.AppendLine();
        }

        if (worked.Count > 0)
        {
            sb.AppendLine($"**Best route:** {Describe(worked[0])}");
            sb.AppendLine();
            var suffix = skippedOrCanceled.Count > 0 ? $" ({skippedOrCanceled.Count} not run)" : "";
            sb.AppendLine(isDirect
                ? $"**{worked.Count} of {attempted}** tested endpoints responded directly{suffix}."
                : $"**{worked.Count} of {attempted}** tested routes carried traffic{suffix}.");
            sb.AppendLine();
        }
        else if (run.Results.Count == 0)
        {
            sb.AppendLine("**No routes were tested.**");
            sb.AppendLine();
        }
        else
        {
            sb.AppendLine(isDirect
                ? $"**No endpoints responded.** All {attempted} tested endpoints failed direct reachability checks."
                : $"**Nothing carried traffic.** All {attempted} routes were tried and none passed data.");
            sb.AppendLine();
        }

        if (run.Baseline?.PingMs is double bPing)
        {
            sb.Append($"With the tunnel off, ping was {(int)Math.Round(bPing)} ms");
            if (run.Baseline.FetchSeconds is double bFetch)
                sb.Append(string.Create(CultureInfo.InvariantCulture, $" and a test page came back in {bFetch:F2} s"));
            sb.AppendLine(".");
            sb.AppendLine();
        }

        if (worked.Count > 0)
        {
            sb.AppendLine(isDirect ? "### Worked (Direct Reachability)" : "### Worked");
            sb.AppendLine();
            sb.AppendLine(isDirect
                ? "| Time | Country | City | Node | Route | Handshake | Ping | Jitter | Loss | Fetch | Resolved IP |"
                : "| Time | Country | City | Node | Route | Connect | Ping | Jitter | Loss | Fetch | Exit |");
            sb.AppendLine("|---|---|---|---|---|---|---|---|---|---|---|");
            foreach (var r in worked)
            {
                var l = r.Target.Location;
                var fetchCol = r.VerificationMode == VerificationMode.DirectReachability ? "N/A (direct)" : Sec(r.FetchSeconds);
                sb.AppendLine(
                    $"| {r.TestedAt.ToLocalTime():HH:mm:ss} | {Cell(l.Country)} | {Cell(l.City)} | {Cell(l.Node)} " +
                    $"| `{r.Target.RouteLabel}` | {Sec(r.ConnectSeconds)} | {Ms(r.PingMs)} | {Ms(r.JitterMs)} " +
                    $"| {Pct(r.PacketLoss)} | {fetchCol} | {Cell(ExitText(r))} |");
            }
            sb.AppendLine();
        }

        if (failed.Count > 0)
        {
            sb.AppendLine("### Did not work");
            sb.AppendLine();
            sb.AppendLine("| Time | Country | City | Node | Route | Why |");
            sb.AppendLine("|---|---|---|---|---|---|");
            foreach (var r in failed)
            {
                var l = r.Target.Location;
                sb.AppendLine(
                    $"| {r.TestedAt.ToLocalTime():HH:mm:ss} | {Cell(l.Country)} | {Cell(l.City)} | {Cell(l.Node)} " +
                    $"| `{r.Target.RouteLabel}` | {Cell(r.FailureReason ?? (isDirect ? "endpoint did not respond" : "connected but carried no traffic"))} |");
            }
            sb.AppendLine();
        }

        if (skippedOrCanceled.Count > 0)
        {
            sb.AppendLine("### Skipped or canceled");
            sb.AppendLine();
            sb.AppendLine("| Country | City | Node | Route | Outcome | Why |");
            sb.AppendLine("|---|---|---|---|---|---|");
            foreach (var r in skippedOrCanceled)
            {
                var l = r.Target.Location;
                sb.AppendLine(
                    $"| {Cell(l.Country)} | {Cell(l.City)} | {Cell(l.Node)} | `{r.Target.RouteLabel}` | {r.Outcome} | {Cell(r.FailureReason ?? "Not run")} |");
            }
            sb.AppendLine();
        }

        return sb.ToString();
    }

    private static string Describe(SweepResult r)
    {
        var l = r.Target.Location;
        var parts = new[] { l.City, l.Country, l.Node }.Where(s => !string.IsNullOrWhiteSpace(s));
        var line = $"{string.Join(", ", parts)} — `{r.Target.RouteLabel}`";
        if (r.PingMs is double ping) line += $", ping {(int)Math.Round(ping)} ms";
        if (r.FetchSeconds is double fetch)
            line += string.Create(CultureInfo.InvariantCulture, $", page in {fetch:F2} s");
        return line;
    }

    private static string ExitText(SweepResult r)
    {
        if (string.IsNullOrWhiteSpace(r.ExitIp)) return "";
        return string.IsNullOrWhiteSpace(r.ExitCountry) ? r.ExitIp : $"{r.ExitIp} · {r.ExitCountry}";
    }

    private static string Sec(double? v) => v.HasValue ? string.Create(CultureInfo.InvariantCulture, $"{v.Value:F2} s") : "";
    private static string Ms(double? v) => v.HasValue ? $"{(int)Math.Round(v.Value)} ms" : "";
    private static string Pct(double? v) => v.HasValue ? string.Create(CultureInfo.InvariantCulture, $"{v.Value * 100.0:F0}%") : "";

    private static string Cell(string value)
    {
        var flat = (value ?? "").Replace('\r', ' ').Replace('\n', ' ').Replace('|', '/').Trim();
        return string.IsNullOrEmpty(flat) ? "—" : flat;
    }
}
