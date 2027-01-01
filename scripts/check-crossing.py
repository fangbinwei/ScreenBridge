#!/usr/bin/env python3
"""Prepare without moving the pointer; --move-pointer runs the authorized live fixture."""
import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import subprocess
import sys
from datetime import datetime, timezone

ROOT = Path(__file__).resolve().parents[1]
SCRATCH = ROOT / (os.environ.get('SWIFTPM_BUILD_DIR') or '.build')
OUT = SCRATCH / 'live-checks'


def engine_link_flags():
    """Link the harness against the targets that `swift build` just produced.

    SwiftPM's newer build system (Swift 6.4+) writes .build/debug -> out/Products/Debug with one
    prelinked object per target; the older one wrote per-file objects under .build/debug. An old
    layout can linger next to the new one, so never fall back to objects older than this build.
    """
    debug = (SCRATCH / 'debug').resolve()
    targets = ('BridgeCore', 'PointerTransport', 'DiagnosticPolicy')
    if debug == (SCRATCH / 'out/Products/Debug').resolve() or (debug / 'BridgeCore.o').exists():
        objects = [debug / f'{name}.o' for name in targets]
        modulemap = SCRATCH / 'out/Intermediates.noindex/GeneratedModuleMaps/PointerTransport.modulemap'
        include = debug
    else:
        objects = []
        for name in targets:
            files = sorted((debug / f'{name}.build').glob('*.o'))
            if not files:
                raise RuntimeError(f'Missing build products for {name}')
            objects.extend(files)
        modulemap = debug / 'PointerTransport.build/module.modulemap'
        include = debug / 'Modules'
    built = (debug / 'MappingChecks').stat().st_mtime
    stale = [o for o in objects if not o.is_file() or o.stat().st_mtime < built - 600]
    if stale or not modulemap.is_file():
        raise RuntimeError(f'Build products missing or older than this build: {stale or modulemap}')
    return ['swiftc', '-I', include, '-Xcc', f'-fmodule-map-file={modulemap}',
            '-I', 'Sources/PointerTransport/include', *objects]


def run(argv, **kwargs):
    return subprocess.run([str(a) for a in argv], cwd=ROOT, check=True, **kwargs)


def expected_height(facts):
    # Independent physical-center calculation; do not call the production Mapper.
    start = math.floor(facts['mainY'] + facts['mainHeight'] * .3 + .5)
    mm = (start - facts['mainY']) / facts['mainHeight'] * facts['mainHeightMM']
    mm += (facts['rightHeightMM'] - facts['mainHeightMM']) / 2
    corrected = facts['rightY'] + mm / facts['rightHeightMM'] * facts['rightHeight']
    return start, corrected


def check_fixture(native, mach_timestamps=False, control=False, interval_us=25000):
    command = [str(OUT / ('EngineHarnessUnnormalized' if control else 'EngineHarness')), '--live-engine'] + ([] if native else ['--correct'])
    engine = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    try:
        facts = json.loads(engine.stdout.readline())
        if not facts.get('ready') or facts['correctCursor'] == native:
            raise RuntimeError('Engine did not start in the requested mode')
        start, corrected = expected_height(facts)
        command = [str(OUT / 'CrossingProbe'), '--move-pointer', '--expected-y', str(start if native else corrected)]
        command += ['--interval-us', str(interval_us)]
        if native:
            command += ['--native']
        if mach_timestamps:
            command += ['--mach-timestamps']
        probe = subprocess.run(command, capture_output=True, text=True, timeout=8)
        name = ('control-' if control else '') + ('native' if native else 'corrected') + ('-mach' if mach_timestamps else '-standard') + f'-{interval_us}us'
        (OUT / f'{name}-trace.txt').write_text(probe.stderr)
        result = json.loads(probe.stdout)
        result['case'] = name
        result['engineAliveAtEnd'] = engine.poll() is None
        result['fixture'] = facts
        result['passed'] = result['passed'] and probe.returncode == 0 and result['engineAliveAtEnd']
        return result
    finally:
        if engine.poll() is None:
            engine.terminate()
        output, errors = engine.communicate(timeout=3)
        if 'result' in locals():
            (OUT / f'{name}-engine-trace.txt').write_text(errors)
            sessions = [line[8:] for line in output.splitlines() if line.startswith('SESSION ')]
            result['session'] = json.loads(sessions[-1]) if sessions else None
            result['passed'] = result['passed'] and engine.returncode == 0 and result['session'] is not None and not result['session']['failed']


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--move-pointer', action='store_true', help='Only after explicit consent and hands off the mouse/trackpad')
    args = parser.parse_args()
    run([sys.executable, '-B', '-I', 'scripts/check_app_services.py'])
    OUT.mkdir(parents=True, exist_ok=True)
    run(['swift', 'build', '--disable-automatic-resolution'])
    run([sys.executable, '-B', '-I', 'scripts/check_app_services.py', '--scratch-path', SCRATCH])
    run(['swift', 'run', '--disable-automatic-resolution', 'MappingChecks'])
    run(['clang', 'Tests/LiveChecks/CrossingProbe.c', '-framework', 'ApplicationServices', '-framework', 'IOKit',
         '-Wno-deprecated-declarations', '-o', OUT / 'CrossingProbe'])
    run([OUT / 'CrossingProbe', '--self-check'])
    compile_base = engine_link_flags()
    compile_tail = ['Sources/ScreenBridge/AppEdition.swift', 'Sources/ScreenBridge/AppPreferences.swift',
                    'Sources/ScreenBridge/UpdateCheckFailure.swift',
                    'Sources/ScreenBridge/DiagnosticLog.swift', 'Sources/ScreenBridge/Localization.swift',
                    'Sources/ScreenBridge/CornerActions.swift',
                    'Sources/ScreenBridge/HotCornerSupport.swift', 'Tests/LiveChecks/EngineHarness.swift',
                    '-framework', 'IOKit']
    # In-memory trace in test builds only; emit after stopping, not in callbacks.
    source = (ROOT / 'Sources/ScreenBridge/CursorEngine.swift').read_text()
    source = source.replace('    private var continuity =', '    private var testTrace: [String] = []\n    private var continuity =')
    source = source.replace('        let began = DispatchTime.now().uptimeNanoseconds', '''        let began = DispatchTime.now().uptimeNanoseconds
        if type == .mouseMoved && testTrace.count < 300 {
            testTrace.append("EVENT raw=\\(event.timestamp) at=\\(began) point=\\(event.location) pending=\\(String(describing: pendingPlacement?.point))")
        }''')
    drop = '            recording?.record { $0.staleEvents += 1 }'
    pause = '            passing = on'
    if source.count(drop) != 1 or source.count(pause) != 1:
        raise RuntimeError('Trace fixture no longer matches the engine; inspect before continuing')
    source = source.replace(drop, '            testTrace.append("DROP raw=\\(event.timestamp) normalized=\\(String(describing: timestamp)) at=\\(began)")\n' + drop)
    # The harness requests passthrough exactly once before finishing. Drain
    # the trace there, on the pointer thread, before acknowledging that switch.
    source = source.replace(pause, pause + '\n            for row in testTrace { fputs(row + "\\n", stderr) }')
    instrumented = OUT / 'CursorEngineInstrumented.swift'
    instrumented.write_text(source)
    run([*compile_base, instrumented, *compile_tail, '-o', OUT / 'EngineHarness'])
    # Causal control: same engine, with only the clock normalization bypassed.
    needle = 'let timestamp = eventClock.normalize(event.timestamp, now: began)'
    if source.count(needle) != 1:
        raise RuntimeError('Control fixture no longer matches the engine; inspect before continuing')
    control = OUT / 'CursorEngineUnnormalized.swift'
    control.write_text(source.replace(needle, 'let timestamp: UInt64? = event.timestamp'))
    run([*compile_base, control, *compile_tail, '-o', OUT / 'EngineHarnessUnnormalized'])
    if not args.move_pointer:
        print('Prepared. No pointer movement; the installed application was not changed.')
        return 0
    if any(subprocess.run(['pgrep', '-x', name], capture_output=True).returncode == 0
           for name in ('ScreenBridge', 'ScreenBridgeDev')):
        raise RuntimeError('Quit ScreenBridge before running: two event filters would invalidate the result.')
    report = {'at': datetime.now(timezone.utc).isoformat(), 'scope': 'synthetic relative input on the real desktop',
              'engineSHA256': hashlib.sha256((OUT / 'EngineHarness').read_bytes()).hexdigest(), 'results': []}
    try:
        cases = [(True, True, False), (False, False, True), (False, True, True),
                 (False, False, False), (False, True, False)]
        for native, mach_timestamps, control in cases:
            result = check_fixture(native, mach_timestamps, control)
            expected_pass = not (control and mach_timestamps)
            result['expectedToPass'] = expected_pass
            result['expectationMet'] = result['passed'] == expected_pass
            if not expected_pass:
                result['expectationMet'] = (result['expectationMet'] and result['stampedEvents'] >= 75
                                            and result['returnYError'] > 2 and result['engineAliveAtEnd'])
            report['results'].append(result)
            print(json.dumps(result, ensure_ascii=False), flush=True)
            if not result['expectationMet']:
                break
        report['passed'] = len(report['results']) == len(cases) and all(r['expectationMet'] for r in report['results'])
    except Exception as error:
        report['passed'] = False
        report['error'] = str(error)
    (OUT / 'latest-crossing.json').write_text(json.dumps(report, indent=2, ensure_ascii=False) + '\n')
    print('Result:', OUT / 'latest-crossing.json')
    return 0 if report['passed'] else 1


if __name__ == '__main__':
    sys.exit(main())
