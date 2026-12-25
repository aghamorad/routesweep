#!/usr/bin/env python3
"""Round-trip synthetic vendor text through the shipping exporter and a second CSV parser."""
import csv
import io
import pathlib
import subprocess
import tempfile

root = pathlib.Path(__file__).resolve().parents[1]
files = ['RouteSweep/Sources/Models.swift', 'RouteSweep/Sources/AppState.swift']
files += [str(p.relative_to(root)) for d in ('Core', 'Providers') for p in (root / 'RouteSweep/Sources' / d).glob('*.swift')]
with tempfile.TemporaryDirectory() as d:
    tmp = pathlib.Path(d)
    source = tmp / 'Fixture.swift'
    source.write_text(r'''import Foundation
@main struct Fixture {
    static func main() {
        let loc = VPNLocation(id: "fixture", city: "North, West", node: "desk\"A\rB", country: "  =labels", countryCode: "XX", continent: "", isPremium: false)
        let target = RouteTarget(provider: .surfshark, location: loc, identifier: "fixture", proto: "tcp", port: 443)
        var r = SweepResult(target: target)
        r.failureReason = "needs \"manual\"\nreview"
        print(RunHistory.csv(for: SweepRun(provider: .surfshark, results: [r])), terminator: "")
    }
}
''')
    subprocess.run(['xcrun', 'swiftc', '-parse-as-library', '-target',
                    subprocess.check_output(['uname', '-m'], text=True).strip() + '-apple-macosx13.0',
                    *[str(root / f) for f in files], str(source), '-o', str(tmp/'probe')], check=True)
    data = subprocess.check_output([str(tmp/'probe')]).decode('utf-8')
    rows = list(csv.reader(io.StringIO(data, newline=''), strict=True))
    assert len(rows) == 2 and len(rows[0]) == len(rows[1]), 'CSV row or column boundaries changed'
    got = dict(zip([key.lower() for key in rows[0]], rows[1]))
    assert (got.get('city') or got.get('location')) == 'North, West', 'city punctuation lost'
    assert got['node'] == 'desk"A\rB', 'node not preserved'
    assert got['country'] == "'  =labels", 'formula-like name must be literal spreadsheet text'
    assert (got.get('note') or got.get('failurereason')) == 'needs "manual"\nreview', 'note not preserved'
    print('PASS: exported row, punctuation, quotes, CR, newline and literal formula prefix')
