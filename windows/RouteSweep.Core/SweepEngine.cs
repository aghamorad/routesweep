using System.Diagnostics;

namespace RouteSweep.Core;

public sealed class SweepEngine
{
    private readonly object _gate = new();
    private CancellationTokenSource? _cts;
    private IVpnProvider? _activeProvider;

    private bool _isRunning;
    private SweepPhase _phase = SweepPhase.Idle;
    private RouteTarget? _currentTarget;
    private readonly List<SweepResult> _results = new();
    private int _completedCount;
    private int _totalCount;
    private string _activity = "";
    private BaselineSample? _baseline;
    private DateTimeOffset? _startedAt;
    private string? _errorMessage;
    private string? _logBanner;
    private ProviderKind _activeProviderKind = ProviderKind.Surfshark;
    private bool _keepLogForRun;

    public bool IsRunning
    {
        get { lock (_gate) return _isRunning; }
    }

    public SweepSnapshot GetSnapshot()
    {
        lock (_gate)
        {
            return new SweepSnapshot(
                IsRunning: _isRunning,
                Phase: _phase.ToString(),
                PlainPhase: PlainPhase(_phase),
                CurrentTarget: _currentTarget,
                CompletedCount: _completedCount,
                TotalCount: _totalCount,
                Activity: _activity,
                Baseline: _baseline,
                StartedAt: _startedAt,
                ErrorMessage: _errorMessage,
                LogBanner: _logBanner,
                ActiveProvider: _activeProviderKind,
                Results: _results.ToArray());
        }
    }

    public SweepRun GetCurrentRun()
    {
        lock (_gate)
        {
            return new SweepRun
            {
                StartedAt = _startedAt ?? DateTimeOffset.UtcNow,
                Provider = _activeProviderKind,
                Baseline = _baseline,
                Results = _results.ToArray()
            };
        }
    }

    public void ClearResults()
    {
        lock (_gate)
        {
            if (_isRunning) return;
            _results.Clear();
            _completedCount = 0;
            _totalCount = 0;
            _currentTarget = null;
            _errorMessage = null;
            _logBanner = null;
            _activity = "";
        }
    }

    public bool Start(
        IVpnProvider provider,
        IReadOnlyList<RouteTarget> targets,
        SweepOptions options,
        string probeHost,
        string probeUrl)
    {
        if (targets.Count == 0) return false;

        CancellationTokenSource cts;
        List<RouteTarget> order;

        lock (_gate)
        {
            if (_isRunning) return false;
            _isRunning = true;
            _phase = SweepPhase.Idle;
            _currentTarget = null;
            _results.Clear();
            _completedCount = 0;
            _totalCount = targets.Count;
            _activity = "Starting sweep…";
            _startedAt = DateTimeOffset.UtcNow;
            _errorMessage = null;
            _logBanner = null;
            _activeProvider = provider;
            _activeProviderKind = provider.Kind;
            _keepLogForRun = options.KeepLog;

            cts = new CancellationTokenSource();
            _cts = cts;

            order = targets.ToList();
            if (options.RandomizeOrder)
            {
                var rng = Random.Shared;
                for (int i = order.Count - 1; i > 0; i--)
                {
                    int j = rng.Next(i + 1);
                    (order[i], order[j]) = (order[j], order[i]);
                }
            }
        }

        _ = Task.Run(() => RunLoopAsync(provider, order, options, probeHost, probeUrl, cts));
        return true;
    }

    public bool MeasureBaseline(string probeHost, string probeUrl, SweepOptions options)
    {
        CancellationTokenSource cts;
        lock (_gate)
        {
            if (_isRunning) return false;
            _isRunning = true;
            _phase = SweepPhase.Measuring;
            _activity = "Measuring this connection with no tunnel…";
            _errorMessage = null;
            cts = new CancellationTokenSource();
            _cts = cts;
        }

        _ = Task.Run(async () =>
        {
            try
            {
                var ping = await Probes.PingAsync(probeHost, Math.Clamp(options.PingCount, 2, 8), 8.0, cts.Token).ConfigureAwait(false);
                var sample = new BaselineSample
                {
                    PingMs = ping is { Received: > 0 } ? ping.AvgMs : null,
                    JitterMs = ping?.StddevMs,
                    PacketLoss = ping?.Loss,
                    TestedAt = DateTimeOffset.UtcNow
                };

                if (options.RunFetchProbe)
                {
                    var fetch = await Probes.FetchAsync(probeUrl, 15.0, cts.Token).ConfigureAwait(false);
                    sample.FetchSeconds = fetch?.Seconds;
                    sample.FetchSucceeded = fetch?.Succeeded ?? false;
                }

                if (!cts.Token.IsCancellationRequested)
                {
                    lock (_gate) { _baseline = sample; }
                }
            }
            catch (OperationCanceledException) { }
            catch (Exception ex)
            {
                lock (_gate) { _errorMessage = ex.Message; }
            }
            finally
            {
                lock (_gate)
                {
                    _isRunning = false;
                    _phase = SweepPhase.Idle;
                    _activity = "";
                    _cts?.Dispose();
                    _cts = null;
                }
            }
        });

        return true;
    }

    public void Stop()
    {
        IVpnProvider? provider;
        bool managed;
        CancellationTokenSource? cts;

        lock (_gate)
        {
            cts = _cts;
            _cts = null;
            provider = _activeProvider;
            managed = provider?.ManagesSystemTunnel ?? false;
            _isRunning = false;
            _phase = SweepPhase.Idle;
            _currentTarget = null;
            _activity = managed ? "Closing tunnel…" : "Stopped";
        }

        try { cts?.Cancel(); } catch { }
        try { cts?.Dispose(); } catch { }

        if (managed && provider is not null)
        {
            _ = Task.Run(async () =>
            {
                try { await provider.DisconnectAsync(CancellationToken.None).ConfigureAwait(false); } catch { }
                FinalizeRunLog(completed: false);
                lock (_gate)
                {
                    _activeProvider = null;
                    _activity = "Stopped";
                }
            });
        }
        else
        {
            FinalizeRunLog(completed: false);
            lock (_gate) { _activeProvider = null; }
        }
    }

    private async Task RunLoopAsync(
        IVpnProvider provider,
        List<RouteTarget> targets,
        SweepOptions options,
        string probeHost,
        string probeUrl,
        CancellationTokenSource cts)
    {
        var ct = cts.Token;
        try
        {
            if (!provider.ManagesSystemTunnel)
            {
                for (int i = 0; i < targets.Count; i++)
                {
                    ct.ThrowIfCancellationRequested();
                    var target = targets[i];
                    SetProgress(SweepPhase.Measuring, target, $"Checking {i + 1} of {targets.Count} · {target.Location.City}");

                    var sample = await provider.ProbeDirectRouteAsync(target, options, probeHost, probeUrl, ct).ConfigureAwait(false);
                    ct.ThrowIfCancellationRequested();
                    if (sample is not null)
                    {
                        lock (_gate)
                        {
                            _results.Add(sample);
                            _completedCount = i + 1;
                        }
                    }

                    if (i < targets.Count - 1)
                        await Task.Delay(110, ct).ConfigureAwait(false);
                }

                FinalizeRunLog(completed: true);
                FinishClean("Finished");
                return;
            }

            // Managed system tunnel path (Windscribe, ExpressVPN)
            SetProgress(SweepPhase.Disconnecting, null, "Clearing any open tunnel…");
            await provider.DisconnectAsync(ct).ConfigureAwait(false);
            await WaitForSettledAsync(provider, TunnelState.Disconnected, 12.0, ct).ConfigureAwait(false);

            for (int i = 0; i < targets.Count; i++)
            {
                ct.ThrowIfCancellationRequested();
                var target = targets[i];
                SetProgress(SweepPhase.Connecting, target, $"Route {i + 1} of {targets.Count}");

                var result = new SweepResult { Target = target };
                string? failure = await SweepSingleManagedRouteAsync(provider, target, options, probeHost, probeUrl, result, ct).ConfigureAwait(false);
                ct.ThrowIfCancellationRequested();

                result.FailureReason = failure;
                lock (_gate)
                {
                    _results.Add(result);
                    _completedCount = i + 1;
                }

                if (options.CooldownSeconds > 0 && i < targets.Count - 1)
                {
                    SetProgress(SweepPhase.Cooling, target, $"Cooldown ({i + 1}/{targets.Count})");
                    await Task.Delay(TimeSpan.FromSeconds(options.CooldownSeconds), ct).ConfigureAwait(false);
                }
            }

            SetProgress(SweepPhase.Disconnecting, null, "Disconnecting test tunnel…");
            await provider.DisconnectAsync(ct).ConfigureAwait(false);
            await WaitForSettledAsync(provider, TunnelState.Disconnected, 12.0, ct).ConfigureAwait(false);

            FinalizeRunLog(completed: true);
            FinishClean("Finished");
        }
        catch (OperationCanceledException)
        {
            // Handled by Stop().
        }
        catch (Exception ex)
        {
            lock (_gate)
            {
                _errorMessage = ex.Message;
                _isRunning = false;
                _phase = SweepPhase.Idle;
                _currentTarget = null;
                _activity = "Stopped with error";
                _activeProvider = null;
            }
        }
        finally
        {
            lock (_gate)
            {
                if (ReferenceEquals(_cts, cts))
                    _cts = null;
            }
            try { cts.Dispose(); } catch { }
        }
    }

    private async Task<string?> SweepSingleManagedRouteAsync(
        IVpnProvider provider,
        RouteTarget target,
        SweepOptions options,
        string probeHost,
        string probeUrl,
        SweepResult result,
        CancellationToken ct)
    {
        try
        {
            await provider.PrepareAsync(target, ct).ConfigureAwait(false);
        }
        catch (OperationCanceledException) { throw; }
        catch (Exception ex) { return ex.Message; }

        var sw = Stopwatch.StartNew();
        try
        {
            await provider.BeginConnectAsync(target, ct).ConfigureAwait(false);
        }
        catch (OperationCanceledException) { throw; }
        catch (Exception ex) { return ex.Message; }

        bool connected = await WaitForSettledAsync(provider, TunnelState.Connected, options.ConnectTimeout, ct).ConfigureAwait(false);
        if (!connected)
        {
            var st = await provider.TunnelStateAsync(ct).ConfigureAwait(false);
            return $"Did not connect within {(int)options.ConnectTimeout}s (state: {st.ToString().ToLowerInvariant()})";
        }

        sw.Stop();
        result.ConnectSeconds = Math.Max(0.05, sw.Elapsed.TotalSeconds);

        if (options.SettleSeconds > 0)
            await Task.Delay(TimeSpan.FromSeconds(options.SettleSeconds), ct).ConfigureAwait(false);

        SetProgress(SweepPhase.Measuring, target, $"Testing {target.DisplayLabel}");
        var ping = await Probes.PingAsync(probeHost, options.PingCount, 12.0, ct).ConfigureAwait(false);
        if (ping is not null)
        {
            result.PingMs = ping.Received > 0 ? ping.AvgMs : null;
            result.JitterMs = ping.StddevMs;
            result.PacketLoss = ping.Loss;
        }

        if (options.RunFetchProbe)
        {
            var fetch = await Probes.FetchAsync(probeUrl, 20.0, ct).ConfigureAwait(false);
            result.FetchSeconds = fetch?.Seconds;
            result.FetchSucceeded = fetch?.Succeeded ?? false;
            result.ExitIp = fetch?.ExitIp;
            result.ExitCountry = fetch?.ExitCountry;

            if (!result.FetchSucceeded && result.PingMs is null)
            {
                SetProgress(SweepPhase.Disconnecting, target, "Closing unresponsive tunnel…");
                await provider.DisconnectAsync(ct).ConfigureAwait(false);
                await WaitForSettledAsync(provider, TunnelState.Disconnected, 12.0, ct).ConfigureAwait(false);
                return "Tunnel came up but carried no traffic";
            }
        }
        else
        {
            result.FetchSucceeded = result.PingMs is not null && (result.PacketLoss ?? 1.0) < 1.0;
        }

        SetProgress(SweepPhase.Disconnecting, target, "Closing tunnel…");
        await provider.DisconnectAsync(ct).ConfigureAwait(false);
        await WaitForSettledAsync(provider, TunnelState.Disconnected, 12.0, ct).ConfigureAwait(false);
        return null;
    }

    private static async Task<bool> WaitForSettledAsync(
        IVpnProvider provider,
        TunnelState desired,
        double timeoutSeconds,
        CancellationToken ct)
    {
        var deadline = DateTimeOffset.UtcNow.AddSeconds(Math.Clamp(timeoutSeconds, 2.0, 120.0));
        int consecutiveUnknown = 0;

        while (DateTimeOffset.UtcNow < deadline)
        {
            ct.ThrowIfCancellationRequested();
            var state = await provider.TunnelStateAsync(ct).ConfigureAwait(false);
            if (state == desired) return true;

            if (state == TunnelState.Unknown)
            {
                consecutiveUnknown++;
                if (consecutiveUnknown >= 8) return false;
            }
            else
            {
                consecutiveUnknown = 0;
            }

            if (desired == TunnelState.Connected && state == TunnelState.Disconnected)
            {
                await Task.Delay(500, ct).ConfigureAwait(false);
                if (await provider.TunnelStateAsync(ct).ConfigureAwait(false) == TunnelState.Disconnected)
                    return false;
            }

            await Task.Delay(250, ct).ConfigureAwait(false);
        }

        return false;
    }

    private void SetProgress(SweepPhase phase, RouteTarget? target, string activity)
    {
        lock (_gate)
        {
            _phase = phase;
            _currentTarget = target;
            _activity = activity;
        }
    }

    private void FinishClean(string activity)
    {
        lock (_gate)
        {
            _isRunning = false;
            _phase = SweepPhase.Idle;
            _currentTarget = null;
            _activity = activity;
            _activeProvider = null;
        }
    }

    private void FinalizeRunLog(bool completed)
    {
        bool shouldLog;
        SweepRun run;
        lock (_gate)
        {
            shouldLog = _keepLogForRun && _results.Count > 0;
            run = new SweepRun
            {
                StartedAt = _startedAt ?? DateTimeOffset.UtcNow,
                Provider = _activeProviderKind,
                Baseline = _baseline,
                Results = _results.ToArray()
            };
        }

        if (!shouldLog) return;

        try
        {
            var path = SweepLog.Append(run);
            RunHistory.Append(run);
            lock (_gate)
            {
                _logBanner = completed
                    ? $"Sweep saved to {path}"
                    : $"Saved the {run.Results.Count} routes tested before stopping.";
            }
        }
        catch (Exception ex)
        {
            lock (_gate)
            {
                _logBanner = $"The sweep ran, but its log could not be written: {ex.Message}";
            }
        }
    }

    public static string PlainPhase(SweepPhase phase) => phase switch
    {
        SweepPhase.Idle => "Getting ready",
        SweepPhase.Connecting => "Connecting to the server",
        SweepPhase.Measuring => "Checking how well it works",
        SweepPhase.Disconnecting => "Disconnecting",
        SweepPhase.Cooling => "Letting the client settle",
        _ => "Working"
    };
}
