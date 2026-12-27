#!/usr/bin/env python3
"""Exercise the unpacked QA executable with disposable work and preference suites only."""
import json, os, pathlib, subprocess, sys, tempfile, uuid
repo = pathlib.Path(__file__).resolve().parents[1]
fixture = next(iter(repo.glob("*/Fixtures/parity_fixture_v1.json")))
binary = pathlib.Path(sys.argv[1]).resolve(strict=True)
with tempfile.TemporaryDirectory(prefix="routesweep-qa-", dir="/private/tmp") as tmp:
    root = pathlib.Path(tmp)
    env={**os.environ,"HOME":str(root),"CFFIXED_USER_HOME":str(root),"ROUTESWEEP_QA_ROOT":str(root)}
    suite = "com.dot.adversarial.guard." + uuid.uuid4().hex
    keep = root / "occupied"; keep.mkdir()
    marker = keep / "keep.txt"; marker.write_text("untouched")
    sym = root / "symlink"; sym.symlink_to(keep, target_is_directory=True)
    old = root / "old.json"; old.write_text("previous report")
    broken = root / "bad.json"; broken.write_text("{bad")
    def run(label, work, phase="primary", source=fixture, report=None, prefs=suite):
        report = report or root / (label + ".json")
        result = subprocess.run([str(binary), "--acceptance-fixture", str(source),
            "--defaults-suite", prefs, "--phase", phase, "--work-dir", str(work),
            "--acceptance-out", str(report)], capture_output=True, timeout=30, env=env)
        print(label, "exit", result.returncode)
        return result.returncode, report
    try:
        assert run("occupied", keep)[0] == 2 and marker.read_text() == "untouched"
        assert run("symlink to occupied", sym)[0] == 2 and marker.read_text() == "untouched"
        assert run("unowned relaunch", root/"fresh", "relaunch")[0] == 2
        assert run("previous report", root/"no-run", report=old)[0] == 2 and old.read_text() == "previous report"
        assert run("invalid phase", root/"no-run", "invalid")[0] == 2
        assert run("invalid prefs", root/"no-run", prefs="com.dot.test.unapproved."+uuid.uuid4().hex)[0] == 2
        code, report = run("malformed fixture", root/"no-run", source=broken)
        assert code == 1 and not json.loads(report.read_text())["passed"]
        code, report = run("isolated primary", root/"valid")
        assert code == 0 and json.loads(report.read_text())["passed"]
        code, report = run("owned relaunch", root/"valid", "relaunch")
        assert code == 0 and json.loads(report.read_text())["passed"]
        subprocess.run(["defaults", "delete", suite], capture_output=True)
        suite = "com.dot.adversarial.guard." + uuid.uuid4().hex
        with tempfile.TemporaryDirectory(prefix="dot-acceptance-tmp-", dir="/tmp") as explicit_tmp:
            code, report = run("explicit tmp primary", pathlib.Path(explicit_tmp))
            assert code == 0 and json.loads(report.read_text())["passed"]
            code, report = run("explicit tmp relaunch", pathlib.Path(explicit_tmp), "relaunch")
            assert code == 0 and json.loads(report.read_text())["passed"]
        print("PASS: eleven packaged acceptance isolation cases")
    finally:
        subprocess.run(["defaults", "delete", suite], capture_output=True)
