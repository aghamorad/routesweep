"""Synthetic package-only QA; never runs a real VPN app or modifies installed apps."""
from pathlib import Path
import os, plistlib, subprocess, tempfile, shutil, sys, unittest
ROOT = Path(__file__).resolve().parents[2]
BASELINE = '--baseline' in sys.argv
if BASELINE: sys.argv.remove('--baseline')
RECIPE = subprocess.check_output(['git','-C',str(ROOT),'show','ae0e68a:script/package_release.sh']) if BASELINE else (ROOT/'script/package_release.sh').read_bytes()
class PackageCases(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix='routesweep-package-fixture-'); self.addCleanup(self.tmp.cleanup)
        self.root=Path(self.tmp.name)/'synthetic'; self.root.mkdir(); r=self.root
        for folder in ('script','RouteSweep/Sources/Core','RouteSweep/Sources/Providers','RouteSweep/Sources/UI','Resources'):
            (r/folder).mkdir(parents=True,exist_ok=True)
        (r/'script/package_release.sh').write_bytes(RECIPE)
        (r/'RouteSweep/Info.plist').write_bytes((ROOT/'RouteSweep/Info.plist').read_bytes())
        (r/'RouteSweep/Sources/Fixture.swift').write_text('print("synthetic package, never launched")\n')
        for name in ('Icon.icns','benign-monster-octopus.png','locations.json','surfshark_clusters.json'):
            (r/'Resources'/name).write_text('invented '+name+'\n')
        self.dest=r/'Distribution'
        self.env=dict(os.environ,GIT_CONFIG_GLOBAL=os.devnull,GIT_CONFIG_NOSYSTEM='1',FIXTURE_ROOT=str(r),FIXTURE_DEST=str(self.dest))
        for cmd in (['init','-q'],['add','.'],['-c','user.name=Fixture','-c','user.email=fixture@localhost','commit','-qm','fixture']):
            subprocess.run(['git',*cmd],cwd=r,env=self.env,check=True)
        x=Path(self.tmp.name)/'FakeXcode'; swift=x/'Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/bin/swiftc'; swift.parent.mkdir(parents=True)
        (x/'Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk').mkdir(parents=True)
        swift.write_text('''#!/bin/bash
set -eu
if [[ "${LATE_DEST:-}" == yes && ! -e "$FIXTURE_DEST" ]]; then
 mkdir -p "$FIXTURE_DEST/RouteSweep.app"; printf keep > "$FIXTURE_DEST/RouteSweep.app/marker"
fi
while [[ $# -gt 0 ]]; do case "$1" in -target) target="$2"; shift 2;; -o) out="$2"; shift 2;; *) shift;; esac; done
exec /usr/bin/xcrun swiftc -target "$target" "$FIXTURE_ROOT/RouteSweep/Sources/Fixture.swift" -o "$out"
'''); swift.chmod(0o755); self.env['XCODE_APP']=str(x)
    def build(self):
        return subprocess.run(['bash','script/package_release.sh'],cwd=self.root,env=self.env,capture_output=True,text=True)
    def test_exact_complete_set(self):
        result=self.build(); self.assertEqual(result.returncode,0,result.stderr)
        expected={'RouteSweep.app','RouteSweep-arm64.app','RouteSweep-0.4.5-universal.zip','RouteSweep-0.4.5-arm64.zip'}
        self.assertEqual(set(p.name for p in self.dest.iterdir()),expected)
        sha=subprocess.check_output(['git','-C',str(self.root),'rev-parse','HEAD'],text=True).strip()
        for app,archs in [('RouteSweep.app',{'arm64','x86_64'}),('RouteSweep-arm64.app',{'arm64'})]:
            app=self.dest/app; info=plistlib.loads((app/'Contents/Info.plist').read_bytes()); self.assertEqual(info['RouteSweepSourceCommit'],sha)
            self.assertEqual(set(subprocess.check_output(['lipo','-archs',app/'Contents/MacOS/RouteSweep'],text=True).split()),archs)
            subprocess.run(['codesign','--verify','--deep','--strict',app],check=True)
            self.assertEqual((app/'Contents/Resources/AppIcon.icns').read_bytes(),(self.root/'Resources/Icon.icns').read_bytes())
    def test_existing_archive_only(self):
        self.dest.mkdir(); marker=self.dest/'RouteSweep-0.4.5-universal.zip'; marker.write_bytes(b'keep')
        self.assertNotEqual(self.build().returncode,0); self.assertEqual(marker.read_bytes(),b'keep')
    def test_late_arrival_preserved(self):
        self.env['LATE_DEST']='yes'; result=self.build(); self.assertNotEqual(result.returncode,0)
        self.assertEqual((self.dest/'RouteSweep.app/marker').read_bytes(),b'keep')
        self.assertEqual(set(p.name for p in self.dest.iterdir()),{'RouteSweep.app'})
    def test_signature_failure_no_publication(self):
        bin=Path(self.tmp.name)/'mockbin'; bin.mkdir(); tool=bin/'codesign'; tool.write_text('#!/bin/sh\nexit 1\n'); tool.chmod(0o755)
        self.env['PATH']=str(bin)+':'+self.env['PATH']; self.assertNotEqual(self.build().returncode,0); self.assertFalse(self.dest.exists())
    def test_dirty_source_refused(self):
        (self.root/'RouteSweep/Sources/Fixture.swift').write_text('print("dirty")\n')
        self.assertNotEqual(self.build().returncode,0); self.assertFalse(self.dest.exists())
if __name__=='__main__': unittest.main()
