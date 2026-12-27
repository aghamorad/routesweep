using System.Diagnostics;

namespace RouteSweep.Core;

public sealed class SweepEngine
{
    private readonly object _gate = new();
    private CancellationTokenSource? _cts;
    private Task? _activeTask;
    private Task? _teardownTask;
    private Guid? _activeRunId;
    private IVpnProvider? _activeProvider;

    private bool _touchedTunnel;
    private readonly double _disconnectTimeout;
    public SweepEngine(double disconnectTimeout = 12.0) => _disconnectTimeout = Math.Clamp(disconnectTimeout, 1, 120);
    private bool _isRunning;
    private bool _isStopping;
    private SweepPhase _phase = SweepPhase.Idle;
    private RouteTarget? _currentTarget;
    private List<SweepResult> _results = new();
    private Dictionary<string, int> _resultIndex = new(StringComparer.Ordinal);
    private long _resultsEpoch;
    private readonly int[] _outcomes = new int[Enum.GetValues<RouteOutcome>().Length];
    private int _totalCount;
    private string _activity = "";
    private BaselineSample? _baseline;
    private DateTimeOffset? _startedAt;
    private string? _errorMessage;
    private string? _stopReason;
    private string? _logBanner;
    private ProviderKind _activeProviderKind = ProviderKind.Surfshark;
    private bool _keepLogForRun;

    public bool IsRunning
    {
        get { lock (_gate) return _isRunning; }
    }

    public bool IsStopping
    {
        get { lock (_gate) return _isStopping; }
    }

    public SweepSnapshot GetSnapshot() => GetStatusSnapshot(-1, 0);

    // Ordinary snapshots/export keep every row. Only a client with the current
    // epoch and a valid prefix can request the append-only suffix.
    public SweepSnapshot GetStatusSnapshot(long knownEpoch, int knownCount)
    {
        lock (_gate)
        {
            int offset = knownEpoch == _resultsEpoch && knownCount >= 0 && knownCount <= _results.Count ? knownCount : 0;
            int length = _results.Count - offset;
            var resultsCopy = length == 0 ? Array.Empty<SweepResult>() : new SweepResult[length];
            if (length > 0) _results.CopyTo(offset, resultsCopy, 0, length);
            var accounting = new SweepAccounting(_totalCount, _outcomes[(int)RouteOutcome.Succeeded],
                _outcomes[(int)RouteOutcome.Failed], _outcomes[(int)RouteOutcome.Skipped], _outcomes[(int)RouteOutcome.Canceled]);
            return new SweepSnapshot(
                IsRunning: _isRunning,
                IsStopping: _isStopping,
                Phase: _phase.ToString(),
                PlainPhase: PlainPhase(_phase),
                CurrentTarget: _currentTarget,
                CompletedCount: accounting.Completed,
                TotalCount: _totalCount,
                Activity: _activity,
                Baseline: _baseline,
                StartedAt: _startedAt,
                ErrorMessage: _errorMessage,
                StopReason: _stopReason,
                LogBanner: _logBanner,
                ActiveProvider: _activeProviderKind,
                Accounting: accounting,
                Results: resultsCopy, ResultsEpoch: _resultsEpoch, ResultsOffset: offset);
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
                Results = _results.ToArray(),
                StopReason = _stopReason
            };
        }
    }

    public void ClearResults()
    {
        lock (_gate)
        {
            if (_isRunning || _isStopping) return;
            ResetResultsLocked();
            _totalCount = 0;
            _currentTarget = null;
            _errorMessage = null;
            _stopReason = null;
            _logBanner = null;
            _activity = "";
        }
    }

    public async Task WaitForIdleAsync(CancellationToken ct = default)
    {
        Task? runTask;
        Task? tearTask;
        lock (_gate)
        {
            runTask = _activeTask;
            tearTask = _teardownTask;
        }
        if (runTask is not null)
        {
            try { await runTask.WaitAsync(ct).ConfigureAwait(false); } catch { }
        }
        if (tearTask is not null)
        {
            try { await tearTask.WaitAsync(ct).ConfigureAwait(false); } catch { }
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
        Guid runId;

        lock (_gate)
        {
            if (_isRunning || _isStopping) return false;

            var seen = new HashSet<string>(StringComparer.Ordinal);
            order = new List<RouteTarget>(targets.Count);
            foreach (var t in targets)
            {
                if (seen.Add(t.Id)) order.Add(t);
            }
            if (order.Count == 0) return false;

            if (options.RandomizeOrder)
            {
                var rng = Random.Shared;
                for (int i = order.Count - 1; i > 0; i--)
                {
                    int j = rng.Next(i + 1);
                    (order[i], order[j]) = (order[j], order[i]);
                }
            }

            runId = Guid.NewGuid();
            _activeRunId = runId;
            _touchedTunnel = false;
            _isRunning = true;
            _isStopping = false;
            _phase = SweepPhase.Idle;
            _currentTarget = null;
            ResetResultsLocked();
            _totalCount = order.Count;
            _activity = "Starting sweep…";
            _startedAt = DateTimeOffset.UtcNow;
            _errorMessage = null;
            _stopReason = null;
            _logBanner = null;
            _activeProvider = provider;
            _activeProviderKind = provider.Kind;
            _keepLogForRun = options.KeepLog;

            cts = new CancellationTokenSource();
            _cts = cts;
            _activeTask = Task.Run(() => RunLoopAsync(runId, provider, order, options, probeHost, probeUrl, cts));
        }

        return true;
    }

    public bool MeasureBaseline(string probeHost, string probeUrl, SweepOptions options)
    {
        CancellationTokenSource cts;
        Guid runId;
        lock (_gate)
        {
            if (_isRunning || _isStopping) return false;
            runId = Guid.NewGuid();
            _activeRunId = runId;
            _touchedTunnel = false;
            _isRunning = true;
            _isStopping = false;
            _phase = SweepPhase.Measuring;
            _activity = "Measuring this connection with no tunnel…";
            _errorMessage = null;
            _stopReason = null;
            cts = new CancellationTokenSource();
            _cts = cts;
            _activeTask = Task.Run(async () =>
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
                        lock (_gate)
                        {
                            if (_activeRunId == runId) _baseline = sample;
                        }
                    }
                }
                catch (OperationCanceledException) { }
                catch (Exception ex)
                {
                    lock (_gate)
                    {
                        if (_activeRunId == runId) _errorMessage = ex.Message;
                    }
                }
                finally
                {
                    lock (_gate)
                    {
                        if (_activeRunId == runId && !_isStopping)
                        {
                            _isRunning = false;
                            _isStopping = false;
                            _phase = SweepPhase.Idle;
                            _activity = "";
                            _activeRunId = null;
                            _activeTask = null;
                        }
                        if (ReferenceEquals(_cts, cts)) _cts = null;
                    }
                    try { cts.Dispose(); } catch { }
                }
            });
        }

        return true;
    }

    public void Stop()
    {
        lock (_gate)
        {
            if (!_isRunning || _isStopping) return;
            var runId = _activeRunId;
            var cts = _cts;
            var provider = _activeProvider;
            bool managed = _touchedTunnel && provider?.ManagesSystemTunnel == true;
            _isRunning = false;
            _isStopping = true;
            _phase = managed ? SweepPhase.Disconnecting : SweepPhase.Idle;
            _currentTarget = null;
            _stopReason ??= "Stopped by user";
            _activity = managed ? "Stopping — closing test tunnel…" : "Stopping…";
            var previous = _activeTask;
            // Publish the teardown and capture the run atomically; duplicate Stop is a no-op.
            _teardownTask = Task.Run(async () =>
            {
                try { cts?.Cancel(); } catch (ObjectDisposedException) { }
                if (previous is not null)
                    try { await previous.ConfigureAwait(false); } catch { }
                string? failure = null;
                if (managed && provider is not null)
                    try { await DisconnectVerifiedAsync(provider, CancellationToken.None).ConfigureAwait(false); }
                    catch (Exception ex) { failure = ex.Message; }
                lock (_gate)
                {
                    if (_activeRunId != runId) return;
                    if (failure != null) { _stopReason = failure; _errorMessage = failure; }
                }
                FinalizeRunLog(completed: false, runId: runId);
                lock (_gate)
                {
                    if (_activeRunId != runId) return;
                    _phase = SweepPhase.Idle;
                    _isRunning = _isStopping = _touchedTunnel = false;
                    _currentTarget = null;
                    _activeProvider = null;
                    _activeRunId = null;
                    _activeTask = null;
                    _activity = failure == null ? "Stopped by user" : "Could not confirm disconnection";
                }
                cts?.Dispose();
            });
        }
    }

    private void MarkTunnelTouched(Guid runId, CancellationToken ct)
    {
        lock (_gate)
        {
            if (_isStopping || _activeRunId != runId) throw new OperationCanceledException();
            ct.ThrowIfCancellationRequested();
            _touchedTunnel = true;
        }
    }

    private async Task DisconnectVerifiedAsync(IVpnProvider provider, CancellationToken ct)
    {
        ct.ThrowIfCancellationRequested();
        var failure = $"Could not confirm {provider.DisplayName} disconnected. Check the VPN client before retrying.";
        try
        {
            await provider.DisconnectAsync(ct).ConfigureAwait(false);
            if (await WaitForSettledAsync(provider, TunnelState.Disconnected, _disconnectTimeout, ct).ConfigureAwait(false)) return;
        }
        catch (OperationCanceledException) when (ct.IsCancellationRequested) { throw; }
        catch (Exception ex) { throw new InvalidOperationException(failure, ex); }
        throw new InvalidOperationException(failure);
    }

    private async Task RunLoopAsync(
        Guid runId,
        IVpnProvider provider,
        List<RouteTarget> targets,
        SweepOptions options,
        string probeHost,
        string probeUrl,
        CancellationTokenSource cts)
    {
        var ct = cts.Token;
        var mode = provider.ManagesSystemTunnel ? VerificationMode.AuthenticatedTunnel : VerificationMode.DirectReachability;

        try
        {
            if (!provider.ManagesSystemTunnel)
            {
                for (int i = 0; i < targets.Count; i++)
                {
                    ct.ThrowIfCancellationRequested();
                    var target = targets[i];
                    SetProgress(runId, SweepPhase.Measuring, target, $"Checking {i + 1} of {targets.Count} · {target.Location.City}");

                    SweepResult sample;
                    try
                    {
                        var probed = await provider.ProbeDirectRouteAsync(target, options, probeHost, probeUrl, ct).ConfigureAwait(false);
                        ct.ThrowIfCancellationRequested();
                        sample = probed ?? new SweepResult
                        {
                            Target = target,
                            VerificationMode = VerificationMode.DirectReachability,
                            Outcome = RouteOutcome.Failed,
                            FailureReason = "Direct probe returned no measurement"
                        };
                    }
                    catch (OperationCanceledException) { throw; }
                    catch (Exception ex)
                    {
                        sample = new SweepResult
                        {
                            Target = target,
                            VerificationMode = VerificationMode.DirectReachability,
                            Outcome = RouteOutcome.Failed,
                            FailureReason = ex.Message
                        };
                    }

                    sample.VerificationMode = VerificationMode.DirectReachability;
                    if (sample.Outcome != RouteOutcome.Skipped && sample.Outcome != RouteOutcome.Canceled)
                    {
                        sample.Outcome = sample.Verdict == RouteVerdict.Failed ? RouteOutcome.Failed : RouteOutcome.Succeeded;
                    }
                    RecordResult(runId, sample);

                    if (i < targets.Count - 1)
                        await Task.Delay(110, ct).ConfigureAwait(false);
                }

                FinalizeRunLog(completed: true, runId: runId);
                FinishClean(runId, "Finished");
                return;
            }

            // Managed system tunnel path (Windscribe, ExpressVPN)
            ct.ThrowIfCancellationRequested();
            if (await provider.TunnelStateAsync(ct).ConfigureAwait(false) != TunnelState.Disconnected)
            {
                MarkTunnelTouched(runId, ct);
                SetProgress(runId, SweepPhase.Disconnecting, null, "Clearing existing tunnel…");
                await DisconnectVerifiedAsync(provider, ct).ConfigureAwait(false);
            }

            for (int i = 0; i < targets.Count; i++)
            {
                ct.ThrowIfCancellationRequested();
                var target = targets[i];
                SetProgress(runId, SweepPhase.Connecting, target, $"Route {i + 1} of {targets.Count}");

                var result = new SweepResult
                {
                    Target = target,
                    VerificationMode = VerificationMode.AuthenticatedTunnel
                };
                var (failure, terminalReason) = await SweepSingleManagedRouteAsync(runId, provider, target, options, probeHost, probeUrl, result, ct).ConfigureAwait(false);
                ct.ThrowIfCancellationRequested();

                result.FailureReason = failure;
                result.Outcome = result.Verdict == RouteVerdict.Failed ? RouteOutcome.Failed : RouteOutcome.Succeeded;
                RecordResult(runId, result);

                if (terminalReason is not null)
                {
                    MarkRemaining(runId, targets, i + 1, RouteOutcome.Skipped, mode, terminalReason);
                    lock (_gate)
                    {
                        if (_activeRunId == runId)
                        {
                            _errorMessage = terminalReason;
                            _stopReason = terminalReason;
                        }
                    }
                    SetProgress(runId, SweepPhase.Disconnecting, null, "Disconnecting test tunnel…");
                    await DisconnectVerifiedAsync(provider, ct).ConfigureAwait(false);
                    FinalizeRunLog(completed: false, runId: runId);
                    FinishClean(runId, "Stopped early");
                    return;
                }

                if (options.CooldownSeconds > 0 && i < targets.Count - 1)
                {
                    SetProgress(runId, SweepPhase.Cooling, target, $"Cooldown ({i + 1}/{targets.Count})");
                    await Task.Delay(TimeSpan.FromSeconds(options.CooldownSeconds), ct).ConfigureAwait(false);
                }
            }

            SetProgress(runId, SweepPhase.Disconnecting, null, "Disconnecting test tunnel…");
            await DisconnectVerifiedAsync(provider, ct).ConfigureAwait(false);

            FinalizeRunLog(completed: true, runId: runId);
            FinishClean(runId, "Finished");
        }
        catch (OperationCanceledException)
        {
            MarkRemainingMissing(runId, targets, RouteOutcome.Canceled, mode, "Canceled by user");
        }
        catch (Exception ex)
        {
            MarkRemainingMissing(runId, targets, RouteOutcome.Skipped, mode, ex.Message);
            lock (_gate)
            {
                if (_activeRunId == runId)
                {
                    _errorMessage = ex.Message;
                    _stopReason = ex.Message;
                    _isRunning = false;
                    _isStopping = false;
                    _phase = SweepPhase.Idle;
                    _currentTarget = null;
                    _activity = "Stopped with error";
                    _activeProvider = null;
                    _activeRunId = null;
                    _activeTask = null;
                }
            }
            FinalizeRunLog(completed: false, runId: runId);
        }
        finally
        {
            lock (_gate)
            {
                if (ReferenceEquals(_cts, cts))
                    _cts = null;
            }
        }
    }

    private async Task<(string? Failure, string? TerminalReason)> SweepSingleManagedRouteAsync(
        Guid runId,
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
        catch (Exception ex)
        {
            return (ex.Message, ClassifyTerminalReason(ex.Message));
        }

        var sw = Stopwatch.StartNew();
        try
        {
            MarkTunnelTouched(runId, ct);
            await provider.BeginConnectAsync(target, ct).ConfigureAwait(false);
        }
        catch (OperationCanceledException) { throw; }
        catch (Exception ex)
        {
            return (ex.Message, ClassifyTerminalReason(ex.Message));
        }

        bool connected = await WaitForSettledAsync(provider, TunnelState.Connected, options.ConnectTimeout, ct).ConfigureAwait(false);
        if (!connected)
        {
            var st = await provider.TunnelStateAsync(ct).ConfigureAwait(false);
            await DisconnectVerifiedAsync(provider, ct).ConfigureAwait(false);
            return ($"Did not connect within {(int)options.ConnectTimeout}s (state: {st.ToString().ToLowerInvariant()})", null);
        }

        sw.Stop();
        result.ConnectSeconds = Math.Max(0.05, sw.Elapsed.TotalSeconds);

        if (options.SettleSeconds > 0)
            await Task.Delay(TimeSpan.FromSeconds(options.SettleSeconds), ct).ConfigureAwait(false);

        SetProgress(runId, SweepPhase.Measuring, target, $"Testing {target.DisplayLabel}");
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
                SetProgress(runId, SweepPhase.Disconnecting, target, "Closing unresponsive tunnel…");
                await DisconnectVerifiedAsync(provider, ct).ConfigureAwait(false);
                return ("Tunnel came up but carried no traffic", null);
            }
        }
        else
        {
            result.FetchSucceeded = result.PingMs is not null && (result.PacketLoss ?? 1.0) < 1.0;
        }

        SetProgress(runId, SweepPhase.Disconnecting, target, "Closing tunnel…");
        await DisconnectVerifiedAsync(provider, ct).ConfigureAwait(false);
        return (null, null);
    }

    public static string? ClassifyTerminalReason(string message)
    {
        var low = (message ?? "").ToLowerInvariant();
        if (low.Contains("not logged in") || low.Contains("logged out") || low.Contains("sign in") || low.Contains("authentication") || low.Contains("unauthorized"))
            return $"Authentication unavailable: {message}";
        if (low.Contains("not found") || low.Contains("daemon is inactive") || low.Contains("gui client must be running") || low.Contains("background service is not answering"))
            return $"VPN client unavailable: {message}";
        return null;
    }

    public static async Task<bool> WaitForSettledAsync(
        IVpnProvider provider,
        TunnelState desired,
        double timeoutSeconds,
        CancellationToken ct)
    {
        double clamped = Math.Clamp(timeoutSeconds, 1.0, 120.0);
        var started = DateTimeOffset.UtcNow;
        var deadline = started.AddSeconds(clamped);
        double startupGrace = Math.Min(clamped * 0.5, 4.0);
        int consecutiveUnknown = 0;
        bool sawTransition = false;
        bool retriedDisconnect = false;

        while (DateTimeOffset.UtcNow < deadline)
        {
            ct.ThrowIfCancellationRequested();
            var state = await provider.TunnelStateAsync(ct).ConfigureAwait(false);
            if (state == desired) return true;

            double elapsed = (DateTimeOffset.UtcNow - started).TotalSeconds;

            if (state == TunnelState.Connecting || state == TunnelState.Disconnecting)
                sawTransition = true;

            if (state == TunnelState.Unknown)
            {
                consecutiveUnknown++;
                if (consecutiveUnknown >= 12 && elapsed >= startupGrace) return false;
            }
            else
            {
                consecutiveUnknown = 0;
            }

            if (desired == TunnelState.Connected && state == TunnelState.Disconnected && (sawTransition || elapsed >= startupGrace))
            {
                await Task.Delay(400, ct).ConfigureAwait(false);
                if (await provider.TunnelStateAsync(ct).ConfigureAwait(false) == TunnelState.Disconnected)
                    return false;
            }

            if (desired == TunnelState.Disconnected && !retriedDisconnect && elapsed >= Math.Max(3.0, clamped * 0.5))
            {
                retriedDisconnect = true;
                try { await provider.DisconnectAsync(ct).ConfigureAwait(false); } catch { }
            }

            await Task.Delay(200, ct).ConfigureAwait(false);
        }

        return false;
    }

    private void ResetResultsLocked()
    {
        // Release high-water storage when the user clears or starts another run.
        _results = new();
        _resultIndex = new(StringComparer.Ordinal);
        Array.Clear(_outcomes);
        _resultsEpoch++;
    }

    private void RecordResult(Guid runId, SweepResult result)
    {
        lock (_gate)
        {
            if (_activeRunId == runId) UpsertResultLocked(result);
        }
    }

    private void UpsertResultLocked(SweepResult result)
    {
        string id = result.Id;
        if (_resultIndex.TryGetValue(id, out int index))
        {
            _outcomes[(int)_results[index].Outcome]--;
            _results[index] = result;
            _resultsEpoch++; // Same length, different data: invalidate every previous cursor.
        }
        else
        {
            _resultIndex.Add(id, _results.Count);
            _results.Add(result);
        }
        _outcomes[(int)result.Outcome]++;
    }

    private void MarkRemaining(Guid runId, List<RouteTarget> targets, int startIndex, RouteOutcome outcome, VerificationMode mode, string reason)
    {
        for (int j = startIndex; j < targets.Count; j++)
        {
            RecordResult(runId, new SweepResult
            {
                Target = targets[j],
                VerificationMode = mode,
                Outcome = outcome,
                FailureReason = reason
            });
        }
    }

    private void MarkRemainingMissing(Guid runId, List<RouteTarget> targets, RouteOutcome outcome, VerificationMode mode, string reason)
    {
        lock (_gate)
        {
            if (_activeRunId != runId) return;
            foreach (var t in targets)
            {
                if (_resultIndex.ContainsKey(t.Id)) continue;
                UpsertResultLocked(new SweepResult
                {
                    Target = t,
                    VerificationMode = mode,
                    Outcome = outcome,
                    FailureReason = reason
                });
            }
        }
    }

    private void SetProgress(Guid runId, SweepPhase phase, RouteTarget? target, string activity)
    {
        lock (_gate)
        {
            if (_activeRunId != runId || _isStopping) return;
            _phase = phase;
            _currentTarget = target;
            _activity = activity;
        }
    }

    private void FinishClean(Guid runId, string activity)
    {
        lock (_gate)
        {
            if (_activeRunId != runId || _isStopping) return;
            _isRunning = false;
            _isStopping = false;
            _phase = SweepPhase.Idle;
            _currentTarget = null;
            _activity = activity;
            _activeProvider = null;
            _activeRunId = null;
            _activeTask = null;
        }
    }

    private void FinalizeRunLog(bool completed, Guid? runId)
    {
        SweepRun run;
        lock (_gate)
        {
            if (runId.HasValue && _activeRunId.HasValue && _activeRunId != runId) return;
            if (!_keepLogForRun || _results.Count == 0) return;
            run = new SweepRun
            {
                StartedAt = _startedAt ?? DateTimeOffset.UtcNow,
                Provider = _activeProviderKind,
                Baseline = _baseline,
                Results = _results.ToArray(),
                StopReason = _stopReason
            };
        }

        try
        {
            var path = SweepLog.Append(run);
            RunHistory.Append(run);
            lock (_gate)
            {
                _logBanner = completed
                    ? $"Sweep saved to {path}"
                    : $"Saved {run.Results.Count} recorded routes before stopping.";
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
