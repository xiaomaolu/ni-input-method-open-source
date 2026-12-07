#!/usr/bin/env python3
"""Exercise concurrent launch and restart of ONLY the supplied menu app.
No input source registration/selection and no installation. GUI session required.
"""
import os, pathlib, plistlib, subprocess, sys, tempfile, time
app = pathlib.Path(sys.argv[1]).resolve()
info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
assert info['CFBundleIdentifier'] == 'com.bluuemp.ni.menubar'
binary = app / 'Contents/MacOS/NiMenuBar'
# Exercise the exact signed bundle while keeping its singleton lock separate
# from the installed companion that may already be running in this session.
isolated_home = tempfile.TemporaryDirectory(prefix='ni-menu-runtime-')
environment = dict(os.environ, CFFIXED_USER_HOME=isolated_home.name)
status = lambda: subprocess.check_output([str(binary), '--diagnose-status'], text=True, timeout=10, env=environment)
before = status()
processes = []
try:
    processes = [subprocess.Popen([str(binary), '--login'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=environment) for _ in range(6)]
    deadline = time.monotonic() + 8
    while time.monotonic() < deadline:
        live = [p for p in processes if p.poll() is None]
        if len(live) == 1 and all(p.returncode in (None, 0) for p in processes):
            break
        time.sleep(.1)
    assert len(live) == 1, f'Expected one owner, got {len(live)}'
    assert all(p.returncode in (None, 0) for p in processes)
    time.sleep(.5)
    assert live[0].poll() is None, 'Owner exited after startup'
    assert status() == before, 'Startup changed observed input-source state'
    live[0].terminate()
    live[0].wait(timeout=5)
    restarted = subprocess.Popen([str(binary), '--login'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=environment)
    processes.append(restarted)
    time.sleep(1)
    assert restarted.poll() is None, 'Stale lock prevented restart'
    assert status() == before
    print('PASS: 6 simultaneous launches produce one owner; restart releases lock; TIS state preserved')
    print('scope=menu_companion_processes_not_native_input_menu_or_typing')
finally:
    for process in processes:
        if process.poll() is None:
            process.terminate()
            try: process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait(timeout=5)

    isolated_home.cleanup()
