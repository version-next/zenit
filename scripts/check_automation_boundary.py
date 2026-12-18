#!/usr/bin/env python3
"""Fail when a ZENIT_* process-environment read bypasses the automation boundary.

Formal Release Apps must not be reconfigurable through their environment
(see native/automation_environment.h and src/environment.zig). Zig code reads
through @import("zenit_environment"); native bridges through
zenitAutomationEnvironment / zenitAutomationEnvironmentA / W. Native test
programs and the boundary implementations themselves are exempt.
"""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent

ZIG_RAW = re.compile(r'\bstd\.(?:c|posix)\.getenv\s*\(')
NATIVE_RAW = re.compile(r'(?<![A-Za-z0-9_])(?:getenv|GetEnvironmentVariable[AW]?)\s*\(\s*L?"ZENIT_')
NATIVE_INDIRECT = re.compile(r'(?<![A-Za-z0-9_])GetEnvironmentVariable[AW]?\s*\(\s*name\b')

ZIG_EXEMPT = {'src/environment.zig'}
NATIVE_EXEMPT = {'native/automation_environment.h'}
NATIVE_SUFFIXES = ('.c', '.cpp', '.h', '.m', '.mm', '.inc')


def native_exempt(rel):
    return rel in NATIVE_EXEMPT or '/tests/' in rel or re.search(r'_tests?\.(?:c|cpp|m)$', rel) is not None


def scan_text(rel, text):
    """Return violation descriptions for one file's text."""
    found = []
    if rel.endswith('.zig'):
        if rel not in ZIG_EXEMPT:
            for match in ZIG_RAW.finditer(text):
                found.append(f'{rel}:{text.count(chr(10), 0, match.start()) + 1}: raw std getenv; use @import("zenit_environment")')
    elif rel.endswith(NATIVE_SUFFIXES) and not native_exempt(rel):
        for pattern in (NATIVE_RAW, NATIVE_INDIRECT):
            for match in pattern.finditer(text):
                found.append(f'{rel}:{text.count(chr(10), 0, match.start()) + 1}: raw environment read; use zenitAutomationEnvironment')
    return found


def scan(root=ROOT):
    found = []
    for base in ('src', 'native'):
        for path in sorted((root / base).rglob('*')):
            if path.is_file():
                rel = path.relative_to(root).as_posix()
                if rel.endswith('.zig') or rel.endswith(NATIVE_SUFFIXES):
                    found += scan_text(rel, path.read_text(errors='replace'))
    return found


def self_test():
    planted = {
        'src/x.zig': 'const v = std.c.getenv("ZENIT_X");',
        'src/y.zig': 'const v = std.posix.getenv("ZENIT_Y");',
        'native/macos/x.m': 'const char *v = getenv("ZENIT_X");',
        'native/windows/x.cpp': 'GetEnvironmentVariableW(L"ZENIT_X", NULL, 0);',
        'native/windows/y.c': 'GetEnvironmentVariableA("ZENIT_Y", b, 2);',
        'native/windows/z.cpp': 'return GetEnvironmentVariableA(name, flag, 2);',
    }
    clean = {
        'src/environment.zig': 'return std.c.getenv(name);',
        'src/ok.zig': '@import("zenit_environment").getRaw("ZENIT_X")',
        'native/macos/ok.m': 'zenitAutomationEnvironment("ZENIT_X"); getenv("HOME");',
        'native/windows/ok.c': 'zenitAutomationEnvironmentW(L"ZENIT_X", NULL, 0); GetEnvironmentVariableW(L"LOCALAPPDATA", d, 9);',
        'native/macos/tests/t.m': 'getenv("ZENIT_X");',
        'native/windows/d3d12_resources_tests.cpp': 'getenv("ZENIT_X");',
        'native/automation_environment.h': 'GetEnvironmentVariableA((name), (buffer), (size))',
    }
    missed = [rel for rel, text in planted.items() if not scan_text(rel, text)]
    false_hits = [rel for rel, text in clean.items() if scan_text(rel, text)]
    if missed or false_hits:
        print(f'automation boundary self-test failed: missed={missed} false={false_hits}', file=sys.stderr)
        return 1
    return 0


def main():
    if self_test():
        return 1
    found = scan()
    if found:
        print('ZENIT_* environment reads bypass the automation boundary:', file=sys.stderr)
        for line in found:
            print('  ' + line, file=sys.stderr)
        return 1
    print('automation boundary: no raw ZENIT_* environment reads')
    return 0


if __name__ == '__main__':
    sys.exit(main())
