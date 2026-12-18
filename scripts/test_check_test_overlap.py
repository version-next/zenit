#!/usr/bin/env python3
"""Contract tests for scripts/check_test_overlap.py against fake test binaries.

Each fake binary speaks the build runner's protocol the way a Zig test binary
does: it answers query_test_metadata with a fixed test list and exits on exit.
"""
import os
import stat
import subprocess
import sys
import tempfile
import textwrap
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import check_test_overlap as overlap  # noqa: E402

FAKE = textwrap.dedent("""\
    #!{python}
    import struct, sys
    names = {names!r}
    assert sys.argv[1:] == ["--listen=-"], sys.argv
    out, inp = sys.stdout.buffer, sys.stdin.buffer
    version = b"0.17.0"
    out.write(struct.pack("<II", 0, len(version)) + version); out.flush()
    while True:
        tag, length = struct.unpack("<II", inp.read(8)); inp.read(length)
        if tag == 0:
            sys.exit(0)
        assert tag == 4, tag
        strings, offsets = b"\\0", []
        for n in names:
            offsets.append(len(strings)); strings += n.encode() + b"\\0"
        body = struct.pack("<II", len(strings), len(names))
        body += struct.pack(f"<{{len(names)}}I", *offsets) + struct.pack(f"<{{len(names)}}I", *([0] * len(names)))
        body += strings
        out.write(struct.pack("<II", 3, len(body)) + body); out.flush()
""")


class OverlapGate(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)

    def fake(self, name, tests):
        path = os.path.join(self.dir.name, name)
        with open(path, "w") as f:
            f.write(FAKE.format(python=sys.executable, names=list(tests)))
        os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)
        return path

    def run_gate(self, *args):
        return subprocess.run([sys.executable, os.path.join(HERE, "check_test_overlap.py"), *args],
                              capture_output=True, text=True)

    def test_lists_tests_without_running_them(self):
        path = self.fake("a", ["m.test.one", "m.test.two", "m.test_0"])
        self.assertEqual(overlap.list_tests(path), ["m.test.one", "m.test.two", "m.test_0"])
        self.assertEqual(overlap.list_tests(self.fake("empty", [])), [])

    def test_disjoint_binaries_pass(self):
        a = self.fake("a", ["a.test.x", "a.test.y"])
        b = self.fake("b", ["b.test.x"])
        r = self.run_gate(f"Debug|a|src/a.zig|{a}", f"Debug|b|src/b.zig|{b}")
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("2 test binaries, 3 tests", r.stdout)

    def test_a_test_in_two_binaries_of_one_configuration_fails(self):
        a = self.fake("a", ["shared.test.x", "ui_root.test.y"])
        b = self.fake("b", ["shared.test.x", "core_root.test.z"])
        r = self.run_gate(f"Debug|ui|src/ui/ui_root.zig|{a}", f"Debug|core|src/ui/core_root.zig|{b}")
        self.assertEqual(r.returncode, 1)
        self.assertIn("1 tests run in more than one binary", r.stderr)
        self.assertIn("[Debug] 1 tests in core + ui", r.stderr)
        self.assertIn("src/ui/shared.zig: test.x", r.stderr)
        self.assertNotIn("test.y", r.stderr)

    def test_a_file_reached_from_roots_in_different_directories_is_one_test(self):
        # src/ui/reactive/signal.zig, from a root in src/ui/reactive/ and one in src/ui/.
        a = self.fake("a", ["signal.test.x"])
        b = self.fake("b", ["reactive.signal.test.x"])
        r = self.run_gate(f"Debug|reactive|src/ui/reactive/reactive.zig|{a}", f"Debug|ui|src/ui/ui_root.zig|{b}")
        self.assertEqual(r.returncode, 1)
        self.assertIn("src/ui/reactive/signal.zig: test.x", r.stderr)

    def test_same_named_tests_of_different_files_are_different_tests(self):
        # Every mod.zig root names its unnamed block mod.test_0.
        a = self.fake("a", ["mod.test_0", "mod.test.x"])
        b = self.fake("b", ["mod.test_0", "mod.test.x"])
        r = self.run_gate(f"Debug|i18n|src/i18n/mod.zig|{a}", f"Debug|trace|src/trace/mod.zig|{b}")
        self.assertEqual(r.returncode, 0, r.stderr)

    def test_anonymous_test_blocks_count_like_named_ones(self):
        a = self.fake("a", ["shared.test_0"])
        b = self.fake("b", ["shared.test_0"])
        self.assertEqual(self.run_gate(f"Debug|a|src/a.zig|{a}", f"Debug|b|src/b.zig|{b}").returncode, 1)

    def test_configuration_variants_may_share_tests(self):
        a = self.fake("a", ["env.test.x"])
        b = self.fake("b", ["env.test.x"])
        r = self.run_gate(f"Debug|env|src/env.zig|{a}", f"Debug+formal-environment|env-formal|src/env.zig|{b}")
        self.assertEqual(r.returncode, 0, r.stderr)

    def test_one_binary_run_as_shards_is_listed_once(self):
        # build.zig passes each binary once, however many shard runs it has.
        a = self.fake("a", ["m.test.x"])
        self.assertEqual(self.run_gate(f"Debug|suite|src/m.zig|{a}").returncode, 0)

    def test_manifest_lists_every_test_by_source_file(self):
        a = self.fake("a", ["mod.test.x", "mod.test_0"])
        b = self.fake("b", ["mod.test.x"])
        out = os.path.join(self.dir.name, "manifest.tsv")
        r = self.run_gate(f"--manifest={out}", f"debug|i18n|src/i18n/mod.zig|{a}", f"fast|trace|src/trace/mod.zig|{b}")
        self.assertEqual(r.returncode, 0, r.stderr)
        with open(out) as f:
            self.assertEqual(f.read().splitlines(), [
                "debug\tsrc/i18n/mod.zig\ttest.x\ti18n",
                "debug\tsrc/i18n/mod.zig\ttest_0\ti18n",
                "fast\tsrc/trace/mod.zig\ttest.x\ttrace",
            ])

    def test_malformed_arguments_are_rejected(self):
        with self.assertRaises(ValueError):
            overlap.parse_binary_arg("Debug|label|/bin/x")
        with self.assertRaises(ValueError):
            overlap.parse_binary_arg("|label|src/x.zig|/bin/x")

    def test_identity_resolves_names_to_source_files(self):
        self.assertEqual(overlap.test_identity("src/ui/tests_root.zig", "components.table.mod.test.table: sweep"),
                         ("src/ui/components/table/mod.zig", "test.table: sweep"))
        self.assertEqual(overlap.test_identity("src/ui/tests_root.zig", "tests_root.test_0"),
                         ("src/ui/tests_root.zig", "test_0"))
        # A dotted test name: only the first .test. separates the module path.
        self.assertEqual(overlap.test_identity("src/a.zig", "a.test.v1.2 parses"), ("src/a.zig", "test.v1.2 parses"))
        self.assertEqual(self.run_gate().returncode, 2)


if __name__ == "__main__":
    unittest.main()
