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
        Run("ExpressVPN connectIdentifier uses raw slug & unique IDs (no empty-city collision)", TestExpressVpnConnectIdentifierAndSlugs);
        Run("Surfshark standard clusters sort before static IP & honest protocol availability", TestSurfsharkStandardBeforeStaticAndHonesty);
        Run("Windscribe JSON normalizes US/Canada regions & deduplicates IDs", TestWindscribeJsonNormalization);
        await RunAsync("SweepEngine accounting invariant on nil direct probe & cancel+resume", TestSweepEngineAccountingAndResume);
        await RunAsync("SweepEngine startup grace prevents premature abort on slow connect", TestSweepEngineSlowConnectGrace);
        await RunAsync("SweepEngine terminal auth error skips remaining targets cleanly", TestSweepEngineTerminalAuthAbort);
        Run("Shared parity_fixture_v1.json matches across macOS & Windows + malformed/empty CLI states", TestSharedParityFixtureV1);
        await RunAsync("SweepEngine delayed-last normal completion (NO Stop) + Stop zero-late-callback & resume", TestDelayedLastCompletionAndZeroLateCallbacks);
        Run("Surfshark Luxembourg/Stockholm (-ste/-sto) stay standard (no false static classification)", TestSurfsharkNonStaticHyphenStRegression);
        Run("Malformed CLI catalogs/ports rejected & ExpressVPN Not activated handled", TestMalformedCatalogPortsAndExpressAuth);
        await RunAsync("Surfshark unsupported protocol skipped honestly instead of probing TCP", TestSurfsharkUnsupportedProtocolSkipped);

        Run("Portfolio: country-scoped cache and distinct unknown-country rows", TestCountryScopedCliCatalog);
        Run("Portfolio: a globally ambiguous CLI command is not routable", TestAmbiguousCliTarget);
        await RunAsync("Portfolio: only verified protocol/ports are routable", TestConfirmedCapabilities);
        await RunAsync("Portfolio: canceled sticky vendor tunnel records a failure", TestStickyTeardown);

        await RunAsync("Lean: append cursor, invalid cursor, replacement and clear", TestSnapshotCursor);
        Console.WriteLine("===============================================");
        Console.WriteLine($"Passed: {_passed}, Failed: {_failed}");
        return _failed == 0 && _passed > 0 ? 0 : 1;
    }

    private static void Run(string name, Action test)
    {
        if (Environment.GetEnvironmentVariable("ROUTES_QA_CASE_PREFIX") is { Length: > 0 } prefix && !name.StartsWith(prefix, StringComparison.Ordinal)) return;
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
        if (Environment.GetEnvironmentVariable("ROUTES_QA_CASE_PREFIX") is { Length: > 0 } prefix && !name.StartsWith(prefix, StringComparison.Ordinal)) return;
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

    private static void TestCountryScopedCliCatalog()
    {
        var meta = new VpnLocation("US|Shared|Echo", "Shared", "Echo", "United States", "US", "NA", false);
        var rows = WindscribeProvider.ParseLocationsFromCliText("North Isles - Shared - Echo (Pro)\nSouth Isles - Shared - Echo", [meta]);
        Assert(rows.Count == 2 && rows.All(r => r.CountryCode == "" && r.Continent == "")
            && rows.Single(r => r.Country == "North Isles").IsPremium, $"Cross-country enrichment: {string.Join(", ", rows.Select(r => r.Id))}");
    }

    private static void TestAmbiguousCliTarget()
    {
        var rows = new[] { "GB", "US" }.Select(code => new VpnLocation($"{code}|Shared|Echo", "Shared", "Echo", code, code, "", false)).ToList();
        var proto = new ProtocolOption("tcp", "TCP", "", [443]);
        foreach (bool dc in new[] { false, true })
        {
            var results = RouteTargetBuilder.Build(ProviderKind.Windscribe, rows, [proto], [dc ? rows[0].Id : "GB|Shared"], dc, ["tcp"], [443]);
            Assert(results.Count == 0, $"Planned ambiguous CLI command: {string.Join(", ", results.Select(r => r.Identifier))}");
        }
    }

    private static async Task TestConfirmedCapabilities()
    {
        const string help = "protocol udp, newproto\nprotocol options are not available";
        var outp = await WindscribeProvider.DiscoverProtocolsAsync(true, help, (id, _) =>
            Task.FromResult<string?>(id switch { "udp" => "443, 8443", "newproto" => "9443", _ => null }));
        var live = outp.Where(p => p.Availability == ProtocolAvailability.LiveTunnel).ToList();
        Assert(live.Select(p => p.Id).SequenceEqual(["udp", "newproto"]) && live[1].Ports.SequenceEqual([9443])
            && outp.All(p => p.Id != "options"), $"Marked live: {string.Join(", ", live.Select(p => p.Id))}");
    }

    private sealed class StickyConnectProvider : IVpnProvider
    {
        public readonly TaskCompletionSource Entered = new(TaskCreationOptions.RunContinuationsAsynchronously);
        public readonly TaskCompletionSource Release = new(TaskCreationOptions.RunContinuationsAsynchronously);
        private volatile bool _connected;
        public ProviderKind Kind => ProviderKind.Windscribe;
        public string DisplayName => "Fixture";
        public bool ManagesSystemTunnel => true;
        public Task<ProviderStatus> ProbeStatusAsync(CancellationToken ct = default) => Task.FromResult(ProviderStatus.Unavailable(true));
        public Task<IReadOnlyList<VpnLocation>> LoadLocationsAsync(CancellationToken ct = default) => Task.FromResult<IReadOnlyList<VpnLocation>>([]);
        public Task<IReadOnlyList<ProtocolOption>> ProtocolOptionsAsync(CancellationToken ct = default) => Task.FromResult<IReadOnlyList<ProtocolOption>>([]);
        public Task<int> RefreshLocationsAsync(CancellationToken ct = default) => Task.FromResult(0);
        public Task PrepareAsync(RouteTarget target, CancellationToken ct = default) => Task.CompletedTask;
        public async Task BeginConnectAsync(RouteTarget target, CancellationToken ct = default) { Entered.SetResult(); await Release.Task; _connected = true; }
        public Task DisconnectAsync(CancellationToken ct = default) => Task.CompletedTask;
        public Task<TunnelState> TunnelStateAsync(CancellationToken ct = default) => Task.FromResult(_connected ? TunnelState.Connected : TunnelState.Disconnected);
        public Task<SweepResult?> ProbeDirectRouteAsync(RouteTarget t, SweepOptions o, string h, string u, CancellationToken ct = default) => throw new NotSupportedException();
    }

    private static async Task TestStickyTeardown()
    {
        var p = new StickyConnectProvider(); var eng = new SweepEngine(disconnectTimeout: 1.0);
        var loc = new VpnLocation("A","A","A","Canada","CA","",false);
        eng.Start(p, [new RouteTarget(p.Kind,loc,"A","tcp",443)], new SweepOptions { KeepLog = false }, "", "");
        await p.Entered.Task.WaitAsync(TimeSpan.FromSeconds(4)); eng.Stop(); p.Release.SetResult();
        await eng.WaitForIdleAsync();
        var end = eng.GetSnapshot();
        Assert(end.StopReason?.Contains("disconnect", StringComparison.OrdinalIgnoreCase) == true && end.ErrorMessage != null,
            $"Unverified stop reason: {end.StopReason}; error: {end.ErrorMessage ?? "(none)"}");
    }

    private static void TestTunnelStateParsing()
    {
        Assert(TunnelStateParser.Parse("Connected: Germany - Frankfurt") == TunnelState.Connected, "Connected");
        Assert(TunnelStateParser.Parse("Connected to germany-frankfurt-1") == TunnelState.Connected, "Connected to");
        Assert(TunnelStateParser.Parse("Disconnected") == TunnelState.Disconnected, "Disconnected");
        Assert(TunnelStateParser.Parse("Not connected") == TunnelState.Disconnected, "Not connected -> Disconnected");
        Assert(TunnelStateParser.Parse("Connecting...") == TunnelState.Connecting, "Connecting");
        Assert(TunnelStateParser.Parse("Reconnecting") == TunnelState.Connecting, "Reconnecting");
        Assert(TunnelStateParser.Parse("Disconnecting") == TunnelState.Disconnecting, "Disconnecting");
        Assert(TunnelStateParser.Parse("DisconnectingToReconnect") == TunnelState.Disconnecting, "DisconnectingToReconnect -> Disconnecting");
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

    private static string ReadEmbeddedFixture(string name)
    {
        using var stream = typeof(WindscribeProvider).Assembly.GetManifestResourceStream("RouteSweep.Core." + name)
            ?? throw new InvalidOperationException($"Bundled fixture not found: {name}");
        using var reader = new StreamReader(stream);
        return reader.ReadToEnd();
    }

    private static void TestEmbeddedWindscribeLocations()
    {
        var locs = WindscribeProvider.ParseLocationsJson(ReadEmbeddedFixture("locations.json"));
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
        var locs = SurfsharkProvider.ParseClustersJson(ReadEmbeddedFixture("surfshark_clusters.json"));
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
        Assert(RunHistory.Escape("  =labels") == "'  =labels", "Spreadsheet-like names stay literal");
        Assert(RunHistory.Escape("North\rWest") == "\"North\rWest\"", "CR cannot split a record");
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
            new("dausos", "Dausos", "", Array.Empty<int>(), RouteTransport.Tls, ProtocolAvailability.DirectReachable, 443),
            new("wireguard", "WireGuard", "", Array.Empty<int>(), RouteTransport.Udp, ProtocolAvailability.RequiresTunnel, 51820),
            new("openvpntcp", "OpenVPN TCP", "", Array.Empty<int>(), RouteTransport.Tcp, ProtocolAvailability.DirectReachable, 1443),
        };
        Assert(LazySweepPlanner.IsExcluded(locs[0]), "Israel (IL) must be excluded");
        var plan = LazySweepPlanner.Plan(locs, protos, managesSystemTunnel: false);
        Assert(!plan.CountryNames.Contains("Israel"), "Lazy plan must never contain Israel");
        Assert(!plan.DatacenterIds.Contains("il-tlv"), "Lazy plan must never contain Tel Aviv");
        Assert(plan.CountryNames.Count == 3, $"Expected 3 non-Israel countries, got {plan.CountryNames.Count}");
        Assert(!plan.ProtocolIds.Contains("wireguard"), "Direct lazy plan must not include RequiresTunnel wireguard");
        Assert(plan.EstimatedSeconds <= 600.0, "Lazy plan must fit inside 600s budget");
    }

    private static void TestExpressVpnConnectIdentifierAndSlugs()
    {
        var raw = """
            smart
            armenia
            algeria
            turkey
            czech-republic
            bosnia-and-herzegovina
            germany-frankfurt-1
            germany-frankfurt-2
            gaming-europe
            """;
        var locs = ExpressVpnProvider.ParseRegionsText(raw);
        Assert(locs.Count == 8, $"Expected 8 non-smart regions, got {locs.Count}");
        foreach (var loc in locs)
        {
            Assert(!string.IsNullOrEmpty(loc.ConnectId), $"ConnectId empty for {loc.Id}");
            Assert(loc.ConnectId == loc.Id, $"ConnectId '{loc.ConnectId}' must equal raw slug '{loc.Id}'");
            Assert(!string.IsNullOrEmpty(loc.City), $"City must be non-empty for {loc.Id}");
        }
        Assert(locs.Any(l => l.Id == "turkey" && l.Country == "Turkey" && l.CountryCode == "TR"), "turkey -> Turkey/TR");
        Assert(locs.Any(l => l.Id == "czech-republic" && l.CountryCode == "CZ"), "czech-republic -> CZ");
        Assert(locs.Any(l => l.Id == "bosnia-and-herzegovina" && l.CountryCode == "BA"), "bosnia-and-herzegovina -> BA");
        Assert(locs.Any(l => l.Id == "gaming-europe" && l.Country == "Special Regions"), "gaming-europe -> Special Regions");

        var protos = new List<ProtocolOption> { new("lightwayudp", "Lightway UDP", "", Array.Empty<int>(), RouteTransport.Udp, ProtocolAvailability.LiveTunnel) };
        var targets = RouteTargetBuilder.Build(ProviderKind.ExpressVpn, locs, protos, locs.Select(l => l.Id).ToList(), perDatacenter: true, ["lightwayudp"], Array.Empty<int>());
        Assert(targets.Count == 8, $"Expected 8 unique ExpressVPN targets, got {targets.Count}");
        Assert(targets.Select(t => t.Id).Distinct().Count() == 8, "Every ExpressVPN target ID must be unique");
    }

    private static void TestSurfsharkStandardBeforeStaticAndHonesty()
    {
        const string json = """
            [
              {"country":"Germany","countryCode":"DE","location":"Frankfurt","connectionName":"de-fra-st001.prod.surfshark.com","type":"static"},
              {"country":"Germany","countryCode":"DE","location":"Frankfurt","connectionName":"de-fra.prod.surfshark.com","type":"generic"},
              {"country":"Germany","countryCode":"DE","location":"Frankfurt","connectionName":"de-fra.prod.surfshark.com","type":"generic"}
            ]
            """;
        var locs = SurfsharkProvider.ParseClustersJson(json);
        Assert(locs.Count == 2, $"Expected deduplicated 2 clusters, got {locs.Count}");
        Assert(locs[0].Id == "de-fra.prod.surfshark.com" && locs[0].IsStandard, $"Standard cluster must sort first, got {locs[0].Id}");
        Assert(locs[1].Id == "de-fra-st001.prod.surfshark.com" && locs[1].IsStatic, "Static cluster must sort after standard");

        var prov = new SurfsharkProvider();
        var protos = prov.ProtocolOptionsAsync().GetAwaiter().GetResult();
        var wg = protos.First(p => p.Id == "wireguard");
        var dausos = protos.First(p => p.Id == "dausos");
        Assert(wg.Availability == ProtocolAvailability.RequiresTunnel, "Surfshark WireGuard must be RequiresTunnel");
        Assert(dausos.Availability == ProtocolAvailability.DirectReachable, "Surfshark Dausos must be DirectReachable");

        var targets = RouteTargetBuilder.Build(ProviderKind.Surfshark, locs, protos, ["DE|Frankfurt"], perDatacenter: false, ["dausos", "wireguard"], Array.Empty<int>());
        Assert(targets.Count == 1 && targets[0].Identifier == "de-fra.prod.surfshark.com" && targets[0].Proto == "dausos",
            $"City mode must pick standard cluster and filter out RequiresTunnel protocols, got {targets.Count}");
    }

    private static void TestWindscribeJsonNormalization()
    {
        const string json = """
            {
              "data": {
                "locations": {
                  "1": {
                    "name": "US East",
                    "country_code": "US",
                    "continent": "NA",
                    "pops": [
                      {"name": "New York - Empire", "status": 1, "is_premium": 0},
                      {"name": "New York - Empire", "status": 1, "is_premium": 0}
                    ]
                  },
                  "2": {
                    "name": "Canada East",
                    "country_code": "CA",
                    "continent": "NA",
                    "pops": [
                      {"name": "Toronto - Comfort Zone", "status": 1, "is_premium": 0}
                    ]
                  }
                }
              }
            }
            """;
        var locs = WindscribeProvider.ParseLocationsJson(json);
        Assert(locs.Count == 2, $"Expected 2 deduplicated Windscribe POPs, got {locs.Count}");
        Assert(locs.Any(l => l.Country == "United States" && l.City == "New York" && l.Node == "Empire"), "US East normalized to United States");
        Assert(locs.Any(l => l.Country == "Canada" && l.City == "Toronto"), "Canada East normalized to Canada");
    }

    private static async Task TestSweepEngineAccountingAndResume()
    {
        var engine = new SweepEngine();
        var nilProv = new NilAndDirectFakeProvider();
        var loc = new VpnLocation("de-fra.prod.surfshark.com", "Frankfurt", "de-fra.prod.surfshark.com", "Germany", "DE", "Europe", false);
        var targets = new List<RouteTarget>
        {
            new(ProviderKind.Surfshark, loc, "ok.invalid", "dausos", null),
            new(ProviderKind.Surfshark, loc, "nil.invalid", "dausos", null)
        };
        Assert(engine.Start(nilProv, targets, new SweepOptions(), "1.1.1.1", "https://example.com"), "Start direct run");
        await engine.WaitForIdleAsync();
        var snap = engine.GetSnapshot();
        Assert(snap.Accounting.Scheduled == 2 && snap.Accounting.Succeeded == 1 && snap.Accounting.Failed == 1 && snap.Accounting.IsConsistent,
            $"Accounting mismatch: {snap.Accounting}");
        Assert(snap.Results.Count == 2, $"Nil direct probe must record failed result, got {snap.Results.Count}");

        // Now test cancel + clean resume
        var slow = new SlowFakeProvider();
        var targets2 = Enumerable.Range(0, 4).Select(i => new RouteTarget(ProviderKind.Surfshark, loc, $"slow-{i}.invalid", "dausos", null)).ToList();
        Assert(engine.Start(slow, targets2, new SweepOptions(), "1.1.1.1", "https://example.com"), "Start slow run");
        await Task.Delay(80);
        engine.Stop();
        await engine.WaitForIdleAsync();
        var afterStop = engine.GetSnapshot();
        Assert(afterStop.Accounting.IsConsistent && afterStop.Accounting.Canceled > 0, $"Expected canceled accounting, got {afterStop.Accounting}");
        Assert(afterStop.StopReason == "Stopped by user", $"Expected stop reason, got {afterStop.StopReason}");

        Assert(engine.Start(nilProv, targets, new SweepOptions(), "1.1.1.1", "https://example.com"), "Resume immediately after Stop+WaitForIdle");
        await engine.WaitForIdleAsync();
        Assert(engine.GetSnapshot().Accounting.Succeeded == 1, "Resumed run must complete cleanly");
    }

    private static async Task TestSweepEngineSlowConnectGrace()
    {
        var prov = new SlowTransitionFakeProvider();
        bool ok = await SweepEngine.WaitForSettledAsync(prov, TunnelState.Connected, 5.0, CancellationToken.None);
        Assert(ok, "Slow initial Disconnected -> Connecting -> Connected transition must NOT abort at 500ms");
    }

    private static async Task TestSweepEngineTerminalAuthAbort()
    {
        var engine = new SweepEngine();
        var prov = new AuthFailFakeProvider();
        var loc = new VpnLocation("DE|Frankfurt|Castle", "Frankfurt", "Castle", "Germany", "DE", "Europe", false);
        var targets = Enumerable.Range(0, 4)
            .Select(i => new RouteTarget(ProviderKind.Windscribe, loc, $"node-{i}", "tcp", 443))
            .ToList();

        Assert(engine.Start(prov, targets, new SweepOptions { CooldownSeconds = 0 }, "1.1.1.1", "https://example.com"), "Start auth-fail run");
        await engine.WaitForIdleAsync();
        var snap = engine.GetSnapshot();
        Assert(snap.Accounting.Scheduled == 4, "4 scheduled");
        Assert(snap.Accounting.Failed == 1 && snap.Accounting.Skipped == 3 && snap.Accounting.IsConsistent,
            $"Terminal auth error must fail 1 and skip remaining 3, got {snap.Accounting}");
        Assert(snap.StopReason is not null && snap.StopReason.Contains("Authentication"), $"Expected auth stopReason, got {snap.StopReason}");
    }

    private static async Task TestSnapshotCursor()
    {
        var loc = new VpnLocation("fixture", "A", "A", "Example", "XX", "", false);
        var targets = Enumerable.Range(1, 3).Select(i => new RouteTarget(ProviderKind.Surfshark, loc, $"fixture-{i}", "test", null)).ToList();
        var eng = new SweepEngine();
        var opts = new SweepOptions { KeepLog = false };
        Assert(eng.Start(new NilAndDirectFakeProvider(), targets, opts, "", ""), "fixture starts");
        await eng.WaitForIdleAsync();
        var full = eng.GetSnapshot();
        var suffix = eng.GetStatusSnapshot(full.ResultsEpoch, 1);
        Assert(suffix.ResultsOffset == 1 && suffix.Results.Select(r => r.Id).SequenceEqual(targets.Skip(1).Select(t => t.Id)) &&
            suffix.CompletedCount == 3 && suffix.Accounting.Succeeded == 3, "suffix retains canonical ordering and full accounting");
        var unchanged = eng.GetStatusSnapshot(full.ResultsEpoch, 3);
        Assert(unchanged.ResultsOffset == 3 && unchanged.Results.Count == 0 && unchanged.CompletedCount == 3, "quiet poll resends no rows");
        foreach (var bad in new[] { (full.ResultsEpoch, -1), (full.ResultsEpoch, 4), (full.ResultsEpoch - 1, 3) })
            Assert(eng.GetStatusSnapshot(bad.Item1, bad.Item2).Results.Count == 3, "invalid cursor resynchronizes");
        Assert(eng.GetCurrentRun().Results.Count == 3, "export is never a partial snapshot");
        eng.ClearResults();
        Assert(eng.GetStatusSnapshot(full.ResultsEpoch, 3) is { ResultsOffset: 0, CompletedCount: 0 } cleared &&
            cleared.ResultsEpoch != full.ResultsEpoch && cleared.Results.Count == 0 && full.Results.Count == 3, "clear invalidates without mutating earlier snapshots");

        // Deliberately return the first route's ID twice, the second time with a
        // different outcome. A same-length replacement must invalidate cursors.
        var entered = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var release = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
        var duplicate = new NilAndDirectFakeProvider { Override = async target =>
        {
            if (target == targets[1]) { entered.TrySetResult(); await release.Task; }
            return new SweepResult { Target = targets[0], Outcome = target == targets[0] ? RouteOutcome.Skipped : RouteOutcome.Canceled };
        }};
        Assert(eng.Start(duplicate, targets.Take(2).ToList(), opts, "", ""), "replacement fixture starts");
        try
        {
            await entered.Task.WaitAsync(TimeSpan.FromSeconds(4));
            var first = eng.GetSnapshot();
            Assert(first.Results.Count == 1 && first.Accounting.Skipped == 1, "first row recorded");
            release.TrySetResult();
            await eng.WaitForIdleAsync();
            var changed = eng.GetStatusSnapshot(first.ResultsEpoch, 1);
            Assert(changed.ResultsEpoch != first.ResultsEpoch && changed.ResultsOffset == 0 && changed.Results.Single().Outcome == RouteOutcome.Canceled
                && changed.Accounting.Skipped == 0 && changed.Accounting.Canceled == 1, "replacement keeps identity and corrects counters");
        }
        finally { release.TrySetResult(); }
    }

    private sealed class NilAndDirectFakeProvider : IVpnProvider
    {
        public Func<RouteTarget, Task<SweepResult?>>? Override { get; init; }
        public ProviderKind Kind => ProviderKind.Surfshark;
        public string DisplayName => "FakeDirect";
        public bool ManagesSystemTunnel => false;
        public Task<ProviderStatus> ProbeStatusAsync(CancellationToken ct = default) => Task.FromResult(ProviderStatus.Unavailable(false));
        public Task<IReadOnlyList<VpnLocation>> LoadLocationsAsync(CancellationToken ct = default) => Task.FromResult<IReadOnlyList<VpnLocation>>(Array.Empty<VpnLocation>());
        public Task<IReadOnlyList<ProtocolOption>> ProtocolOptionsAsync(CancellationToken ct = default) => Task.FromResult<IReadOnlyList<ProtocolOption>>(Array.Empty<ProtocolOption>());
        public Task<int> RefreshLocationsAsync(CancellationToken ct = default) => Task.FromResult(0);
        public Task PrepareAsync(RouteTarget target, CancellationToken ct = default) => Task.CompletedTask;
        public Task BeginConnectAsync(RouteTarget target, CancellationToken ct = default) => Task.CompletedTask;
        public Task DisconnectAsync(CancellationToken ct = default) => Task.CompletedTask;
        public Task<TunnelState> TunnelStateAsync(CancellationToken ct = default) => Task.FromResult(TunnelState.Disconnected);
        public Task<SweepResult?> ProbeDirectRouteAsync(RouteTarget target, SweepOptions options, string probeHost, string probeUrl, CancellationToken ct = default)
        {
            if (Override != null) return Override(target);
            if (target.Identifier.StartsWith("nil.")) return Task.FromResult<SweepResult?>(null);
            return Task.FromResult<SweepResult?>(new SweepResult
            {
                Target = target,
                VerificationMode = VerificationMode.DirectReachability,
                DirectReachable = true,
                ConnectSeconds = 0.08,
                PingMs = 42.0,
                PacketLoss = 0.0,
                Outcome = RouteOutcome.Succeeded
            });
        }
    }

    private sealed class SlowTransitionFakeProvider : IVpnProvider
    {
        private int _polls;
        public ProviderKind Kind => ProviderKind.Windscribe;
        public string DisplayName => "SlowTrans";
        public bool ManagesSystemTunnel => true;
        public Task<ProviderStatus> ProbeStatusAsync(CancellationToken ct = default) => Task.FromResult(ProviderStatus.Unavailable(true));
        public Task<IReadOnlyList<VpnLocation>> LoadLocationsAsync(CancellationToken ct = default) => Task.FromResult<IReadOnlyList<VpnLocation>>(Array.Empty<VpnLocation>());
        public Task<IReadOnlyList<ProtocolOption>> ProtocolOptionsAsync(CancellationToken ct = default) => Task.FromResult<IReadOnlyList<ProtocolOption>>(Array.Empty<ProtocolOption>());
        public Task<int> RefreshLocationsAsync(CancellationToken ct = default) => Task.FromResult(0);
        public Task PrepareAsync(RouteTarget target, CancellationToken ct = default) => Task.CompletedTask;
        public Task BeginConnectAsync(RouteTarget target, CancellationToken ct = default) => Task.CompletedTask;
        public Task DisconnectAsync(CancellationToken ct = default) => Task.CompletedTask;
        public Task<TunnelState> TunnelStateAsync(CancellationToken ct = default)
        {
            _polls++;
            if (_polls <= 4) return Task.FromResult(TunnelState.Disconnected); // ~0.8s still disconnected
            if (_polls <= 6) return Task.FromResult(TunnelState.Connecting);
            return Task.FromResult(TunnelState.Connected);
        }
        public Task<SweepResult?> ProbeDirectRouteAsync(RouteTarget target, SweepOptions options, string probeHost, string probeUrl, CancellationToken ct = default)
            => Task.FromResult<SweepResult?>(null);
    }

    private sealed class AuthFailFakeProvider : IVpnProvider
    {
        public ProviderKind Kind => ProviderKind.Windscribe;
        public string DisplayName => "AuthFail";
        public bool ManagesSystemTunnel => true;
        public Task<ProviderStatus> ProbeStatusAsync(CancellationToken ct = default) => Task.FromResult(ProviderStatus.Unavailable(true));
        public Task<IReadOnlyList<VpnLocation>> LoadLocationsAsync(CancellationToken ct = default) => Task.FromResult<IReadOnlyList<VpnLocation>>(Array.Empty<VpnLocation>());
        public Task<IReadOnlyList<ProtocolOption>> ProtocolOptionsAsync(CancellationToken ct = default) => Task.FromResult<IReadOnlyList<ProtocolOption>>(Array.Empty<ProtocolOption>());
        public Task<int> RefreshLocationsAsync(CancellationToken ct = default) => Task.FromResult(0);
        public Task PrepareAsync(RouteTarget target, CancellationToken ct = default) => Task.CompletedTask;
        public Task BeginConnectAsync(RouteTarget target, CancellationToken ct = default)
            => throw new ProcessRunException("Not logged in — please sign in inside Windscribe");
        public Task DisconnectAsync(CancellationToken ct = default) => Task.CompletedTask;
        public Task<TunnelState> TunnelStateAsync(CancellationToken ct = default) => Task.FromResult(TunnelState.Disconnected);
        public Task<SweepResult?> ProbeDirectRouteAsync(RouteTarget target, SweepOptions options, string probeHost, string probeUrl, CancellationToken ct = default)
            => Task.FromResult<SweepResult?>(null);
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

    private static string FindParityFixturePath()
    {
        var dir = new DirectoryInfo(AppContext.BaseDirectory);
        while (dir is not null)
        {
            var candidate = Path.Combine(dir.FullName, "Tests", "Fixtures", "parity_fixture_v1.json");
            if (File.Exists(candidate)) return candidate;
            dir = dir.Parent;
        }
        throw new FileNotFoundException("Could not locate shared Tests/Fixtures/parity_fixture_v1.json");
    }

    private static void TestSharedParityFixtureV1()
    {
        var path = FindParityFixturePath();
        using var doc = System.Text.Json.JsonDocument.Parse(File.ReadAllText(path));
        var root = doc.RootElement;
        Assert(root.GetProperty("schemaVersion").GetInt32() == 1, "schemaVersion == 1");

        // Surfshark parity
        var ss = root.GetProperty("surfshark");
        var ssLocs = SurfsharkProvider.ParseClustersJson(ss.GetProperty("clustersJson").GetRawText());
        Assert(ssLocs.Count == ss.GetProperty("expectedClusterCount").GetInt32(), $"SS clusters={ssLocs.Count}");
        Assert(ssLocs.Count(l => l.IsStandard) == ss.GetProperty("expectedStandardCount").GetInt32(), "SS standard count");
        Assert(ssLocs.Count(l => l.IsStatic) == ss.GetProperty("expectedStaticCount").GetInt32(), "SS static count");
        Assert(ssLocs.Select(l => $"{l.CountryCode}|{l.City}").Distinct().Count() == ss.GetProperty("expectedCityCount").GetInt32(), "SS city count");
        var fraFirst = ssLocs.First(l => l.City == "Frankfurt");
        Assert(fraFirst.Id == ss.GetProperty("expectedFrankfurtCityRepresentative").GetString(), $"Frankfurt rep={fraFirst.Id}");

        var ssProtos = new SurfsharkProvider().ProtocolOptionsAsync().GetAwaiter().GetResult();
        foreach (var p in ssProtos.Where(x => x.Availability == ProtocolAvailability.DirectReachable))
        {
            Assert(!p.Title.Contains("protocol test", StringComparison.OrdinalIgnoreCase), $"Misleading direct title: {p.Title}");
        }

        // Windscribe parity + legacy/new/malformed/empty CLI status
        var ws = root.GetProperty("windscribe");
        var wsJson = WindscribeProvider.ParseLocationsJson(ws.GetProperty("locationsJson").GetRawText());
        Assert(wsJson.Count == ws.GetProperty("expectedJsonPopCount").GetInt32(), $"WS json={wsJson.Count}");
        var wsCli = WindscribeProvider.ParseLocationsFromCliText(ws.GetProperty("cliLocationsNew").GetString()!);
        Assert(wsCli.Count == ws.GetProperty("expectedCliPopCount").GetInt32(), $"WS cli={wsCli.Count}");

        var wsLegacy = WindscribeProvider.ParseStatusText(ws.GetProperty("cliStatusLegacy").GetString()!, "windscribe-cli.exe");
        Assert(wsLegacy.LoggedIn && wsLegacy.Tunnel == TunnelState.Disconnected && wsLegacy.IsDrivable, "WS legacy");
        var wsNew = WindscribeProvider.ParseStatusText(ws.GetProperty("cliStatusNew2258").GetString()!, "windscribe-cli.exe");
        Assert(wsNew.LoggedIn && wsNew.Tunnel == TunnelState.Connected && wsNew.PublicIp == "198.51.100.20", "WS 2.25.8+");
        var wsMalformed = WindscribeProvider.ParseStatusText(ws.GetProperty("cliStatusMalformed").GetString()!, "windscribe-cli.exe");
        Assert(wsMalformed.CliState == CliResolutionState.Incompatible && !wsMalformed.IsDrivable, "WS malformed must be Incompatible & non-drivable");
        var wsEmpty = WindscribeProvider.ParseStatusText(ws.GetProperty("cliStatusEmpty").GetString()!, "windscribe-cli.exe");
        Assert(wsEmpty.CliState == CliResolutionState.Incompatible && !wsEmpty.IsDrivable, "WS empty must be Incompatible & non-drivable");

        // ExpressVPN parity + new/disconnected/malformed/empty CLI status
        var ev = root.GetProperty("expressvpn");
        var evLocs = ExpressVpnProvider.ParseRegionsText(ev.GetProperty("regionsRaw").GetString()!);
        Assert(evLocs.Count == ev.GetProperty("expectedRegionCount").GetInt32(), $"EV regions={evLocs.Count}");
        var evNew = ExpressVpnProvider.ParseStatusText(ev.GetProperty("statusNew1431").GetString()!, "expressvpnctl.exe");
        Assert(evNew.Tunnel == TunnelState.Connected && evNew.IsDrivable, "EV 14.3.1 connected");
        var evDisc = ExpressVpnProvider.ParseStatusText(ev.GetProperty("statusDisconnected").GetString()!, "expressvpnctl.exe");
        Assert(evDisc.Tunnel == TunnelState.Disconnected && evDisc.IsDrivable, "EV disconnected");
        var evMalformed = ExpressVpnProvider.ParseStatusText(ev.GetProperty("statusMalformed").GetString()!, "expressvpnctl.exe");
        Assert(evMalformed.CliState == CliResolutionState.Incompatible && !evMalformed.IsDrivable, "EV malformed must be Incompatible");
        var evEmpty = ExpressVpnProvider.ParseStatusText(ev.GetProperty("statusEmpty").GetString()!, "expressvpnctl.exe");
        Assert(evEmpty.CliState == CliResolutionState.Incompatible && !evEmpty.IsDrivable, "EV empty must be Incompatible");

        // Plan parity
        var plan = root.GetProperty("parityPlan");
        var planLocs = new List<VpnLocation>();
        foreach (var el in plan.GetProperty("windscribeLocations").EnumerateArray())
        {
            planLocs.Add(new VpnLocation(
                el.GetProperty("id").GetString()!,
                el.GetProperty("city").GetString()!,
                el.GetProperty("node").GetString()!,
                el.GetProperty("country").GetString()!,
                el.GetProperty("countryCode").GetString()!,
                el.GetProperty("continent").GetString()!,
                el.GetProperty("isPremium").GetBoolean()));
        }
        var protos = new List<ProtocolOption>
        {
            new("tcp", "TCP", "", [443, 80], RouteTransport.Tcp, ProtocolAvailability.LiveTunnel),
            new("ikev2", "IKEv2", "", [500], RouteTransport.Ikev2, ProtocolAvailability.LiveTunnel)
        };
        var cityTargets = RouteTargetBuilder.Build(ProviderKind.Windscribe, planLocs, protos, ["DE|Frankfurt"], perDatacenter: false, ["tcp", "ikev2"], [443]);
        Assert(cityTargets.Count == plan.GetProperty("expectedCityTcp443Count").GetInt32(), "Parity plan city count");
        var dcTargets = RouteTargetBuilder.Build(ProviderKind.Windscribe, planLocs, protos, ["DE|Frankfurt|Castle", "DE|Frankfurt|Wurstchen"], perDatacenter: true, ["tcp"], [443, 80]);
        Assert(dcTargets.Count == plan.GetProperty("expectedDatacenterTcp443And80Count").GetInt32(), "Parity plan DC count");
    }

    private sealed class DelayedLastFakeProvider : IVpnProvider
    {
        public string? DelayedTargetId { get; set; }
        public int DelayMs { get; set; } = 260;
        public ProviderKind Kind => ProviderKind.Surfshark;
        public string DisplayName => "DelayedLast";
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
            if (target.Id == DelayedTargetId)
                await Task.Delay(DelayMs, ct);
            else
                await Task.Delay(20, ct);
            ct.ThrowIfCancellationRequested();
            return new SweepResult
            {
                Target = target,
                VerificationMode = VerificationMode.DirectReachability,
                DirectReachable = true,
                ConnectSeconds = 0.08,
                PingMs = 38.0,
                PacketLoss = 0.0,
                Outcome = RouteOutcome.Succeeded
            };
        }
    }

    private static async Task TestDelayedLastCompletionAndZeroLateCallbacks()
    {
        var engine = new SweepEngine();
        var loc = new VpnLocation("de-fra.prod.surfshark.com", "Frankfurt", "de-fra.prod.surfshark.com", "Germany", "DE", "Europe", false);
        var targets = new List<RouteTarget>
        {
            new(ProviderKind.Surfshark, loc, "t1.invalid", "dausos", null),
            new(ProviderKind.Surfshark, loc, "t2.invalid", "dausos", null),
            new(ProviderKind.Surfshark, loc, "t3-delayed.invalid", "dausos", null)
        };
        var prov = new DelayedLastFakeProvider { DelayedTargetId = targets[2].Id, DelayMs = 260 };

        // Positive lifecycle: NO Stop -> completes naturally and includes delayed 3rd result
        Assert(engine.Start(prov, targets, new SweepOptions(), "1.1.1.1", "https://example.invalid"), "Start delayed-last run");
        await engine.WaitForIdleAsync();
        var done = engine.GetSnapshot();
        Assert(!done.IsRunning && !done.IsStopping, "Must be idle after natural completion");
        Assert(done.StopReason is null, $"Natural completion must not have error/cancel stopReason, got: {done.StopReason}");
        Assert(done.Results.Count == 3 && done.Results.Any(r => r.Target.Id == targets[2].Id), "Final results must include delayed last target");
        Assert(done.Accounting.Scheduled == 3 && done.Accounting.Succeeded == 3 && done.Accounting.IsConsistent, $"Expected 3/3 succeeded, got {done.Accounting}");

        // Negative lifecycle: explicit Stop -> zero late callbacks + zero retained locks + immediate new run
        var slow = new SlowFakeProvider();
        var slowTargets = Enumerable.Range(0, 4)
            .Select(i => new RouteTarget(ProviderKind.Surfshark, loc, $"slow-{i}.invalid", "dausos", null))
            .ToList();
        Assert(engine.Start(slow, slowTargets, new SweepOptions(), "1.1.1.1", "https://example.invalid"), "Start slow run for stop test");
        await Task.Delay(100);
        engine.Stop();
        await engine.WaitForIdleAsync();
        var atStop = engine.GetSnapshot();
        Assert(!atStop.IsRunning && !atStop.IsStopping && atStop.StopReason == "Stopped by user", $"Unexpected stop snapshot: {atStop.StopReason}");
        int countAtStop = atStop.Results.Count;
        await Task.Delay(250);
        Assert(engine.GetSnapshot().Results.Count == countAtStop, "Zero late callbacks allowed after Stop");

        // Immediate new run succeeds
        Assert(engine.Start(prov, targets.Take(2).ToList(), new SweepOptions(), "1.1.1.1", "https://example.invalid"), "Immediate resume after Stop");
        await engine.WaitForIdleAsync();
        var resumed = engine.GetSnapshot();
        Assert(resumed.Results.Count == 2 && resumed.Accounting.Succeeded == 2 && resumed.StopReason is null, "Resumed run must complete cleanly");
    }

    private static void TestSurfsharkNonStaticHyphenStRegression()
    {
        const string json = """
            [
              {"country":"Luxembourg","countryCode":"LU","location":"Luxembourg","connectionName":"lu-ste.prod.surfshark.com","type":"generic"},
              {"country":"Sweden","countryCode":"SE","location":"Stockholm","connectionName":"se-sto.prod.surfshark.com","type":"generic"},
              {"country":"Germany","countryCode":"DE","location":"Frankfurt","connectionName":"de-fra-st001.prod.surfshark.com","type":"static"}
            ]
            """;
        var locs = SurfsharkProvider.ParseClustersJson(json);
        Assert(locs.Count == 3, $"Expected 3 clusters, got {locs.Count}");
        Assert(locs.First(l => l.Id == "lu-ste.prod.surfshark.com").IsStandard, "lu-ste must remain standard (not static)");
        Assert(locs.First(l => l.Id == "se-sto.prod.surfshark.com").IsStandard, "se-sto must remain standard (not static)");
        Assert(locs.First(l => l.Id == "de-fra-st001.prod.surfshark.com").IsStatic, "de-fra-st001 must be static");
    }

    private static void TestMalformedCatalogPortsAndExpressAuth()
    {
        var evErr = ExpressVpnProvider.ParseRegionsText("Error: daemon not running\nPlease sign in to ExpressVPN\nUsage: expressvpnctl get regions\n");
        Assert(evErr.Count == 0, $"ExpressVPN error text must yield 0 regions, got {evErr.Count}");
        var evValid = ExpressVpnProvider.ParseRegionsText("usa-st.-louis\nindia-(via-uk)\ngaming-europe\n");
        Assert(evValid.Count == 3, $"Valid ExpressVPN slugs must parse, got {evValid.Count}");

        var wsErr = WindscribeProvider.ParseLocationsFromCliText("Warning - daemon not ready\n2026-12-22 - connection failed\n");
        Assert(wsErr.Count == 0, $"Windscribe error text must yield 0 POPs, got {wsErr.Count}");

        Assert(CliOutput.ParsePortList("Error 404: unknown protocol on v2.25.8").Count == 0, "Error text must not parse as ports");
        Assert(CliOutput.ParsePortList("0, 70000").Count == 0, "Out-of-range ports must be rejected");
        var goodPorts = CliOutput.ParsePortList("443, 80, 53, 123, 1194, 65142");
        Assert(goodPorts.SequenceEqual([443, 80, 53, 123, 1194, 65142]), "Valid Windscribe ports must parse");

        var notAct = ExpressVpnProvider.ParseStatusText("Not activated\nPlease sign in", "expressvpnctl.exe");
        Assert(!notAct.LoggedIn && !notAct.IsDrivable && notAct.Advisory is not null, "ExpressVPN Not activated must be loggedOut with advisory");
    }

    private static async Task TestSurfsharkUnsupportedProtocolSkipped()
    {
        var loc = new VpnLocation("de-fra.prod.surfshark.com", "Frankfurt", "de-fra.prod.surfshark.com", "Germany", "DE", "Europe", false);
        var bogus = new RouteTarget(ProviderKind.Surfshark, loc, "de-fra.prod.surfshark.com", "bogusproto", null);
        var res = await new SurfsharkProvider().ProbeDirectRouteAsync(bogus, new SweepOptions(), "1.1.1.1", "https://example.invalid");
        Assert(res is not null && res.Outcome == RouteOutcome.Skipped && (res.FailureReason?.Contains("Unsupported protocol") ?? false),
            $"Unsupported Surfshark protocol must be skipped honestly, got {res?.Outcome} / {res?.FailureReason}");
    }
}
