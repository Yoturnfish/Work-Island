#!/usr/bin/env python3
"""Exercise the actual post-launch version-check block without touching any installed app.

Run: python3 scripts/test_update_verification.py scripts/restart_app.swift
Requires Swift with Foundation; actual AppKit restoration needs separate macOS QA.
"""
import plistlib
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

def main():
    swift = shutil.which("swift")
    if not swift:
        print("SKIP: Swift is not installed; no Swift tests ran.", file=sys.stderr)
        return 77
    source = Path(sys.argv[1]).read_text()
    start = source.index("let installedInfo")
    end = source.index("upgradeSucceeded = true", start)
    snippet = source[start:end]
    expected = {"CFBundleShortVersionString": "0.8.28", "CFBundleVersion": "128"}
    good = plistlib.dumps(expected)
    cases = {
        "valid-xml": (good, "VERIFIED"),
        "valid-binary": (plistlib.dumps(expected, fmt=plistlib.FMT_BINARY), "VERIFIED"),
        "missing": (None, "ROLLBACK: Unable to verify installed version"),
        "malformed": (b"invalid plist!", "ROLLBACK: Unable to verify installed version"),
        "wrong-root": (plistlib.dumps(["not a dictionary"]), "ROLLBACK: Installed version mismatch"),
        "wrong-version": (plistlib.dumps({**expected, "CFBundleShortVersionString": "0.8.27"}), "ROLLBACK: Installed version mismatch"),
        "wrong-build": (plistlib.dumps({**expected, "CFBundleVersion": "127"}), "ROLLBACK: Installed version mismatch"),
    }
    with tempfile.TemporaryDirectory(prefix="workisland-test-") as tmp:
        directory = Path(tmp)
        probe = directory / "probe.swift"
        executable = directory / "probe"
        probe.write_text(
            'import Foundation\n'
            '#if os(Linux)\nimport Glibc\n#else\nimport Darwin\n#endif\n'
            'let target = URL(fileURLWithPath: CommandLine.arguments[1])\n'
            'let version = "0.8.28"\nlet build = "128"\n'
            'func restorePrevious(_ reason: String) -> Never { print("ROLLBACK: " + reason); exit(10) }\n'
            + snippet + '\nprint("VERIFIED")\n'
        )
        compiler = shutil.which("swiftc")
        if compiler:
            subprocess.run([compiler, str(probe), "-o", str(executable)], check=True, timeout=60)
            command = [str(executable)]
        else:
            command = [swift, str(probe)]
        fails = 0
        for name, (data, want) in cases.items():
            app = directory / name
            contents = app / "Contents"
            contents.mkdir(parents=True)
            if data is not None:
                (contents / "Info.plist").write_bytes(data)
            result = subprocess.run(command + [str(app)], capture_output=True, text=True, timeout=30)
            want_code = 0 if want == "VERIFIED" else 10
            ok = result.returncode == want_code and result.stdout.startswith(want)
            fails += not ok
            print(f'{"PASS" if ok else "FAIL"} {name}')
            if not ok:
                print(f'exit={result.returncode}, stdout={result.stdout!r}, stderr={result.stderr[:1000]!r}')
        return bool(fails)

if __name__ == "__main__":
    raise SystemExit(main())
