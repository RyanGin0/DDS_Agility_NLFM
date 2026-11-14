"""Reject native-regression reports that omit coverage or invent hardware results."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest


CHECKER = Path(__file__).resolve().parents[1] / "tools/ci/check_native_report.py"
BASE_SUITES = ["hop_protocol", "hop_mailbox", "hop_tcp", "waveform_tcp", "boot_epoch",
               "tcp_stream", "tcp_lifecycle_receive", "tcp_lifecycle_sent_pending",
               "tcp_lifecycle_sent_flush", "tcp_lifecycle_poll"]


class NativeReportTests(unittest.TestCase):
    def run_fixture(self, mutate=None):
        self.assertTrue(CHECKER.is_file(), "The native coverage checker is missing")
        schema = [{"file": f"schema_{number}.bin"} for number in range(24)]
        cwq2 = [{"file": f"cwq2_{number}.bin"} for number in range(11)]
        report = {"status": "PASS", "hardware": "NOT_RUN", "compiler": "gcc",
                  "suites": BASE_SUITES + [f"schema_{i}" for i in range(24)]
                            + [f"cwq2_{i}" for i in range(11)]}
        if mutate:
            mutate(report, schema, cwq2)
        with tempfile.TemporaryDirectory(prefix="dds native report ") as directory:
            root = Path(directory)
            (root / "schema3_manifest.json").write_text(json.dumps(schema), encoding="utf-8")
            (root / "cwq2_manifest.json").write_text(json.dumps({"frames": cwq2}), encoding="utf-8")
            report_path = root / "verification.json"
            report_path.write_text(json.dumps(report), encoding="utf-8")
            return subprocess.run([sys.executable, str(CHECKER), str(report_path),
                                   "--vectors", str(root)], capture_output=True,
                                  text=True, timeout=30)

    def test_complete_report_passes(self):
        result = self.run_fixture()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("45", result.stdout)

    def test_failed_status_is_rejected(self):
        result = self.run_fixture(lambda report, *_: report.update(status="FAIL"))
        self.assertNotEqual(result.returncode, 0)

    def test_hardware_claim_is_rejected(self):
        result = self.run_fixture(lambda report, *_: report.update(hardware="PASS"))
        self.assertNotEqual(result.returncode, 0)

    def test_missing_suite_is_rejected(self):
        result = self.run_fixture(lambda report, *_: report["suites"].pop())
        self.assertNotEqual(result.returncode, 0)

    def test_duplicate_suite_cannot_replace_missing_suite(self):
        def mutate(report, *_):
            report["suites"][-1] = report["suites"][0]
        result = self.run_fixture(mutate)
        self.assertNotEqual(result.returncode, 0)

    def test_truncated_vector_manifest_is_rejected(self):
        result = self.run_fixture(lambda report, schema, cwq2: cwq2.pop())
        self.assertNotEqual(result.returncode, 0)

    def test_duplicate_vector_is_rejected(self):
        def mutate(report, schema, cwq2):
            cwq2[-1] = cwq2[0]
        result = self.run_fixture(mutate)
        self.assertNotEqual(result.returncode, 0)


if __name__ == "__main__":
    unittest.main()
