"""Offline build-entrypoint regressions. No Vitis server or board is started."""
import ast
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
TOOLS = ROOT / 'waveform_generator/tools'


def provenance_function():
    # Load pure helpers without importing AMD's SDK or executing the build.
    tree = ast.parse((TOOLS / 'build_processor.py').read_text(encoding='utf-8'))
    functions = ast.Module(body=[node for node in tree.body
                                if isinstance(node, ast.FunctionDef)], type_ignores=[])
    namespace = dict(Path=Path, hashlib=hashlib, re=re, subprocess=subprocess)
    exec(compile(functions, str(TOOLS / 'build_processor.py'), 'exec'), namespace)
    return namespace.get('read_source_provenance')


class SourceProvenanceTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory(prefix='dds provenance ')
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name) / 'checkout'
        self.source = self.root / 'waveform_generator'
        self.source.mkdir(parents=True)
        self.function = provenance_function()
        self.assertTrue(callable(self.function), 'Build provenance needs a testable resolver')
        self.git = shutil.which('git')

    def create_repository(self):
        if not self.git:
            self.skipTest('Git is required for checkout provenance tests')
        for name in ('tools/build_processor.py', 'processor/src/waveform_server_main.c'):
            path = self.source / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text('fixture', encoding='utf-8')
        subprocess.run([self.git, 'init', str(self.root)], check=True, capture_output=True)
        subprocess.run([self.git, '-C', str(self.root), 'add', '.'], check=True, capture_output=True)
        subprocess.run([self.git, '-C', str(self.root), '-c', 'user.name=Offline test',
                        '-c', 'user.email=offline@example.invalid', '-c', 'commit.gpgsign=false',
                        'commit', '-m', 'Offline fixture'], check=True, capture_output=True)
        return subprocess.check_output([self.git, '-C', str(self.root), 'rev-parse', 'HEAD'], text=True).strip()

    def test_nested_checkout_resolves_outer_git(self):
        expected = self.create_repository()
        head, info = self.function(self.source, self.git)
        self.assertEqual(head, expected)
        self.assertEqual(info['kind'], 'git_checkout')

    def test_git_worktree_file_is_supported(self):
        expected = self.create_repository()
        worktree = Path(self.temporary.name) / 'worktree'
        subprocess.run([self.git, '-C', str(self.root), 'worktree', 'add', '--detach',
                        str(worktree)], check=True, capture_output=True)
        head, info = self.function(worktree / 'waveform_generator', self.git)
        self.assertEqual(head, expected)
        self.assertEqual(info['kind'], 'git_checkout')

    def test_migration_export_keeps_recorded_base_head(self):
        (self.root / 'SOURCE_STATE.txt').write_text('HEAD=' + 'a' * 40 + '\n', encoding='utf-8')
        head, info = self.function(self.source, self.git)
        self.assertEqual(head, 'a' * 40)
        self.assertEqual(info['kind'], 'migration_export_with_local_modifications')
        self.assertIn('source_state_sha256', info)

    def test_source_zip_does_not_invent_git_head(self):
        head, info = self.function(self.source, self.git)
        self.assertIsNone(head)
        self.assertEqual(info['kind'], 'source_archive')

    def test_untracked_archive_inside_unrelated_git_does_not_borrow_head(self):
        self.create_repository()
        archive = self.root / 'downloads/waveform_generator'
        archive.mkdir(parents=True)
        head, info = self.function(archive, self.git)
        self.assertIsNone(head)
        self.assertEqual(info['kind'], 'source_archive')

    def test_malformed_migration_provenance_fails_closed(self):
        (self.root / 'SOURCE_STATE.txt').write_text('HEAD=invalid\n', encoding='utf-8')
        with self.assertRaises(RuntimeError):
            self.function(self.source, self.git)


@unittest.skipUnless(os.name == 'nt', 'Windows wrapper checks')
class WindowsWrapperTests(unittest.TestCase):
    def test_powershell_five_is_rejected_before_running_tools(self):
        shell = shutil.which('powershell.exe')
        if not shell:
            self.skipTest('Windows PowerShell 5.1 is not installed')
        with tempfile.TemporaryDirectory(prefix='dds wrapper ') as directory:
            root = Path(directory)
            xsa = root / 'input.xsa'
            xsa.touch()
            output = root / 'fresh output'
            result = subprocess.run([shell, '-NoProfile', '-File', str(TOOLS / 'build_processor.ps1'),
                                     '-Xsa', str(xsa), '-Output', str(output)], capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(b'ScriptRequiresUnmatchedPSVersion', result.stderr)
            self.assertFalse(output.exists())

    def invoke(self, root, *, status=None, exit_code=0, version_exit=0, version='2025.2'):
        xsa = root / 'hardware input.xsa'
        xsa.touch()
        output = root / 'fresh output'
        fixture = root / 'tool fixture.py'
        fixture.write_text('''import json, os, pathlib, sys
if '--version' in sys.argv:
    print('Vitis v' + os.environ['WAVEFORM_TEST_VERSION'] + ' (64-bit) entrypoint test double')
    sys.exit(int(os.environ['WAVEFORM_TEST_VERSION_EXIT']))
out = pathlib.Path(os.environ['WAVEFORM_VITIS_OUTPUT'])
names = ['WAVEFORM_XSA', 'WAVEFORM_PROJECT_ROOT', 'WAVEFORM_GIT', 'WAVEFORM_BUILD_WRAPPER', 'WAVEFORM_BUILD_PURPOSE']
(out / 'probe.json').write_text(json.dumps({name: os.environ[name] for name in names}))
(out / 'build_result.json').write_text(json.dumps(dict(status=os.environ['WAVEFORM_TEST_STATUS'], application_build_id='0x12345678')))
sys.exit(int(os.environ['WAVEFORM_TEST_EXIT']))
''', encoding='utf-8')
        vitis = root / 'fake vitis.cmd'
        vitis.write_text(f'@"{sys.executable}" "{fixture}" %*\n', encoding='utf-8')
        env = dict(os.environ, WAVEFORM_VITIS=str(vitis), WAVEFORM_GIT=shutil.which('git'),
                   WAVEFORM_TEST_STATUS=status or 'VITIS_2025_2_PLATFORM_PROBE_BUILD_PASS',
                   WAVEFORM_TEST_EXIT=str(exit_code), WAVEFORM_TEST_VERSION_EXIT=str(version_exit),
                   WAVEFORM_TEST_VERSION=version)
        shell = shutil.which('pwsh') or shutil.which('powershell')
        result = subprocess.run([shell, '-NoProfile', '-File', str(TOOLS / 'build_processor.ps1'),
                                 '-Xsa', str(xsa), '-Output', str(output), '-Purpose', 'PlatformProbe'],
                                env=env, capture_output=True, text=True)
        return result, output

    def test_environment_override_and_paths_with_spaces(self):
        with tempfile.TemporaryDirectory(prefix='dds wrapper ') as directory:
            result, output = self.invoke(Path(directory))
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            probe = json.loads((output / 'probe.json').read_text())
            self.assertEqual(Path(probe['WAVEFORM_XSA']), Path(directory) / 'hardware input.xsa')
            self.assertEqual(Path(probe['WAVEFORM_PROJECT_ROOT']), ROOT / 'waveform_generator')
            self.assertEqual(Path(probe['WAVEFORM_BUILD_WRAPPER']), output / 'build_processor.ps1')
            self.assertEqual(probe['WAVEFORM_BUILD_PURPOSE'], 'PlatformProbe')
            self.assertTrue((output / 'build_processor.py').is_file())

    def test_tool_failure_is_not_reported_as_success(self):
        with tempfile.TemporaryDirectory(prefix='dds wrapper ') as directory:
            result, _ = self.invoke(Path(directory), exit_code=9)
            self.assertNotEqual(result.returncode, 0)

    def test_amd_windows_version_banner_exit_one_is_accepted(self):
        with tempfile.TemporaryDirectory(prefix='dds wrapper ') as directory:
            result, _ = self.invoke(Path(directory), version_exit=1)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_wrong_tool_version_is_rejected(self):
        with tempfile.TemporaryDirectory(prefix='dds wrapper ') as directory:
            result, output = self.invoke(Path(directory), version='2024.2')
            self.assertNotEqual(result.returncode, 0)
            self.assertFalse((output / 'probe.json').exists())

    def test_matching_status_is_not_accepted_for_platform_probe(self):
        with tempfile.TemporaryDirectory(prefix='dds wrapper ') as directory:
            result, _ = self.invoke(Path(directory), status='MATCHING_VITIS_2025_2_BUILD_PASS')
            self.assertNotEqual(result.returncode, 0)

    def test_existing_output_is_not_overwritten(self):
        with tempfile.TemporaryDirectory(prefix='dds wrapper ') as directory:
            root = Path(directory)
            output = root / 'fresh output'
            output.mkdir()
            sentinel = output / 'keep.txt'
            sentinel.write_text('preserved', encoding='utf-8')
            result, _ = self.invoke(root)
            self.assertNotEqual(result.returncode, 0)
            self.assertEqual(sentinel.read_text(), 'preserved')
            self.assertFalse((output / 'probe.json').exists())

    def test_missing_xsa_fails_before_output_creation(self):
        with tempfile.TemporaryDirectory(prefix='dds wrapper ') as directory:
            root = Path(directory)
            output = root / 'fresh output'
            shell = shutil.which('pwsh') or shutil.which('powershell')
            result = subprocess.run([shell, '-NoProfile', '-File', str(TOOLS / 'build_processor.ps1'),
                                     '-Xsa', str(root / 'missing.xsa'), '-Output', str(output)],
                                    capture_output=True, text=True)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('XSA', result.stdout + result.stderr)
            self.assertFalse(output.exists())


class BashWrapperTests(unittest.TestCase):
    def invoke(self, *, version='2025.2', status='MATCHING_VITIS_2025_2_BUILD_PASS',
               purpose='MatchingCandidate', version_exit=0):
        git = shutil.which('git')
        shell = (Path(git).parents[1] / 'bin/bash.exe') if os.name == 'nt' and git else shutil.which('bash')
        if not shell or not Path(shell).is_file():
            self.skipTest('Bash is required for shell wrapper tests')
        temporary = tempfile.TemporaryDirectory(prefix='dds bash wrapper ')
        self.addCleanup(temporary.cleanup)
        root = Path(temporary.name)
        xsa = root / 'hardware input.xsa'
        xsa.touch()
        output = root / 'fresh output'
        vitis = root / 'fake vitis.sh'
        vitis.write_text('''#!/usr/bin/env bash
if [[ "$1" == --version ]]; then
    printf 'Vitis v%s (64-bit) entrypoint test double\\n' "$WAVEFORM_TEST_VERSION"
    exit "$WAVEFORM_TEST_VERSION_EXIT"
fi
printf '{"status":"%s","application_build_id":"0x12345678"}' "$WAVEFORM_TEST_STATUS" > "$WAVEFORM_VITIS_OUTPUT/build_result.json"
''', encoding='utf-8', newline='\n')
        vitis.chmod(0o755)
        env = dict(os.environ, WAVEFORM_VITIS=vitis.as_posix(), WAVEFORM_PYTHON=Path(sys.executable).as_posix(),
                   WAVEFORM_GIT=git or 'git', WAVEFORM_TEST_VERSION=version, WAVEFORM_TEST_STATUS=status,
                   WAVEFORM_TEST_VERSION_EXIT=str(version_exit))
        result = subprocess.run([str(shell), str(TOOLS / 'build_processor.sh'), str(xsa), str(output), purpose],
                                env=env, capture_output=True, text=True)
        return result, output

    def test_environment_overrides_and_paths_with_spaces(self):
        result, output = self.invoke()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue((output / 'build_processor.py').is_file())

    def test_wrong_version_is_rejected_before_build(self):
        result, output = self.invoke(version='2024.2')
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse((output / 'build_result.json').exists())

    def test_probe_status_cannot_pass_matching_candidate(self):
        result, _ = self.invoke(status='VITIS_2025_2_PLATFORM_PROBE_BUILD_PASS')
        self.assertNotEqual(result.returncode, 0)

    def test_matching_status_cannot_pass_platform_probe(self):
        result, _ = self.invoke(purpose='PlatformProbe')
        self.assertNotEqual(result.returncode, 0)


if __name__ == '__main__':
    unittest.main()
