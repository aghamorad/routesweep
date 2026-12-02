using System.Diagnostics;
using System.Text;

namespace RouteSweep.Core;

public sealed record ProcessOutput(
    string Stdout,
    string Stderr,
    int ExitCode,
    bool TimedOut)
{
    public string Combined => string.Join("\n", new[] { Stdout, Stderr }.Where(s => !string.IsNullOrEmpty(s)));
}

public sealed class ProcessRunException(string message) : Exception(message);

public static class ProcessRunner
{
    public static async Task<ProcessOutput> RunAsync(
        string executable,
        IEnumerable<string> arguments,
        double timeoutSeconds = 30.0,
        CancellationToken ct = default)
    {
        var psi = new ProcessStartInfo
        {
            FileName = executable,
            UseShellExecute = false,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            RedirectStandardInput = true,
            CreateNoWindow = true,
            StandardOutputEncoding = Encoding.UTF8,
            StandardErrorEncoding = Encoding.UTF8
        };

        foreach (var arg in arguments)
            psi.ArgumentList.Add(arg);

        psi.Environment["NO_COLOR"] = "1";
        psi.Environment["TERM"] = "dumb";

        using var process = new Process { StartInfo = psi };
        try
        {
            if (!process.Start())
                throw new ProcessRunException($"Could not start {Path.GetFileName(executable)}.");
        }
        catch (Exception ex) when (ex is not ProcessRunException)
        {
            throw new ProcessRunException(ex.Message);
        }

        try { process.StandardInput.Close(); } catch { }

        // Read both pipes asynchronously to avoid 64KB buffer deadlocks.
        var stdoutTask = process.StandardOutput.ReadToEndAsync();
        var stderrTask = process.StandardError.ReadToEndAsync();

        using var timeoutCts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeoutCts.CancelAfter(TimeSpan.FromSeconds(Math.Max(1.0, timeoutSeconds)));

        bool timedOut = false;
        try
        {
            await process.WaitForExitAsync(timeoutCts.Token).ConfigureAwait(false);
        }
        catch (OperationCanceledException)
        {
            timedOut = !ct.IsCancellationRequested;
            TryKillTree(process);
        }

        string stdout = await DrainBoundedAsync(stdoutTask, 500).ConfigureAwait(false);
        string stderr = await DrainBoundedAsync(stderrTask, 500).ConfigureAwait(false);
        int exitCode = 0;
        try { exitCode = process.HasExited ? process.ExitCode : -1; } catch { exitCode = -1; }

        if (ct.IsCancellationRequested)
            ct.ThrowIfCancellationRequested();

        return new ProcessOutput(stdout, stderr, exitCode, timedOut);
    }

    private static void TryKillTree(Process process)
    {
        try
        {
            if (!process.HasExited)
                process.Kill(entireProcessTree: true);
        }
        catch
        {
            try { if (!process.HasExited) process.Kill(); } catch { }
        }
    }

    private static async Task<string> DrainBoundedAsync(Task<string> readTask, int ms)
    {
        try
        {
            var finished = await Task.WhenAny(readTask, Task.Delay(ms)).ConfigureAwait(false);
            if (finished == readTask)
                return await readTask.ConfigureAwait(false);
        }
        catch { }
        return "";
    }
}
