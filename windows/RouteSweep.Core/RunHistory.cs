using System.Globalization;
using System.Text;
using System.Text.Json;

namespace RouteSweep.Core;

public static class RunHistory
{
    private const int MaxRuns = 60;
    private static readonly JsonSerializerOptions JsonOpts = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        WriteIndented = false
    };

    public static List<SweepRun> Load()
    {
        try
        {
            if (!File.Exists(AppPaths.HistoryFile)) return new List<SweepRun>();
            var json = File.ReadAllText(AppPaths.HistoryFile);
            return JsonSerializer.Deserialize<List<SweepRun>>(json, JsonOpts) ?? new List<SweepRun>();
        }
        catch
        {
            return new List<SweepRun>();
        }
    }

    public static void Append(SweepRun run)
    {
        try
        {
            var runs = Load();
            runs.Add(run);
            if (runs.Count > MaxRuns)
                runs.RemoveRange(0, runs.Count - MaxRuns);
            Directory.CreateDirectory(AppPaths.SupportDirectory);
            File.WriteAllText(AppPaths.HistoryFile, JsonSerializer.Serialize(runs, JsonOpts));
        }
        catch { }
    }

    public static string ToCsv(SweepRun run)
    {
        var sb = new StringBuilder();
        sb.AppendLine("provider,verification_mode,outcome,location,node,country,protocol,port,connect_s,ping_ms,jitter_ms,packet_loss_pct,fetch_s,fetch_ok,resolved_or_exit_ip,exit_country,verdict,note");

        foreach (var r in run.Results)
        {
            string[] cols =
            [
                run.Provider.DisplayName(),
                r.VerificationMode.ToString(),
                r.Outcome.ToString(),
                r.Target.Location.City,
                r.Target.Location.Node,
                r.Target.Location.Country,
                r.Target.Proto,
                r.Target.Port?.ToString(CultureInfo.InvariantCulture) ?? "",
                Fmt(r.ConnectSeconds, "F2"),
                Fmt(r.PingMs, "F1"),
                Fmt(r.JitterMs, "F1"),
                Fmt(r.PacketLoss.HasValue ? r.PacketLoss.Value * 100.0 : null, "F1"),
                r.VerificationMode == VerificationMode.DirectReachability ? "" : Fmt(r.FetchSeconds, "F2"),
                r.VerificationMode == VerificationMode.DirectReachability ? "n/a" : (r.FetchSucceeded ? "yes" : "no"),
                r.ExitIp ?? "",
                r.ExitCountry ?? "",
                r.VerdictTitle,
                r.FailureReason ?? ""
            ];
            sb.AppendLine(string.Join(',', cols.Select(Escape)));
        }

        return sb.ToString();
    }

    public static string SuggestedFileName(SweepRun run)
        => $"RouteSweep-{run.Provider.ToApiId()}-{run.StartedAt.ToLocalTime():yyyy-MM-dd-HHmm}.csv";

    private static string Fmt(double? value, string format)
        => value.HasValue ? value.Value.ToString(format, CultureInfo.InvariantCulture) : "";

    public static string Escape(string field)
    {
        // Spreadsheet consumers still execute formulas inside quoted CSV cells.
        var trimmed = field.TrimStart();
        if (trimmed.Length > 0 && "=+-@＝＋－＠".Contains(trimmed[0]))
            field = "'" + field;
        if (!field.Contains(',') && !field.Contains('"') && !field.Contains('\n') && !field.Contains('\r'))
            return field;
        return "\"" + field.Replace("\"", "\"\"") + "\"";
    }
}
