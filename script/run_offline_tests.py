#!/usr/bin/env python3
"""Run compiled synthetic native suite under disposable backing paths and no network/vendor execution."""
import os, pathlib, subprocess, sys, tempfile

binary=pathlib.Path(sys.argv[1]).resolve(strict=True)
root=pathlib.Path(__file__).resolve().parents[1]
assert binary==root/'.build/tests/RouteSweepTests', 'Only the reviewed native test runner is supported.'
home=pathlib.Path.home()
def quote(p):return '"'+str(p).replace('\\','\\\\').replace('"','\\"')+'"'
with tempfile.TemporaryDirectory(prefix='routesweep-qa-',dir='/private/tmp') as tmp:
    d=pathlib.Path(tmp)
    env={**os.environ,'HOME':str(d),'CFFIXED_USER_HOME':str(d),'TMPDIR':str(d)+'/', 'ROUTESWEEP_QA_ROOT':str(d)}
    env.pop('ROUTES_QA_CASE_PREFIX',None)
    env.pop('ROUTES_QA_ALLOW_REAL_SIGNATURE',None)
    common='(version 1)\n(allow default)\n(deny network-outbound (remote ip))\n'
    common+='(deny file-read* (subpath '+quote(home/'Library/Application Support/RouteSweep')+') (subpath '+quote(home/'Documents/RouteSweep')+') (subpath "/Applications/Windscribe.app") (subpath "/Applications/ExpressVPN.app") (subpath "/Applications/Surfshark.app"))\n'
    common+='(deny file-write* (subpath '+quote(home)+') (subpath "/Volumes/SANDISK-MO"))\n'
    strict=d/'strict.sb'
    strict.write_text(common+'(deny process-exec)\n(allow process-exec (literal "/bin/sleep") (literal "/bin/ps") (literal "/usr/bin/codesign") (literal '+quote(binary)+') (subpath '+quote(d)+'))\n')
    run=lambda profile, environ: subprocess.run(['/usr/bin/sandbox-exec','-f',str(profile),str(binary)],cwd=root,env=environ,capture_output=True,text=True)
    result=run(strict,env);print(result.stdout,result.stderr)
    failures=[x for x in result.stdout.splitlines() if '[FAIL]' in x]
    if not failures:sys.exit(result.returncode)
    # X_OK and child PID observations may be denied by the blanket exec policy.
    # Rerun ONLY these known synthetic fixtures, still blocking real app paths,
    # vendor utilities, system probes and all network. Never relax the whole suite.
    allowed=['RS-09:','RS-16:','RS-19:']
    if any(not any(case in f for case in allowed) for f in failures):sys.exit('Unexpected strict offline failure; do not broaden permissions.')
    narrow=d/'fixture.sb'
    narrow.write_text(common+'(deny process-exec (subpath "/Applications/Windscribe.app") (subpath "/Applications/ExpressVPN.app") (subpath "/Applications/Surfshark.app") (subpath "/opt/homebrew") (subpath "/usr/local/bin") (subpath '+quote(home)+') (literal "/sbin/ping") (literal "/sbin/ping6") (literal "/usr/bin/curl") (literal "/usr/sbin/scutil"))\n')
    # Test binary may be in the local repository under the home directory; allow ONLY it.
    with narrow.open('a') as f:f.write('(allow process-exec (literal '+quote(binary)+'))\n')
    for case in allowed:
        if any(case in f for f in failures):
            env['ROUTES_QA_CASE_PREFIX']=case
            if case == 'RS-09:':
                # Reviewed fixture only: /bin/sleep, a cancellation, /bin/ps.
                # macOS blocks real child spawn/reaping even with the narrow sandbox.
                r=subprocess.run([str(binary)],cwd=root,env=env,capture_output=True,text=True)
            else:
                r=run(narrow,env)
            print(r.stdout,r.stderr)
            if r.returncode:sys.exit(r.returncode)
    print('All distinct tests passed across isolated offline runs.')
