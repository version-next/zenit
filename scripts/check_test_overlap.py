#!/usr/bin/env python3
"""Fail when a test-headless test runs twice in the same configuration.

build.zig hands this script every test binary that test-headless runs directly,
one argument per binary: `<config>|<label>|<root>|<path>`. `<config>` names the
build configuration (optimize mode and target, or a declared option variant
such as the formal environment); `<root>` is the binary's root source file.
Two binaries of one configuration that both contain a test run that test twice
for no extra coverage: the suite is slower and its count overstates what it
checks. Binaries of different configurations may share tests; that is what a
configuration variant is for.

A test is identified by its source file and its name within that file. Zig
names a test `<module path>.test.<name>` (or `<module path>.test_<n>` for an
unnamed block), where the module path is the file's path relative to the
binary's root directory, dotted: so `mod.test_0` of src/i18n/mod.zig and of
src/trace/mod.zig are different tests, and `signal.test.x` of a root in
src/ui/reactive/ is `reactive.signal.test.x` of a root in src/ui/.

With `--manifest=<file>` it also writes every test the binaries hold, one per
line as `<config>\t<source file>\t<name in file>\t<binary label>`, sorted: the
exact list of what the suite runs, to compare between revisions.

The test lists are read without running any test: each binary is started with
`--listen=-` (the build runner's protocol, std/zig/Client.zig and Server.zig),
asked for its test metadata, then told to exit.
"""
import os
import re
import struct
import subprocess
import sys
from collections import defaultdict

# std.zig.Client.Message.Tag / std.zig.Server.Message.Tag (Zig 0.17).
CLIENT_EXIT = 0
CLIENT_QUERY_TEST_METADATA = 4
SERVER_TEST_METADATA = 3


def read_exact(stream, n):
    data = b""
    while len(data) < n:
        chunk = stream.read(n - len(data))
        if not chunk:
            raise EOFError(f"test binary closed its output after {len(data)} of {n} bytes")
        data += chunk
    return data


def parse_test_metadata(body):
    """Test names from a test_metadata message body (std.zig.Server.Message.TestMetadata)."""
    string_bytes_len, tests_len = struct.unpack_from("<II", body, 0)
    names_at = 8
    strings_at = names_at + 8 * tests_len  # names[] then expected_panic_msgs[], u32 each
    strings = body[strings_at:strings_at + string_bytes_len]
    if len(strings) != string_bytes_len:
        raise ValueError("truncated test metadata")
    names = []
    for offset in struct.unpack_from(f"<{tests_len}I", body, names_at):
        end = strings.index(b"\0", offset)
        names.append(strings[offset:end].decode())
    return names


def list_tests(path, timeout=60):
    proc = subprocess.Popen([path, "--listen=-"], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE)
    try:
        proc.stdin.write(struct.pack("<II", CLIENT_QUERY_TEST_METADATA, 0))
        proc.stdin.flush()
        while True:
            tag, length = struct.unpack("<II", read_exact(proc.stdout, 8))
            body = read_exact(proc.stdout, length)
            if tag == SERVER_TEST_METADATA:
                break
        proc.stdin.write(struct.pack("<II", CLIENT_EXIT, 0))
        proc.stdin.flush()
        proc.wait(timeout=timeout)
        return parse_test_metadata(body)
    finally:
        if proc.poll() is None:
            proc.kill()
            proc.wait()


TEST_SEPARATOR = re.compile(r"\.test(?:\.|_\d+$)")


def test_identity(root, name):
    """(source file, name within it) of test `name` in a binary rooted at `root`."""
    match = TEST_SEPARATOR.search(name)
    if match is None:
        return (root, name)
    module_path = name[:match.start()].split(".")
    source = os.path.normpath(os.path.join(os.path.dirname(root), *module_path) + ".zig")
    return (source, name[match.start() + 1:])


def parse_binary_arg(arg):
    parts = arg.split("|", 3)
    if len(parts) != 4 or not all(parts):
        raise ValueError(f"expected <config>|<label>|<root>|<path>, got {arg!r}")
    return tuple(parts)


def duplicates(binaries):
    """binaries: [(config, label, root, names)] -> {config: {test: [labels]}} for tests in 2+ binaries.

    A test is shown as `<source file>: <name in file>`."""
    seen = defaultdict(lambda: defaultdict(list))
    for config, label, root, names in binaries:
        for source, name in {test_identity(root, n) for n in names}:
            seen[config][f"{source}: {name}"].append(label)
    return {
        config: {name: sorted(labels) for name, labels in tests.items() if len(labels) > 1}
        for config, tests in seen.items()
        if any(len(labels) > 1 for labels in tests.values())
    }


def manifest_lines(binaries):
    lines = set()
    for config, label, root, names in binaries:
        for name in names:
            source, in_file = test_identity(root, name)
            lines.add(f"{config}\t{source}\t{in_file}\t{label}")
    return sorted(lines)


def main(argv):
    manifest = None
    if argv and argv[0].startswith("--manifest="):
        manifest = argv[0][len("--manifest="):]
        argv = argv[1:]
    if not argv:
        print("usage: check_test_overlap.py [--manifest=<file>] <config>|<label>|<root>|<path>...", file=sys.stderr)
        return 2
    binaries = []
    for arg in argv:
        config, label, root, path = parse_binary_arg(arg)
        binaries.append((config, label, root, list_tests(path)))
    found = duplicates(binaries)
    total = sum(len(names) for *_, names in binaries)
    if manifest is not None:
        with open(manifest, "w") as out:
            out.writelines(line + "\n" for line in manifest_lines(binaries))
    if not found:
        print(f"test overlap: {len(binaries)} test binaries, {total} tests, none run twice in one configuration")
        return 0
    count = sum(len(tests) for tests in found.values())
    print(f"test overlap: {count} tests run in more than one binary of the same configuration:", file=sys.stderr)
    for config, tests in sorted(found.items()):
        by_binaries = defaultdict(list)
        for name, labels in tests.items():
            by_binaries[tuple(labels)].append(name)
        for labels, names in sorted(by_binaries.items(), key=lambda kv: -len(kv[1])):
            print(f"  [{config}] {len(names)} tests in {' + '.join(labels)}, e.g.:", file=sys.stderr)
            for name in sorted(names)[:5]:
                print(f"      {name}", file=sys.stderr)
    print("Run each test once per configuration: give test-headless one binary that reaches it, "
          "build the others for their own steps only (compile, not run), or declare the variant "
          "as its own configuration in build.zig (headlessTestConfig).", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
