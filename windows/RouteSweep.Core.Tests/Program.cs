using RouteSweep.Core;

namespace RouteSweep.Core.Tests;

internal static class Program
{
    private static int _passed;
    private static int _failed;

    static async Task<int> Main()
    {
        Console.WriteLine("RouteSweep.Core Permanent Regression Test Suite");
        Console.WriteLine("===============================================");

        Run("TunnelState parsing handles all vendor states", TestTunnelStateParsing);
        Run("Windscribe 2.25.8+ schema rename regression", TestWindscribe2258SchemaRegression);
        Run("Windscribe legacy schema + JSON log prefix stripping", TestWindscribeLegacyAndJsonLogs);
        Run("Windscribe CLI locations parsing", TestWindscribeCliLocations);
        Run("Windscribe embedded locations.json loads cleanly", TestEmbeddedWindscribeLocations);
        Run("ExpressVPN 14.3.1+ 'Connected to <region>' regression", TestExpressVpn1431Schema);
        Run("ExpressVPN multi-word ISO region slug matcher", TestExpressVpnRegionSlugs);
        Run("Surfshark schema-tolerant clusters.json parser", TestSurfsharkClustersSchemaVariants);
        Run("Surfshark embedded clusters.json loads 150+ clusters", TestEmbeddedSurfsharkClusters);
        Run("Verdict classification & failed-fetch rule", TestVerdictAndScoring);
        Run("Native ping sample math (avg, jitter, packet loss)", TestPingSampleMath);
        Run("Cloudflare trace fetch body parser", TestFetchBodyParser);
        Run("Route target builder deduplication & port filtering", TestRouteTargetBuilder);
        Run("RFC 4180 CSV export escaping", TestCsvExport);
        Run("Markdown SweepLog formatting & pipe escaping", TestSweepLogFormatting);
        Run("Semver update comparison", TestSemverComparison);
        Run("In-app updater selects right Windows arch asset & checksums", TestUpdateAssetSelection);
        Run("In-app updater parses SHA256SUMS.txt cleanly", TestSha256SumsParsing);
        Run("10-Minute Lazy Mode strictly excludes Israel and fits 600s budget", TestLazyModePlanner);
        await RunAsync("Surfshark direct provider never manages system tunnel", TestSurfsharkSafetyInvariant);
        await RunAsync("SweepEngine instant stop & cancellation safety", TestSweepEngineCancellation);

        Console.WriteLine("===============================================");
        Console.WriteLine($"Passed: {_passed}, Failed: {_failed}");
        return _failed == 0 ? 0 : 1;
    }

    private static void Run(string name, Action test)
    {
        try
        {
            test();
            _passed++;
            Console.WriteLine($"  [PASS] {name}");
        }
        catch (Exception ex)
        {
            _failed++;
            Console.WriteLine($"  [FAIL] {name}: {ex.Message}");
        }
    }

    private static async Task RunAsync(string name, Func<Task> test)
    {
        try
        {
            await test();
            _passed++;
            Console.WriteLine($"  [PASS] {name}");
        }
        catch (Exception ex)
        {
            _failed++;
            Console.WriteLine($"  [FAIL] {name}: {ex.Message}");
        }
    }

    private static void Assert(bool cond, string message)
    {
        if (!cond) throw new Exception(message);
    }

    private static void TestTunnelStateParsing()
    {
        Assert(TunnelStateParser.Parse("Connected: Germany - Frankfurt") == TunnelState.Connected, "Connected");
        Assert(TunnelStateParser.Parse("Connected to germany-frankfurt-1") == TunnelState.Connected, "Connected to");
        Assert(TunnelStateParser.Parse("Disconnected") == TunnelState.Disconnected, "Disconnected");
        Assert(TunnelStateParser.Parse("Connecting...") == TunnelState.Connecting, "Connecting");
        Assert(TunnelStateParser.Parse("Reconnecting") == TunnelState.Connecting, "Reconnecting");
        Assert(TunnelStateParser.Parse("Disconnecting") == TunnelState.Disconnecting, "Disconnecting");
        Assert(TunnelStateParser.Parse("") == TunnelState.Unknown, "Empty -> Unknown");
    }

    // Regression test for failure: Windscribe 2.25.8 renamed "Login state:" -> "Login:" and "Connect state:" -> "Connection:"
    private static void TestWindscribe2258SchemaRegression()
    {
        const string sample = """
            {"tm":"2026-11-29 12:00:00","lvl":"info","msg":"IPC connected"}
            Login: Logged in
            Connection: Connected: Turkey - Istanbul
            IP: 185.107.56.20
            Internet: Available
            """;
        var st = WindscribeProvider.ParseStatusText(sample, @"C:\Program Files\Windscribe\windscribe-cli.exe", "2.25.8");
        Assert(st.Installed, "Installed");
        Assert(st.LoggedIn, "Must detect LoggedIn under 2.25.8 'Login:' key");
        Assert(st.Tunnel == TunnelState.Connected, "Must detect Connected under 2.25.8 'Connection:' key");
        Assert(st.PublicIp == "185.107.56.20", $"Expected IPv4 185.107.56.20, got {st.PublicIp}");
        Assert(st.Advisory is null, "Advisory should be null when logged in");
    }

    private static void TestWindscribeLegacyAndJsonLogs()
    {
        const string sample = """
            {"ts":12345,"msg":"starting"}
            \u001b[32mLogin state: Not logged in\u001b[0m
            Connect state: Disconnected
            """;
        var st = WindscribeProvider.ParseStatusText(sample, "windscribe-cli.exe");
        Assert(!st.LoggedIn, "Not logged in must be false");
        Assert(st.Tunnel == TunnelState.Disconnected, "Disconnected");
        Assert(st.Advisory is not null, "Must advise signing in");
    }

    private static void TestWindscribeCliLocations()
    {
        const string sample = """
            Best Location
            US East - New York - Empire (Pro)
            Germany - Frankfurt - Castle
            UK - London - Crumpets
            """;
        var locs = WindscribeProvider.ParseLocationsFromCliText(sample);
        Assert(locs.Count == 3, $"Expected 3 parsed locations, got {locs.Count}");
        Assert(locs.Any(l => l.Country == "United States" && l.City == "New York" && l.Node == "Empire"), "US East normalization");
        Assert(locs.Any(l => l.Country == "United Kingdom" && l.City == "London" && l.CountryCode == "GB"), "UK normalization");
    }

    private static void TestEmbeddedWindscribeLocations()
    {
        var prov = new WindscribeProvider();
        var locs = prov.LoadLocationsAsync().GetAwaiter().GetResult();
        Assert(locs.Count >= 50, $"Expected embedded Windscribe locations >= 50, got {locs.Count}");
    }

    // Regression test for failure: ExpressVPN 14.3.1+ returns "Connected to germany-frankfurt-1" on first line
    private static void TestExpressVpn1431Schema()
    {
        const string sample = """
            Connected to germany-frankfurt-1
            Protocol in use: lightwayudp
            """;
        var st = ExpressVpnProvider.ParseStatusText(sample, "expressvpnctl.exe", null, "194.36.25.10", "14.3.1");
        Assert(st.Installed && st.LoggedIn, "Installed & logged in");
        Assert(st.Tunnel == TunnelState.Connected, "Tunnel Connected");
        Assert(st.Detail.Contains("germany-frankfurt-1"), $"Detail should include region slug, got: {st.Detail}");
        Assert(st.Detail.Contains("lightwayudp"), "Detail should include protocol");
        Assert(st.PublicIp == "194.36.25.10", "VPN IP extracted");
    }

    private static void TestExpressVpnRegionSlugs()
    {
        var a = ExpressVpnProvider.DescribeRegion("isle-of-man");
        Assert(a.Country == "Isle of Man" && a.CountryCode == "IM", $"Expected Isle of Man, got {a.Country}/{a.CountryCode}");

        var b = ExpressVpnProvider.DescribeRegion("south-korea-seoul-2");
        Assert(b.Country == "South Korea" && b.City == "Seoul #2", $"Expected South Korea / Seoul #2, got {b.Country} / {b.City}");

        var c = ExpressVpnProvider.DescribeRegion("usa-new-york");
        Assert(c.Country == "United States" && c.CountryCode == "US" && c.City == "New York", $"Expected US New York, got {c.Country} {c.City}");
    }

    private static void TestSurfsharkClustersSchemaVariants()
    {
        const string json = """
            [
              {"country":"Turkey","countryCode":"TR","location":"Istanbul","connectionName":"tr-ist.prod.surfshark.com"},
              {"countryName":"Germany","code":"de","city":"Frankfurt","hostname":"de-fra.prod.surfshark.com"}
            ]
            """;
        var locs = SurfsharkProvider.ParseClustersJson(json);
        Assert(locs.Count == 2, $"Expected 2 clusters, got {locs.Count}");
        Assert(locs[0].Country == "Germany" && locs[0].CountryCode == "DE", "Sorted + uppercased code");
        Assert(locs[1].City == "Istanbul" && locs[1].Node == "tr-ist.prod.surfshark.com", "Istanbul node");
    }

    private static void TestEmbeddedSurfsharkClusters()
    {
        var prov = new SurfsharkProvider();
        var locs = prov.LoadLocationsAsync().GetAwaiter().GetResult();
        Assert(locs.Count >= 100, $"Expected 100+ embedded Surfshark clusters, got {locs.Count}");
        Assert(locs.Any(l => l.Country == "Turkey"), "Must contain Turkey");
        Assert(locs.Any(l => l.Country == "Germany"), "Must contain Germany");
    }

    private static void TestVerdictAndScoring()
    {
        var loc = new VpnLocation("id1", "Istanbul", "tr-ist", "Turkey", "TR", "Europe", false);
        var target = new RouteTarget(ProviderKind.Surfshark, loc, "tr-ist", "openvpntcp", null);

        // Rule: Fetch failed = Failed verdict even if ping looks awesome!
        var hollow = new SweepResult { Target = target, PingMs = 22, PacketLoss = 0, FetchSucceeded = false };
        Assert(hollow.Verdict == RouteVerdict.Failed, "Failed fetch must always be Failed verdict");

        var exc = new SweepResult { Target = target, ConnectSeconds = 0.2, PingMs = 55, PacketLoss = 0, FetchSeconds = 0.2, FetchSucceeded = true };
        Assert(exc.Verdict == RouteVerdict.Excellent, "55ms 0% loss -> Excellent");

        var good = new SweepResult { Target = target, ConnectSeconds = 0.5, PingMs = 120, PacketLoss = 0, FetchSeconds = 0.5, FetchSucceeded = true };
        Assert(good.Verdict == RouteVerdict.Good, "120ms 0% loss -> Good");
        Assert(exc.Score < good.Score, "Excellent must score lower (better) than Good");
        Assert(good.Score < hollow.Score, "Good must score better than Failed");
    }

    private static void TestPingSampleMath()
    {
        var sample = Probes.ComputePingSample(4, [40.0, 60.0, 50.0]);
        Assert(sample.Transmitted == 4 && sample.Received == 3, "3/4 received");
        Assert(Math.Abs(sample.AvgMs - 50.0) < 0.01, $"Expected avg 50, got {sample.AvgMs}");
        Assert(Math.Abs(sample.Loss - 0.25) < 0.01, $"Expected 25% loss, got {sample.Loss}");
        Assert(sample.StddevMs > 8.0 && sample.StddevMs < 8.5, $"Expected stddev ~8.16, got {sample.StddevMs}");
    }

    private static void TestFetchBodyParser()
    {
        const string body = "fl=123\nh=www.cloudflare.com\nip=198.51.100.7\nloc=DE\ntls=TLSv1.3\n";
        var sample = Probes.ParseFetchBody(body, 0.42, 200);
        Assert(sample.Succeeded, "200 with body should succeed");
        Assert(sample.ExitIp == "198.51.100.7", "Exit IP parsed");
        Assert(sample.ExitCountry == "DE", "Exit Country parsed");
    }

    private static void TestRouteTargetBuilder()
    {
        var locs = new List<VpnLocation>
        {
            new("DE|Frankfurt|Castle", "Frankfurt", "Castle", "Germany", "DE", "Europe", false),
            new("DE|Frankfurt|Wurstchen", "Frankfurt", "Wurstchen", "Germany", "DE", "Europe", false)
        };
        var protos = new List<ProtocolOption>
        {
            new("tcp", "TCP", "", [443, 80]),
            new("ikev2", "IKEv2", "", [500])
        };

        var cityTargets = RouteTargetBuilder.Build(ProviderKind.Windscribe, locs, protos, ["DE|Frankfurt"], perDatacenter: false, ["tcp", "ikev2"], [443]);
        Assert(cityTargets.Count == 1, $"Only tcp:443 matches port 443, got {cityTargets.Count}");
        Assert(cityTargets[0].RouteLabel == "tcp:443", "Route label tcp:443");

        var dcTargets = RouteTargetBuilder.Build(ProviderKind.Windscribe, locs, protos, ["DE|Frankfurt|Castle", "DE|Frankfurt|Wurstchen"], perDatacenter: true, ["tcp"], [443, 80]);
        Assert(dcTargets.Count == 4, $"2 datacenters x 2 ports = 4 targets, got {dcTargets.Count}");
    }

    private static void TestCsvExport()
    {
        var loc = new VpnLocation("1", "Frankfurt, Main", "node\"1", "Germany", "DE", "Europe", false);
        var target = new RouteTarget(ProviderKind.Surfshark, loc, "node\"1", "openvpntcp", null);
        var run = new SweepRun
        {
            Provider = ProviderKind.Surfshark,
            Results = [new SweepResult { Target = target, PingMs = 64.2, FetchSucceeded = true, ConnectSeconds = 0.25, FetchSeconds = 0.25 }]
        };
        var csv = RunHistory.ToCsv(run);
        Assert(csv.Contains("\"Frankfurt, Main\""), "Comma field must be RFC 4180 quoted");
        Assert(csv.Contains("\"node\"\"1\""), "Embedded quotes must be doubled");
    }

    private static void TestSweepLogFormatting()
    {
        var loc = new VpnLocation("1", "Istanbul | West", "tr-ist", "Turkey", "TR", "Europe", false);
        var target = new RouteTarget(ProviderKind.Surfshark, loc, "tr-ist", "openvpntcp", null);
        var run = new SweepRun
        {
            Provider = ProviderKind.Surfshark,
            Results = [new SweepResult { Target = target, PingMs = 45, FetchSucceeded = true, ConnectSeconds = 0.15, FetchSeconds = 0.15 }]
        };
        var md = SweepLog.FormatSection(run);
        Assert(md.Contains("### Worked"), "Must contain Worked section");
        Assert(md.Contains("Istanbul / West"), "Raw pipes inside table cells must be sanitized");
    }

    private static void TestSemverComparison()
    {
        Assert(UpdateChecker.IsNewerVersion("0.4.1", "0.4.0"), "Patch bump");
        Assert(UpdateChecker.IsNewerVersion("1.0.0", "0.9.9"), "Major bump");
        Assert(!UpdateChecker.IsNewerVersion("0.4.0", "0.4.0"), "Same version");
        Assert(!UpdateChecker.IsNewerVersion("0.3.9", "0.4.0"), "Older version");
    }

    private static void TestUpdateAssetSelection()
    {
        const string json = """
            {
              "assets": [
                {"name":"RouteSweep-0.5.0-Windows-x64.zip","browser_download_url":"https://example.com/x64.zip"},
                {"name":"RouteSweep-0.5.0-Windows-arm64.zip","browser_download_url":"https://example.com/arm64.zip"},
                {"name":"SHA256SUMS.txt","browser_download_url":"https://example.com/SHA256SUMS.txt"}
              ]
            }
            """;
        using var doc = System.Text.Json.JsonDocument.Parse(json);
        var x64 = UpdateChecker.SelectWindowsAsset(doc.RootElement, System.Runtime.InteropServices.Architecture.X64);
        Assert(x64.AssetName == "RouteSweep-0.5.0-Windows-x64.zip" && x64.ChecksumsUrl == "https://example.com/SHA256SUMS.txt", "x64 asset match");
        var arm = UpdateChecker.SelectWindowsAsset(doc.RootElement, System.Runtime.InteropServices.Architecture.Arm64);
        Assert(arm.AssetName == "RouteSweep-0.5.0-Windows-arm64.zip", "arm64 asset match");
    }

    private static void TestSha256SumsParsing()
    {
        const string sums = "c520e0e15da612a0bd6fff6c7eb202c45fdcdd218e67566773941c09e3714275  RouteSweep-0.4.1-Windows-x64.zip\n";
        var hash = UpdateChecker.ParseExpectedSha256(sums, "RouteSweep-0.4.1-Windows-x64.zip");
        Assert(hash == "c520e0e15da612a0bd6fff6c7eb202c45fdcdd218e67566773941c09e3714275", "Parsed exact 64-char sha256");
        Assert(UpdateChecker.ParseExpectedSha256(sums, "missing.zip") is null, "Missing asset returns null");
        Assert(UpdateChecker.IsAllowedUpdateUrl("https://github.com/aghamorad/routesweep/releases/download/v0.4.3/SHA256SUMS.txt"), "Official github.com HTTPS allowed");
        Assert(UpdateChecker.IsAllowedUpdateUrl("https://objects.githubusercontent.com/some/asset.zip"), "objects.githubusercontent.com HTTPS allowed");
        Assert(!UpdateChecker.IsAllowedUpdateUrl("http://github.com/aghamorad/routesweep/releases/latest"), "HTTP scheme rejected");
        Assert(!UpdateChecker.IsAllowedUpdateUrl("https://evil.example.com/RouteSweep.zip"), "Non-GitHub host rejected");
    }

    private static async Task TestSurfsharkSafetyInvariant()
    {
        var prov = new SurfsharkProvider();
        Assert(!prov.ManagesSystemTunnel, "Surfshark MUST NEVER manage or disconnect system tunnel");
        await prov.DisconnectAsync(); // Must be a safe no-op.
    }

    private static async Task TestSweepEngineCancellation()
    {
        var engine = new SweepEngine();
        var fakeProvider = new SlowFakeProvider();
        var loc = new VpnLocation("fake", "TestCity", "test.invalid", "TestLand", "TL", "Test", false);
        var targets = Enumerable.Range(0, 5)
            .Select(i => new RouteTarget(ProviderKind.Surfshark, loc, $"node-{i}.invalid", "openvpntcp", null))
            .ToList();

        Assert(engine.Start(fakeProvider, targets, new SweepOptions(), "1.1.1.1", "https://example.com"), "Engine should start");
        await Task.Delay(120);
        engine.Stop();
        await Task.Delay(100);
        Assert(!engine.IsRunning, "Engine must stop immediately upon Stop()");
    }

    private static void TestLazyModePlanner()
    {
        var locs = new List<VpnLocation>
        {
            new("il-tlv", "Tel Aviv", "il-tlv.prod.surfshark.com", "Israel", "IL", "Middle East", false),
            new("tr-ist", "Istanbul", "tr-ist.prod.surfshark.com", "Turkey", "TR", "Europe", false),
            new("de-fra", "Frankfurt", "de-fra.prod.surfshark.com", "Germany", "DE", "Europe", false),
            new("nl-ams", "Amsterdam", "nl-ams.prod.surfshark.com", "Netherlands", "NL", "Europe", false),
        };
        var protos = new List<ProtocolOption>
        {
            new("dausos", "Dausos", "", Array.Empty<int>()),
            new("wireguard", "WireGuard", "", Array.Empty<int>()),
            new("openvpntcp", "OpenVPN TCP", "", Array.Empty<int>()),
        };
        Assert(LazySweepPlanner.IsExcluded(locs[0]), "Israel (IL) must be excluded");
        var plan = LazySweepPlanner.Plan(locs, protos, managesSystemTunnel: false);
        Assert(!plan.CountryNames.Contains("Israel"), "Lazy plan must never contain Israel");
        Assert(!plan.DatacenterIds.Contains("il-tlv"), "Lazy plan must never contain Tel Aviv");
        Assert(plan.CountryNames.Count == 3, $"Expected 3 non-Israel countries, got {plan.CountryNames.Count}");
        Assert(plan.EstimatedSeconds <= 600.0, "Lazy plan must fit inside 600s budget");
    }

    private sealed class SlowFakeProvider : IVpnProvider
    {
        public ProviderKind Kind => ProviderKind.Surfshark;
        public string DisplayName => "Fake";
        public bool ManagesSystemTunnel => false;
        public Task<ProviderStatus> ProbeStatusAsync(CancellationToken ct = default) => Task.FromResult(ProviderStatus.Unavailable(false));
        public Task<IReadOnlyList<VpnLocation>> LoadLocationsAsync(CancellationToken ct = default) => Task.FromResult<IReadOnlyList<VpnLocation>>(Array.Empty<VpnLocation>());
        public Task<IReadOnlyList<ProtocolOption>> ProtocolOptionsAsync(CancellationToken ct = default) => Task.FromResult<IReadOnlyList<ProtocolOption>>(Array.Empty<ProtocolOption>());
        public Task<int> RefreshLocationsAsync(CancellationToken ct = default) => Task.FromResult(0);
        public Task PrepareAsync(RouteTarget target, CancellationToken ct = default) => Task.CompletedTask;
        public Task BeginConnectAsync(RouteTarget target, CancellationToken ct = default) => Task.CompletedTask;
        public Task DisconnectAsync(CancellationToken ct = default) => Task.CompletedTask;
        public Task<TunnelState> TunnelStateAsync(CancellationToken ct = default) => Task.FromResult(TunnelState.Disconnected);
        public async Task<SweepResult?> ProbeDirectRouteAsync(RouteTarget target, SweepOptions options, string probeHost, string probeUrl, CancellationToken ct = default)
        {
            await Task.Delay(5000, ct);
            return new SweepResult { Target = target, FetchSucceeded = true, PingMs = 40 };
        }
    }
}
