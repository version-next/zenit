#!/usr/bin/env python3
"""Unit tests for the preview launcher's input discovery.

No app, no GUI: builds a fake project with a fake compiler cache manifest.
"""
from pathlib import Path
import os
import sys
import tempfile
import time
import unittest

REPO = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(REPO / 'tools'))
from preview import Inputs


def manifest(paths):
    # Shaped like the compiler's records: binary header bytes, prefix index 0 (absolute), then
    # the NUL-terminated path.
    out = b''
    for p in paths:
        out += b'\x10\x00\x00\x00\x00\x00\x00\x00\xde\xad\xbe\xef\x00' + p.encode() + b'\x00'
    return out


class ExternalInputs(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        base = Path(self.tmp.name).resolve()
        self.project = base / 'app'
        (self.project / 'src').mkdir(parents=True)
        (self.project / 'src' / 'main.zig').write_text('pub fn main() void {}\n')
        (self.project / 'build.zig').write_text('// build\n')
        self.dep = base / 'sibling-dep' / 'src' / 'lib.zig'
        self.dep.parent.mkdir(parents=True)
        self.dep.write_text('pub const x = 1;\n')
        (self.project / '.zig-cache' / 'h').mkdir(parents=True)

    def tearDown(self):
        self.tmp.cleanup()

    def write_manifest(self, name, paths):
        (self.project / '.zig-cache' / 'h' / name).write_bytes(manifest(paths))

    def test_sibling_dependency_is_watched_and_its_edits_change_the_digest(self):
        inputs = Inputs(self.project)
        before = inputs.snapshot()
        self.write_manifest('aaaa', [
            str(self.project / 'src' / 'main.zig'),  # inside the root: already watched
            str(self.dep),
            '/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/X.sdk/usr/lib/libc.tbd',
            '/nonexistent/file.zig',
        ])
        self.assertEqual(inputs.discover_external(), 1)
        self.assertEqual(inputs.external, {self.dep})
        grown = inputs.snapshot()
        self.assertNotEqual(before, grown)
        # Discovering again adds nothing; the digest is stable.
        self.assertEqual(inputs.discover_external(), 0)
        self.assertEqual(inputs.snapshot(), grown)
        # An edit to the dependency is a change like any other.
        self.dep.write_text('pub const x = 2;\n')
        self.assertNotEqual(inputs.snapshot(), grown)

    def test_a_manifest_reused_from_the_cache_still_counts(self):
        # A build that hits the cache does not rewrite its manifest: age must not matter.
        inputs = Inputs(self.project)
        self.write_manifest('old', [str(self.dep)])
        past = time.time() - 3600
        os.utime(self.project / '.zig-cache' / 'h' / 'old', (past, past))
        self.assertEqual(inputs.discover_external(), 1)

    def test_relative_records_do_not_yield_fake_absolute_paths(self):
        # Relative records carry a prefix index (1..n); only index 0 marks an absolute path. A
        # hash byte >= 0x80 right before the index must not matter either.
        data = (b'\x10\x02' + b'src/ui/core/node.zig' + b'\x00' + b'\x7f\x01' + b'lib/x/y.zig' + b'\x00' +
                b'\xee\x00' + b'/abs/one.zig' + b'\x00')
        self.assertEqual(Inputs.manifest_paths(data), ['/abs/one.zig'])

    def test_a_relative_record_with_non_ascii_names_is_not_cut_into_a_fake_absolute_path(self):
        data = b'\x10\x03' + '项目/src/x.zig'.encode() + b'\x00'
        self.assertEqual(Inputs.manifest_paths(data), [])

    def test_relative_never_raises_for_an_input_outside_the_root(self):
        inputs = Inputs(self.project)
        self.assertTrue(inputs.relative(self.dep).endswith('lib.zig'))

    def test_windows_drive_paths_are_read(self):
        data = b'\x02\x00' + b'C:\\work\\dep\\lib.zig' + b'\x00' + b'\x03\x00' + b'D:/other/x.zig' + b'\x00'
        self.assertEqual(Inputs.manifest_paths(data), ['C:\\work\\dep\\lib.zig', 'D:/other/x.zig'])

    def test_no_cache_directory_discovers_nothing(self):
        inputs = Inputs(self.project)
        (self.project / '.zig-cache' / 'h').rmdir()
        self.assertEqual(inputs.discover_external(), 0)


if __name__ == '__main__':
    unittest.main()
