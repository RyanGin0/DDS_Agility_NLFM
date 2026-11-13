"""Exercise the CI runner with real discovered tests, including false-green cases."""
from pathlib import Path
import subprocess
import sys
import tempfile
import textwrap
import unittest


RUNNER = Path(__file__).resolve().parents[1] / "tools/ci/run_unittests.py"


class CIRunnerTests(unittest.TestCase):
    def run_fixture(self, body, *options):
        self.assertTrue(RUNNER.is_file(), "The fail-closed CI runner is missing")
        with tempfile.TemporaryDirectory(prefix="dds ci runner ") as directory:
            (Path(directory) / "test_fixture.py").write_text(
                "import unittest\n" + textwrap.dedent(body), encoding="utf-8")
            return subprocess.run(
                [sys.executable, str(RUNNER), "--start-directory", directory,
                 "--minimum-tests", "1", *options],
                capture_output=True, text=True, timeout=30)

    def test_successful_suite_returns_zero(self):
        result = self.run_fixture("""
            class Checks(unittest.TestCase):
                def test_success(self): self.assertEqual(2 + 2, 4)
        """)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("tests=1 skipped=0", result.stdout)

    def test_empty_discovery_fails(self):
        result = self.run_fixture("")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("minimum", result.stderr)

    def test_less_than_minimum_fails(self):
        result = self.run_fixture("""
            class Checks(unittest.TestCase):
                def test_success(self): pass
        """, "--minimum-tests", "2")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("minimum", result.stderr)

    def test_failure_is_propagated(self):
        result = self.run_fixture("""
            class Checks(unittest.TestCase):
                def test_failure(self): self.fail('deliberate failure')
        """)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("deliberate failure", result.stderr)

    def test_unexpected_skip_fails(self):
        result = self.run_fixture("""
            class Checks(unittest.TestCase):
                def test_success(self): pass
                @unittest.skip('not available')
                def test_skipped(self): pass
        """)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("unexpected skip", result.stderr)

    def test_only_named_skip_with_exact_count_is_allowed(self):
        result = self.run_fixture("""
            class Checks(unittest.TestCase):
                def test_success(self): pass
                @unittest.skip('platform-specific')
                def test_platform(self): pass
        """, "--expected-skips", "1", "--allow-skip-prefix", "test_fixture.Checks.test_platform")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("tests=2 skipped=1", result.stdout)

    def test_skip_count_mismatch_fails(self):
        result = self.run_fixture("""
            class Checks(unittest.TestCase):
                def test_success(self): pass
        """, "--expected-skips", "1", "--allow-skip-prefix", "test_fixture.Checks.test_platform")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("skip count", result.stderr)

    def test_allowed_count_does_not_allow_different_skipped_test(self):
        result = self.run_fixture("""
            class Checks(unittest.TestCase):
                def test_success(self): pass
                @unittest.skip('unexpected tool missing')
                def test_other(self): pass
        """, "--expected-skips", "1", "--allow-skip-prefix", "test_fixture.PlatformOnly.")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("unexpected skip", result.stderr)

    def test_all_skipped_is_not_a_success(self):
        result = self.run_fixture("""
            class Checks(unittest.TestCase):
                @unittest.skip('platform-specific')
                def test_platform(self): pass
        """, "--expected-skips", "1", "--allow-skip-prefix", "test_fixture.Checks.")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("no tests executed", result.stderr)

    def test_expected_failure_is_not_hidden(self):
        result = self.run_fixture("""
            class Checks(unittest.TestCase):
                @unittest.expectedFailure
                def test_known_broken(self): self.fail('known failure')
        """)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("expected failures", result.stderr)

    def test_import_error_fails(self):
        result = self.run_fixture("raise RuntimeError('import broken')")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("import broken", result.stderr)

    def test_nonpositive_minimum_is_rejected(self):
        result = self.run_fixture("", "--minimum-tests", "0")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("positive", result.stderr)


if __name__ == "__main__":
    unittest.main()
