// Offline microbenchmark; no real providers or transport. Bind the private recorder once
// so exactly the same synthetic mutation and serialization workload runs on both revisions.
using RouteSweep.Core;
using System.Diagnostics;
using System.Reflection;
using System.Text.Json;
var flags=BindingFlags.Instance|BindingFlags.NonPublic;
var rows=Enumerable.Range(0,1200).Select(i=> new SweepResult{ Target=new RouteTarget(ProviderKind.Surfshark,new VpnLocation("x"+i, "city"+i,"node"+i,"Country","XX","",false),"fixture"+i,"tcp",443),Outcome=RouteOutcome.Skipped,FailureReason="fixture only"}).ToArray();
var opts=new JsonSerializerOptions{PropertyNamingPolicy=JsonNamingPolicy.CamelCase};
for(int round=0;round<4;round++){
 var eng=new SweepEngine(); var g=Guid.NewGuid();
 typeof(SweepEngine).GetField("_activeRunId",flags)!.SetValue(eng,g);
 typeof(SweepEngine).GetField("_totalCount",flags)!.SetValue(eng,rows.Length);
 var record=typeof(SweepEngine).GetMethod("RecordResult",flags)!.CreateDelegate<Action<Guid,SweepResult>>(eng);
 var sw=Stopwatch.StartNew(); long a=GC.GetAllocatedBytesForCurrentThread();
 foreach(var r in rows) record(g,r);
 var insMs=sw.Elapsed.TotalMilliseconds; var insB=GC.GetAllocatedBytesForCurrentThread()-a;
 var full=eng.GetSnapshot(); if(full.Results.Count!=1200||full.Accounting.Skipped!=1200) throw new Exception("lost results");
 var partial=typeof(SweepEngine).GetMethod("GetStatusSnapshot");
 var get=partial?.CreateDelegate<Func<long,int,SweepSnapshot>>(eng);
 var ep=(long?)typeof(SweepSnapshot).GetProperty("ResultsEpoch")?.GetValue(full)??0;
 _=JsonSerializer.SerializeToUtf8Bytes(full,opts); sw.Restart(); a=GC.GetAllocatedBytesForCurrentThread(); long wire=0;
 for(var j=0;j<20;j++) wire+=JsonSerializer.SerializeToUtf8Bytes(get==null?eng.GetSnapshot():get(ep,1200),opts).Length;
 Console.WriteLine($"round={round} record_ms={insMs:F2} record_alloc_bytes={insB} poll20_ms={sw.Elapsed.TotalMilliseconds:F2} poll20_alloc_bytes={GC.GetAllocatedBytesForCurrentThread()-a} poll20_wire_bytes={wire}");
}
