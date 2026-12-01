from pathlib import Path
import os
import re
import subprocess
import textwrap
import unittest


REPOSITORY_ROOT = Path(__file__).resolve().parents[1]


class AutoMergeGuardTests(unittest.TestCase):
    def run_guard(self, scenario: str, changed_files: str = "1") -> subprocess.CompletedProcess[str]:
        workflow = (REPOSITORY_ROOT / ".github/workflows/guarded-auto-merge.yml").read_text()
        step = workflow.split("      - name: Refuse workflow changes\n", 1)[1].split("\n      - name:", 1)[0]
        body = re.search(r"(?ms)^        run: \|\n(.*)", step)
        self.assertIsNotNone(body)
        script = textwrap.dedent(body.group(1))
        # Exercise the workflow's actual shell control flow without GitHub access.
        fake_gh = r'''
gh() {
  case "$SCENARIO" in
    api-failure) return 42 ;;
    partial-failure) printf '%s\n' 'Sources/App.swift'; return 42 ;;
    ordinary) printf '%s\n' 'Sources/App.swift' 'README.md' ;;
    empty) return 0 ;;
    workflow) printf '%s\n' '.github/workflows/build.yml' ;;
    renamed-workflow)
      printf '%s\n' 'docs/old-build.yml'
      if [[ "$*" == *previous_filename* ]]; then
        printf '%s\n' '.github/workflows/build.yml'
      fi
      ;;
    large-workflow)
      printf '%s\n' '.github/workflows/build.yml'
      for ((i=0; i<10000; i++)); do
        printf 'Sources/LongDirectoryName/File-%s.swift\n' "$i"
      done
      ;;
    *) return 64 ;;
  esac
}
'''
        return subprocess.run(
            ["bash", "--noprofile", "--norc", "-c", fake_gh + script],
            env={**os.environ, "REPOSITORY": "example/tooling", "PR_NUMBER": "7", "SCENARIO": scenario,
                 "CHANGED_FILES": changed_files},
            capture_output=True, text=True, timeout=10,
        )

    def test_api_failure_cannot_authorize_a_merge(self) -> None:
        for scenario in ("api-failure", "partial-failure"):
            with self.subTest(scenario=scenario):
                self.assertNotEqual(self.run_guard(scenario).returncode, 0)

    def test_workflow_edits_and_renames_are_rejected(self) -> None:
        for scenario in ("workflow", "renamed-workflow", "large-workflow"):
            with self.subTest(scenario=scenario):
                result = self.run_guard(scenario)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("Refusing to auto-merge", result.stderr)

    def test_successful_non_workflow_results_still_pass(self) -> None:
        for scenario in ("ordinary", "empty"):
            with self.subTest(scenario=scenario):
                result = self.run_guard(scenario)
                self.assertEqual(result.returncode, 0, result.stderr)

    def test_incomplete_or_unknown_file_counts_cannot_authorize_a_merge(self) -> None:
        for count in ("3001", "10000", "", "null"):
            with self.subTest(count=count):
                self.assertNotEqual(self.run_guard("ordinary", changed_files=count).returncode, 0)
        self.assertEqual(self.run_guard("ordinary", changed_files="3000").returncode, 0)


if __name__ == "__main__":
    unittest.main()
