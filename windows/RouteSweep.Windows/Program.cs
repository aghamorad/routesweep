using System.Diagnostics;
using System.Drawing;
using System.IO.Pipes;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Windows.Forms;
using Microsoft.Win32;
using RouteSweep.Core;

namespace RouteSweep.Windows;

internal static class Program
{
    private const string MutexName = "Local\\RouteSweep_SingleInstance_v1";
    private const string WakePipeName = "RouteSweep_WakePipe_v1";

    private static readonly JsonSerializerOptions JsonOpts = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase
    };

    private static readonly SweepEngine Engine = new();
    private static string _html = "";
    private static byte[] _iconBytes = Array.Empty<byte>();
    private static string _token = "";
    private static string _baseUrl = "";
    private static NotifyIcon? _tray;

    [STAThread]
    static void Main()
    {
        using var mutex = new Mutex(initiallyOwned: true, MutexName, out bool isPrimary);
        if (!isPrimary)
        {
            TryWakeExistingInstance();
            return;
        }

        ApplicationConfiguration.Initialize();
        VpnClientLocator.RegistryInstallLocationLookup = LookupInstallLocationInRegistry;

        _html = LoadEmbeddedText("RouteSweep.Windows.index.html");
        _iconBytes = LoadEmbeddedBytes("RouteSweep.Windows.Icon.ico");
        _token = Convert.ToHexString(RandomNumberGenerator.GetBytes(16)).ToLowerInvariant();

        using var server = new LoopbackHttpServer(HandleHttpAsync);
        server.Start();
        _baseUrl = $"http://127.0.0.1:{server.Port}/?token={_token}";

        using var wakeCts = new CancellationTokenSource();
        _ = Task.Run(() => ListenForWakeSignalsAsync(wakeCts.Token));

        using var trayIcon = LoadTrayIcon();
        using var tray = new NotifyIcon
        {
            Icon = trayIcon,
            Text = $"RouteSweep v{BuildInfo.CurrentVersion} — Made by Morad",
            Visible = true
        };
        _tray = tray;

        var menu = new ContextMenuStrip();
        menu.Items.Add("Open RouteSweep", null, (_, _) => OpenAppWindow(_baseUrl));
        menu.Items.Add("Start Guided Tour", null, (_, _) => OpenAppWindow(_baseUrl + "&tour=1"));
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Open Log Folder", null, (_, _) => OpenLogFolder());
        menu.Items.Add("Check for Updates", null, (_, _) => OpenUrlSafe(BuildInfo.ReleasesUrl));
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("Quit RouteSweep", null, (_, _) => QuitCleanly(wakeCts));

        tray.ContextMenuStrip = menu;
        tray.DoubleClick += (_, _) => OpenAppWindow(_baseUrl);

        OpenAppWindow(_baseUrl, monitorExit: () =>
        {
            // When the dedicated app window closes and no sweep is running, exit cleanly (0% idle CPU).
            if (!Engine.IsRunning)
                QuitCleanly(wakeCts);
        });

        Application.Run();
        // Tray quit, browser quit, and updater restarts all unwind here. Do not
        // dispose the server/process while asynchronous vendor teardown is pending.
        Engine.Stop();
        Engine.WaitForIdleAsync().GetAwaiter().GetResult();
        var last = Engine.GetSnapshot();
        if (last.ErrorMessage?.StartsWith("Could not confirm ", StringComparison.Ordinal) == true)
            MessageBox.Show(last.ErrorMessage, "Check your VPN connection", MessageBoxButtons.OK, MessageBoxIcon.Warning);
    }

    private static void QuitCleanly(CancellationTokenSource wakeCts)
    {
        try { Engine.Stop(); } catch { }
        try { wakeCts.Cancel(); } catch { }
        try
        {
            if (_tray is not null) _tray.Visible = false;
        }
        catch { }
        try { Application.Exit(); } catch { }
    }

    private static void TryWakeExistingInstance()
    {
        try
        {
            using var client = new NamedPipeClientStream(".", WakePipeName, PipeDirection.Out);
            client.Connect(1200);
            var msg = Encoding.UTF8.GetBytes("OPEN");
            client.Write(msg, 0, msg.Length);
            client.Flush();
        }
        catch { }
    }

    private static async Task ListenForWakeSignalsAsync(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested)
        {
            try
            {
                await using var pipe = new NamedPipeServerStream(WakePipeName, PipeDirection.In, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous);
                await pipe.WaitForConnectionAsync(ct).ConfigureAwait(false);
                OpenAppWindow(_baseUrl);
            }
            catch (OperationCanceledException) { break; }
            catch { await Task.Delay(300, ct).ConfigureAwait(false); }
        }
    }

    private static Icon LoadTrayIcon()
    {
        try
        {
            var exe = Environment.ProcessPath;
            if (!string.IsNullOrEmpty(exe) && File.Exists(exe))
            {
                var extracted = Icon.ExtractAssociatedIcon(exe);
                if (extracted is not null) return extracted;
            }
        }
        catch { }

        try
        {
            if (_iconBytes.Length > 0)
            {
                using var ms = new MemoryStream(_iconBytes);
                return new Icon(ms);
            }
        }
        catch { }

        return (Icon)SystemIcons.Application.Clone();
    }

    private static void OpenAppWindow(string url, Action? monitorExit = null)
    {
        try
        {
            var profileDir = Path.Combine(AppPaths.LocalAppDataDirectory, "AppShell");
            Directory.CreateDirectory(profileDir);

            string? browser = FindChromiumAppHost();
            if (browser is not null)
            {
                var args =
                    $"--app=\"{url}\" " +
                    $"--user-data-dir=\"{profileDir}\" " +
                    "--window-size=1220,820 " +
                    "--no-first-run " +
                    "--no-default-browser-check " +
                    "--disable-extensions " +
                    "--disable-background-mode";

                var startedAt = DateTimeOffset.UtcNow;
                var proc = Process.Start(new ProcessStartInfo(browser, args)
                {
                    UseShellExecute = false
                });

                if (proc is not null && monitorExit is not null)
                {
                    _ = Task.Run(async () =>
                    {
                        try
                        {
                            await proc.WaitForExitAsync().ConfigureAwait(false);
                            // If browser stayed open > 2.5s before closing, user closed the window.
                            if ((DateTimeOffset.UtcNow - startedAt).TotalSeconds > 2.5)
                                monitorExit();
                        }
                        catch { }
                    });
                }
                return;
            }

            Process.Start(new ProcessStartInfo(url) { UseShellExecute = true });
        }
        catch { }
    }

    private static string? FindChromiumAppHost()
    {
        var pf86 = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86);
        var pf = Environment.GetFolderPath(Environment.SpecialFolder.ProgramFiles);
        var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);

        string[] candidates =
        [
            Path.Combine(pf86, "Microsoft", "Edge", "Application", "msedge.exe"),
            Path.Combine(pf, "Microsoft", "Edge", "Application", "msedge.exe"),
            Path.Combine(local, "Microsoft", "Edge", "Application", "msedge.exe"),
            Path.Combine(pf, "Google", "Chrome", "Application", "chrome.exe"),
            Path.Combine(pf86, "Google", "Chrome", "Application", "chrome.exe"),
            Path.Combine(local, "Google", "Chrome", "Application", "chrome.exe"),
            Path.Combine(pf, "BraveSoftware", "Brave-Browser", "Application", "brave.exe"),
            Path.Combine(local, "BraveSoftware", "Brave-Browser", "Application", "brave.exe")
        ];

        return candidates.FirstOrDefault(File.Exists);
    }

    private static string? LookupInstallLocationInRegistry(string[] keywords)
    {
        string[] subKeys =
        [
            @"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall",
            @"SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall"
        ];

        RegistryKey[] hives = [Registry.LocalMachine, Registry.CurrentUser];
        foreach (var hive in hives)
        {
            foreach (var sub in subKeys)
            {
                try
                {
                    using var root = hive.OpenSubKey(sub);
                    if (root is null) continue;
                    foreach (var name in root.GetSubKeyNames())
                    {
                        try
                        {
                            using var appKey = root.OpenSubKey(name);
                            var displayName = appKey?.GetValue("DisplayName") as string ?? "";
                            if (!keywords.Any(k => displayName.Contains(k, StringComparison.OrdinalIgnoreCase)))
                                continue;

                            var loc = (appKey?.GetValue("InstallLocation") as string)?.Trim().Trim('"');
                            if (!string.IsNullOrWhiteSpace(loc) && Directory.Exists(loc))
                                return loc;

                            var iconPath = (appKey?.GetValue("DisplayIcon") as string)?.Split(',')[0].Trim().Trim('"');
                            if (!string.IsNullOrWhiteSpace(iconPath) && File.Exists(iconPath))
                            {
                                var dir = Path.GetDirectoryName(iconPath);
                                if (!string.IsNullOrWhiteSpace(dir) && Directory.Exists(dir))
                                    return dir;
                            }
                        }
                        catch { }
                    }
                }
                catch { }
            }
        }
        return null;
    }

    private static async Task<HttpResponsePayload> HandleHttpAsync(HttpRequestContext req)
    {
        if (req.Path == "/" || req.Path == "/index.html")
        {
            return new HttpResponsePayload(200, "text/html; charset=utf-8", Encoding.UTF8.GetBytes(_html));
        }

        if (req.Path == "/favicon.ico")
        {
            return new HttpResponsePayload(200, "image/x-icon", _iconBytes);
        }

        if (!req.Headers.TryGetValue("X-RS-Token", out var supplied) || supplied != _token)
        {
            return JsonResp(403, new { error = "Forbidden" });
        }

        switch (req.Path)
        {
            case "/api/bootstrap":
                return JsonResp(200, await BuildBootstrapAsync().ConfigureAwait(false));

            case "/api/providers":
                return JsonResp(200, await ProbeAllProvidersAsync().ConfigureAwait(false));

            case "/api/provider/data":
            {
                var kind = ProviderKindExtensions.ParseId(req.Query.GetValueOrDefault("provider"));
                var prov = ProviderRegistry.Get(kind);
                var status = await prov.ProbeStatusAsync().ConfigureAwait(false);
                var locations = await prov.LoadLocationsAsync().ConfigureAwait(false);
                var protocols = await prov.ProtocolOptionsAsync().ConfigureAwait(false);
                return JsonResp(200, new
                {
                    provider = kind.ToApiId(),
                    displayName = kind.DisplayName(),
                    managesSystemTunnel = prov.ManagesSystemTunnel,
                    supportsPorts = kind.SupportsPorts(),
                    status,
                    locations,
                    protocols
                });
            }

            case "/api/locations/refresh":
            {
                var kind = ProviderKindExtensions.ParseId(req.Query.GetValueOrDefault("provider"));
                var prov = ProviderRegistry.Get(kind);
                int count = await prov.RefreshLocationsAsync().ConfigureAwait(false);
                var locations = await prov.LoadLocationsAsync().ConfigureAwait(false);
                return JsonResp(200, new { count, locations });
            }

            case "/api/sweep/start":
                return HandleStartSweep(req.Body);

            case "/api/sweep/stop":
                Engine.Stop();
                return JsonResp(200, new { ok = true, snapshot = Engine.GetSnapshot() });

            case "/api/sweep/status":
                return JsonResp(200, long.TryParse(req.Query.GetValueOrDefault("epoch"), out var epoch)
                    && int.TryParse(req.Query.GetValueOrDefault("count"), out var prefixCount)
                    ? Engine.GetStatusSnapshot(epoch, prefixCount) : Engine.GetSnapshot());

            case "/api/sweep/clear":
                Engine.ClearResults();
                return JsonResp(200, new { ok = true, snapshot = Engine.GetSnapshot() });

            case "/api/sweep/baseline":
                return HandleStartBaseline(req.Body);

            case "/api/export/csv":
            {
                var run = Engine.GetCurrentRun();
                var csv = RunHistory.ToCsv(run);
                var filename = RunHistory.SuggestedFileName(run);
                return new HttpResponsePayload(
                    200,
                    "text/csv; charset=utf-8",
                    Encoding.UTF8.GetBytes(csv),
                    new Dictionary<string, string>
                    {
                        ["Content-Disposition"] = $"attachment; filename=\"{filename}\""
                    });
            }

            case "/api/log/open":
                OpenLogFolder();
                return JsonResp(200, new { ok = true, path = AppPaths.LogDirectory });

            case "/api/update":
                return JsonResp(200, await UpdateChecker.CheckAsync().ConfigureAwait(false));

            case "/api/update/install":
            {
                var installRes = await UpdateChecker.DownloadAndStageWindowsUpdateAsync(
                    Environment.ProcessPath,
                    Environment.ProcessId).ConfigureAwait(false);
                if (installRes.Restarting)
                {
                    _ = Task.Run(async () =>
                    {
                        await Task.Delay(350).ConfigureAwait(false);
                        Engine.Stop();
                        if (_tray is not null) _tray.Visible = false;
                        Application.Exit();
                    });
                }
                return JsonResp(installRes.Ok ? 200 : 500, installRes);
            }

            case "/api/open-url":
            {
                using var doc = JsonDocument.Parse(req.Body);
                var url = doc.RootElement.TryGetProperty("url", out var u) ? (u.GetString() ?? "") : "";
                if (url.StartsWith("https://", StringComparison.OrdinalIgnoreCase))
                    OpenUrlSafe(url);
                return JsonResp(200, new { ok = true });
            }

            case "/api/quit":
                _ = Task.Run(async () =>
                {
                    await Task.Delay(120).ConfigureAwait(false);
                    Engine.Stop();
                    if (_tray is not null) _tray.Visible = false;
                    Application.Exit();
                });
                return JsonResp(200, new { ok = true });

            default:
                return JsonResp(404, new { error = "Unknown endpoint" });
        }
    }

    private static async Task<object> BuildBootstrapAsync()
    {
        var providers = await ProbeAllProvidersAsync().ConfigureAwait(false);
        var defaultProv = ProviderRegistry.Get(ProviderKind.Surfshark);
        var locations = await defaultProv.LoadLocationsAsync().ConfigureAwait(false);
        var protocols = await defaultProv.ProtocolOptionsAsync().ConfigureAwait(false);

        return new
        {
            version = BuildInfo.CurrentVersion,
            commit = BuildInfo.SourceCommit,
            os = RuntimeInformation.OSDescription,
            arch = RuntimeInformation.OSArchitecture.ToString(),
            logPath = AppPaths.LogFile,
            logDirectory = AppPaths.LogDirectory,
            starterCountries = RouteTargetBuilder.StarterCountries,
            providers,
            defaultProvider = new
            {
                provider = ProviderKind.Surfshark.ToApiId(),
                displayName = ProviderKind.Surfshark.DisplayName(),
                managesSystemTunnel = defaultProv.ManagesSystemTunnel,
                supportsPorts = ProviderKind.Surfshark.SupportsPorts(),
                locations,
                protocols
            },
            snapshot = Engine.GetSnapshot()
        };
    }

    private static async Task<object> ProbeAllProvidersAsync()
    {
        var tasks = ProviderRegistry.All.Select(async p =>
        {
            var st = await p.ProbeStatusAsync().ConfigureAwait(false);
            return (p.Kind, st);
        });
        var results = await Task.WhenAll(tasks).ConfigureAwait(false);
        var (genericVpnUp, adapterName) = VpnClientLocator.DetectActiveVpnAdapter();

        var dict = new Dictionary<string, ProviderStatus>();
        string? activeVpnName = null;
        foreach (var (kind, st) in results)
        {
            dict[kind.ToApiId()] = st;
            if (st.Tunnel == TunnelState.Connected && activeVpnName is null)
                activeVpnName = kind.DisplayName();
        }
        if (activeVpnName is null && genericVpnUp)
            activeVpnName = adapterName ?? "Active VPN";

        return new
        {
            statuses = dict,
            activeVpn = activeVpnName,
            detectedCount = results.Count(r => r.st.AppPath is not null || (r.Kind != ProviderKind.Surfshark && r.st.Installed))
        };
    }

    private static HttpResponsePayload HandleStartSweep(byte[] body)
    {
        using var doc = JsonDocument.Parse(body);
        var root = doc.RootElement;

        var kind = ProviderKindExtensions.ParseId(root.TryGetProperty("provider", out var pEl) ? pEl.GetString() : null);
        var prov = ProviderRegistry.Get(kind);
        var locations = prov.LoadLocationsAsync().GetAwaiter().GetResult();
        var protocols = prov.ProtocolOptionsAsync().GetAwaiter().GetResult();

        var selectedKeys = root.TryGetProperty("selectedKeys", out var kEl) && kEl.ValueKind == JsonValueKind.Array
            ? kEl.EnumerateArray().Select(x => x.GetString() ?? "").Where(s => !string.IsNullOrEmpty(s)).ToList()
            : new List<string>();
        bool perDatacenter = root.TryGetProperty("perDatacenter", out var dcEl) && dcEl.GetBoolean();
        var selectedProtocols = root.TryGetProperty("selectedProtocols", out var prEl) && prEl.ValueKind == JsonValueKind.Array
            ? prEl.EnumerateArray().Select(x => x.GetString() ?? "").Where(s => !string.IsNullOrEmpty(s)).ToList()
            : new List<string>();
        var selectedPorts = root.TryGetProperty("selectedPorts", out var ptEl) && ptEl.ValueKind == JsonValueKind.Array
            ? ptEl.EnumerateArray().Select(x => x.GetInt32()).ToList()
            : new List<int>();

        var opts = ParseSweepOptions(root);
        var probeHost = root.TryGetProperty("probeHost", out var hEl) ? (hEl.GetString() ?? "1.1.1.1") : "1.1.1.1";
        var probeUrl = root.TryGetProperty("probeUrl", out var uEl)
            ? (uEl.GetString() ?? "https://www.cloudflare.com/cdn-cgi/trace")
            : "https://www.cloudflare.com/cdn-cgi/trace";

        var targets = RouteTargetBuilder.Build(kind, locations, protocols, selectedKeys, perDatacenter, selectedProtocols, selectedPorts);
        if (targets.Count == 0)
            return JsonResp(400, new { error = "Pick at least one country, server, protocol, and port first." });

        bool started = Engine.Start(prov, targets, opts, probeHost, probeUrl);
        return JsonResp(started ? 200 : 409, new { ok = started, total = targets.Count, snapshot = Engine.GetSnapshot() });
    }

    private static HttpResponsePayload HandleStartBaseline(byte[] body)
    {
        using var doc = JsonDocument.Parse(body);
        var root = doc.RootElement;
        var opts = ParseSweepOptions(root);
        var probeHost = root.TryGetProperty("probeHost", out var hEl) ? (hEl.GetString() ?? "1.1.1.1") : "1.1.1.1";
        var probeUrl = root.TryGetProperty("probeUrl", out var uEl)
            ? (uEl.GetString() ?? "https://www.cloudflare.com/cdn-cgi/trace")
            : "https://www.cloudflare.com/cdn-cgi/trace";

        bool started = Engine.MeasureBaseline(probeHost, probeUrl, opts);
        return JsonResp(started ? 200 : 409, new { ok = started, snapshot = Engine.GetSnapshot() });
    }

    private static SweepOptions ParseSweepOptions(JsonElement root)
    {
        var opts = new SweepOptions();
        if (!root.TryGetProperty("options", out var oEl) || oEl.ValueKind != JsonValueKind.Object)
            return opts;

        if (oEl.TryGetProperty("connectTimeout", out var v1)) opts.ConnectTimeout = Math.Clamp(v1.GetDouble(), 5, 120);
        if (oEl.TryGetProperty("pingCount", out var v2)) opts.PingCount = Math.Clamp(v2.GetInt32(), 1, 20);
        if (oEl.TryGetProperty("runFetchProbe", out var v3)) opts.RunFetchProbe = v3.GetBoolean();
        if (oEl.TryGetProperty("settleSeconds", out var v4)) opts.SettleSeconds = Math.Clamp(v4.GetDouble(), 0, 5);
        if (oEl.TryGetProperty("cooldownSeconds", out var v5)) opts.CooldownSeconds = Math.Clamp(v5.GetDouble(), 0, 5);
        if (oEl.TryGetProperty("randomizeOrder", out var v6)) opts.RandomizeOrder = v6.GetBoolean();
        if (oEl.TryGetProperty("keepLog", out var v7)) opts.KeepLog = v7.GetBoolean();
        return opts;
    }

    private static void OpenLogFolder()
    {
        try
        {
            Directory.CreateDirectory(AppPaths.LogDirectory);
            Process.Start(new ProcessStartInfo("explorer.exe", $"\"{AppPaths.LogDirectory}\"") { UseShellExecute = true });
        }
        catch { }
    }

    private static void OpenUrlSafe(string url)
    {
        try { Process.Start(new ProcessStartInfo(url) { UseShellExecute = true }); } catch { }
    }

    private static HttpResponsePayload JsonResp(int status, object data)
        => new(status, "application/json; charset=utf-8", JsonSerializer.SerializeToUtf8Bytes(data, JsonOpts));

    private static string LoadEmbeddedText(string name)
    {
        var asm = Assembly.GetExecutingAssembly();
        using var stream = asm.GetManifestResourceStream(name)
            ?? throw new InvalidOperationException($"Missing embedded resource {name}");
        using var reader = new StreamReader(stream, Encoding.UTF8);
        return reader.ReadToEnd();
    }

    private static byte[] LoadEmbeddedBytes(string name)
    {
        var asm = Assembly.GetExecutingAssembly();
        using var stream = asm.GetManifestResourceStream(name);
        if (stream is null) return Array.Empty<byte>();
        using var ms = new MemoryStream();
        stream.CopyTo(ms);
        return ms.ToArray();
    }
}
