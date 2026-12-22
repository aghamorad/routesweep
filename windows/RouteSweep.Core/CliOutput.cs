using System.Text.Json;
using System.Text.RegularExpressions;

namespace RouteSweep.Core;

public static partial class CliOutput
{
    [GeneratedRegex(@"\u001B\[[0-9;]*[A-Za-z]")]
    private static partial Regex AnsiRegex();

    [GeneratedRegex(@"\b(?:(?:25[0-5]|2[0-4]\d|[01]?\d\d?)\.){3}(?:25[0-5]|2[0-4]\d|[01]?\d\d?)\b")]
    private static partial Regex Ipv4Regex();

    [GeneratedRegex(@"\d+")]
    private static partial Regex DigitsRegex();

    public static string StripAnsi(string text)
        => string.IsNullOrEmpty(text) ? "" : AnsiRegex().Replace(text, "");

    /// <summary>
    /// Windscribe writes JSON log lines ahead of the actual CLI output.
    /// Drops log-only JSON lines while preserving pure single-object JSON payloads.
    /// </summary>
    public static string StripLogLines(string text)
    {
        var clean = StripAnsi(text);
        var lines = clean.Replace("\r\n", "\n").Split('\n');
        var nonJson = lines.Where(l => !l.TrimStart().StartsWith('{')).ToArray();
        var joined = string.Join('\n', nonJson).Trim();
        return string.IsNullOrEmpty(joined) ? clean.Trim() : joined;
    }

    public static Dictionary<string, string> KeyValuePairs(string text)
    {
        var result = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        var trimmed = StripAnsi(text).Trim();

        if (trimmed.StartsWith('{'))
        {
            try
            {
                using var doc = JsonDocument.Parse(trimmed);
                if (doc.RootElement.ValueKind == JsonValueKind.Object)
                {
                    foreach (var prop in doc.RootElement.EnumerateObject())
                    {
                        var key = prop.Name.Trim().ToLowerInvariant();
                        var val = prop.Value.ValueKind == JsonValueKind.String
                            ? (prop.Value.GetString() ?? "").Trim()
                            : prop.Value.ToString().Trim();
                        if (!string.IsNullOrEmpty(key) && !string.IsNullOrEmpty(val))
                            result[key] = val;
                    }
                }
            }
            catch
            {
                // Fall back to line-based parsing.
            }
        }

        foreach (var raw in trimmed.Replace("\r\n", "\n").Split('\n'))
        {
            var line = raw.Trim();
            int colon = line.IndexOf(':');
            if (colon <= 0) continue;
            var key = line[..colon].Trim().ToLowerInvariant();
            var value = line[(colon + 1)..].Trim();
            if (!string.IsNullOrEmpty(key) && !string.IsNullOrEmpty(value))
                result[key] = value;
        }

        return result;
    }

    public static string? ExtractIpv4(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        var match = Ipv4Regex().Match(text);
        return match.Success ? match.Value : null;
    }

    public static List<int> ParseIntList(string text)
    {
        var list = new List<int>();
        foreach (Match m in DigitsRegex().Matches(text ?? ""))
        {
            if (int.TryParse(m.Value, out int n))
                list.Add(n);
        }
        return list;
    }

    /// <summary>
    /// Parses strictly comma/whitespace-separated valid TCP/UDP port numbers (1..65535),
    /// rejecting error/usage prose lines so CLI errors containing numbers never become ports.
    /// </summary>
    public static List<int> ParsePortList(string text)
    {
        var clean = StripLogLines(text ?? "").Trim();
        if (string.IsNullOrEmpty(clean)) return new List<int>();
        var low = clean.ToLowerInvariant();
        string[] errorMarkers = ["error", "usage:", "unknown", "invalid", "not found", "failed", "warning"];
        if (errorMarkers.Any(low.Contains)) return new List<int>();

        var list = new List<int>();
        var seen = new HashSet<int>();
        foreach (var token in clean.Split([',', ' ', '\t', '\r', '\n'], StringSplitOptions.RemoveEmptyEntries))
        {
            if (!token.All(char.IsDigit) || !int.TryParse(token, out int n) || n < 1 || n > 65535)
                return new List<int>();
            if (seen.Add(n)) list.Add(n);
        }
        return list;
    }
}
