"""Exercise the verification script's mount lifecycle without mounting a disk."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[1] / "apps/agent-tooling-macos/scripts/verify-dmg.sh"


class VerifyDiskImageTests(unittest.TestCase):
    def run_verification(self, busy_attempts, signature_status=0):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            image = root / "fixture.dmg"
            image.touch()

            def stub(name, body):
                path = root / name
                path.write_text("#!/bin/bash\nset -eu\n" + body)
                path.chmod(0o700)

            stub("sleep", "exit 0\n")
            stub("codesign", 'exit "$SIGNATURE_STATUS"\n')
            stub("hdiutil", r'''
case "$1" in
  verify) exit 0 ;;
  attach)
    while [[ "$1" != "-mountpoint" ]]; do shift; done
    mount="$2"
    echo "$mount" > "$TMPDIR/mount"
    app="$mount/Agent Tooling.app/Contents"
    mkdir -p "$app/Helpers" "$app/MacOS" "$app/Resources"
    echo fixture > "$app/Resources/LICENSE.txt"
    ln -s /Applications "$mount/Applications"
    for tool in Helpers/agent-tooling Helpers/agent-tooling-mcp MacOS/AgentTooling; do
      ln -s /usr/bin/true "$app/$tool"
    done
    ;;
  detach)
    test "$2" = "$(cat "$TMPDIR/mount")"
    echo attempt >> "$TMPDIR/attempts"
    if (( $(wc -l < "$TMPDIR/attempts") <= BUSY_ATTEMPTS )); then exit 1; fi
    mv "$2" "$TMPDIR/detached"
    mkdir "$2"
    ;;
  *) exit 64 ;;
esac
''')
            env = dict(os.environ, TMPDIR=directory, PATH=f"{directory}:/usr/bin:/bin",
                       SIGNATURE_STATUS=str(signature_status), BUSY_ATTEMPTS=str(busy_attempts))
            result = subprocess.run(["/bin/bash", SCRIPT, image], capture_output=True, text=True,
                                    env=env, timeout=10)
            attempts = (root / "attempts").read_text().splitlines()
            mount = Path((root / "mount").read_text().strip())
            return result, len(attempts), mount.exists()

    def test_transiently_busy_mount_finishes_before_success(self):
        result, attempts, mounted = self.run_verification(1)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(attempts, 2)
        self.assertFalse(mounted)
        self.assertIn("Verified disk image", result.stdout)

    def test_permanently_busy_mount_reports_failure(self):
        result, attempts, mounted = self.run_verification(10)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(attempts, 3)
        self.assertTrue(mounted)
        self.assertIn("Could not detach", result.stderr)
        self.assertNotIn("Verified disk image", result.stdout)

    def test_bad_signature_still_detaches_and_fails(self):
        result, attempts, mounted = self.run_verification(1, signature_status=42)
        self.assertEqual(result.returncode, 42)
        self.assertEqual(attempts, 2)
        self.assertFalse(mounted)
        self.assertNotIn("Verified disk image", result.stdout)
