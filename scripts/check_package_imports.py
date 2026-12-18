#!/usr/bin/env python3
"""Fail when a packaged file depends on a repository file the package leaves out.

build.zig.zon's `paths` is an include-only allowlist, so adding a new helper
file next to packaged sources does not ship it. The package then builds in
this checkout and breaks for consumers of the tarball. This check expands the
allowlist over the tracked files and follows every relative `@import("*.zig")`
of every packaged Zig file, and every repository file a packaged shell script
sources or runs (`source f`, `. f`, `bash f`, `sh f`, `python3 f` in command
position; a path only named inside a string or pattern is not a dependency).
Script paths resolve against the repository root, where the scripts run, or
the script's own directory.

usage: check_package_imports.py [repo-root]
"""
import pathlib, posixpath, re, subprocess, sys

root = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else '.').resolve()
zon = (root / 'build.zig.zon').read_text()
block = re.search(r'\.paths\s*=\s*\.\{(.*?)\n\s*\},', zon, re.S)
if not block:
    sys.exit('build.zig.zon: no .paths allowlist found')
entries = [e.rstrip('/') for e in re.findall(r'"([^"]*)"', re.sub(r'//[^\n]*', '', block.group(1)))]
if '' in entries:
    sys.exit(0)  # the whole tree ships

tracked = set(subprocess.run(['git', '-C', str(root), 'ls-files', '-z'], check=True,
                             capture_output=True).stdout.decode().split('\0')) - {''}


def packaged(path):
    return any(path == e or path.startswith(e + '/') for e in entries)


package = {p for p in tracked if packaged(p)}
IMPORT = re.compile(r'@import\(\s*"([^"]+\.zig)"\s*\)')
missing = []
for src in sorted(p for p in package if p.endswith('.zig')):
    text = (root / src).read_text(errors='replace')
    for target in sorted(set(IMPORT.findall(text))):
        resolved = posixpath.normpath(posixpath.join(posixpath.dirname(src), target))
        if resolved in tracked and resolved not in package:
            missing.append(f'{src}: imports {resolved}, which build.zig.zon does not package')
# Command position: line start or after a shell operator / opening keyword, so `require 'bash
# scripts/x\.sh'` (a pattern) is not read as running the file.
RUNS = re.compile(r'(?m)(?:^|[;&|({]|\$\(|\b(?:then|do|else|if|while|until)\b|!)[ \t]*'
                  r'(?:source|\.|bash|sh|python3)[ \t]+["\']?(?:\$\{?\w+\}?/)?([\w./-]+)')
for src in sorted(p for p in package if p.endswith('.sh')):
    text = (root / src).read_text(errors='replace')
    for target in sorted(set(RUNS.findall(text))):
        for resolved in (posixpath.normpath(target),
                         posixpath.normpath(posixpath.join(posixpath.dirname(src), target))):
            if resolved in tracked:
                if resolved not in package:
                    missing.append(f'{src}: runs {resolved}, which build.zig.zon does not package')
                break
if missing:
    print('\n'.join(missing))
    print(f'{len(missing)} packaged dependenc(ies) point outside the package; add them to build.zig.zon .paths')
    sys.exit(1)
print(f'package imports: {len(package)} packaged files, every relative .zig import and script dependency is packaged')
