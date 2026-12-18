#!/usr/bin/env python3
"""Fail when a packaged Zig file imports a repository file the package leaves out.

build.zig.zon's `paths` is an include-only allowlist, so adding a new helper
file next to packaged sources does not ship it. The package then builds in
this checkout and breaks for consumers of the tarball. This check expands the
allowlist over the tracked files and follows every relative `@import("*.zig")`
of every packaged Zig file.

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
if missing:
    print('\n'.join(missing))
    print(f'{len(missing)} packaged import(s) point outside the package; add them to build.zig.zon .paths')
    sys.exit(1)
print(f'package imports: {len(package)} packaged files, every relative .zig import is packaged')
