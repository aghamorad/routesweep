#!/usr/bin/env python3
"""Exercise the embedded installer script on disposable directories; Launch Services is stubbed."""
from pathlib import Path
import tempfile, subprocess, re, sys, os, textwrap, shlex
root = Path(__file__).resolve().parents[1]
src = next(root.glob("Housekeeping/Sources/SelfUpdate/SelfUpdateEngine.swift"), None)
hk = src is not None
text = (src or (root/"RouteSweep/Sources/Core/UpdateChecker.swift")).read_text()
s = textwrap.dedent(re.search(r'let (?:body|script) = """\n( *#!/bin/sh.*?)\n *"""', text, re.S)[1])
errors=[]
for case in ("launch failure", "success", "old copy busy", "backup collision"):
 with tempfile.TemporaryDirectory() as td:
    d = Path(td); stage=d/'stage'; stage.mkdir()
    new=stage/"candidate.app"; dest=d/"App with spaces.app"; keep=d/"Previous"/"old.app"
    for f,marker in ((new,"new"),(dest,"old")):
        f.mkdir(); (f/"marker").write_text(marker)
    keep.parent.mkdir()
    if case=="backup collision":
        keep.mkdir(); (keep/"marker").write_text("another backup")
    pid=str(os.getpid()) if case=="old copy busy" else "0"
    if pid=="0": pid="9999999"
    p=s
    # Substitute launch only, with an immediate synthetic OS error or success. No app is opened.
    p=re.sub(r'(?m)(^\s*|if |&& |\|\| )(?:/usr/bin/)?open(?=\s)',lambda m:m[1]+("false" if case=="launch failure" else "true"),p)
    p=re.sub(r'(?m)^\s*sleep (?:0.2|0.5)$','        :',p)
    p=p.replace('\\(pid)',pid)
    for var, path in [('currentApp',dest),('backupApp',keep),('newApp',new),('stageDir',stage)]:
        p=p.replace('\\(shellQuote('+var+'.path))',shlex.quote(str(path)))
    helper=d/"apply.sh"; helper.write_text(p)
    (d/".Trash").mkdir()
    r=subprocess.run(["/bin/sh",str(helper),pid,str(new),str(dest),str(keep),str(stage)],env={**os.environ,"HOME":td},capture_output=True,timeout=10)
    markers=lambda f: (f/"marker").read_text() if (f/"marker").exists() else None
    good=(r.returncode==0 and markers(dest)=="new" and (markers(keep)=="old" or any(markers(x)=="old" for x in (d/".Trash").glob("*.app")))) if case=="success" else (r.returncode!=0 and markers(dest)=="old" and (case!="backup collision" or markers(keep)=="another backup"))
    print(f'{"PASS" if good else "FAIL"} {case}: exit={r.returncode}, active={markers(dest)}')
    if not good: errors.append(case)
sys.exit(bool(errors))
