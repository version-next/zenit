#!/usr/bin/env python3
"""Lint: no module-level variable may hold a `*Node`.

Retained UI holds `*Node` in struct fields all the time, legitimately: a component's state lives
and dies with its tree. A module-level `var` (or `threadlocal var`) does not: it outlives every
tree, every unmount and every Cx, so a node pointer kept there dangles after `freeNode` (deferred
destruction makes it work in tests and fail later). Such state must hold a generation-checked
`NodeHandle` and resolve it through the Cx's registry.

The check is referential, not inferential: a top-level `var` whose declared type names `Node`
through a pointer (`*Node`, `?*Node`, `[]*Node`, `[N]*Node`, containers of them) is reported,
unless the type is a function pointer (`*const fn (n: *Node) ...`, a hook, holds no node) or the
declaration is allowed below with a reason. Comments and string literals are removed before
scanning, so neither hides nor fakes a declaration. Test files are exempt.

Usage: scripts/check_node_globals.py [--self-test] [root]
"""
import re
import sys
from pathlib import Path

# path suffix -> variable name -> reason
ALLOWED = {
    'src/ui/core/layout_engine.zig': {
        'g_layout_observer_queue': 'filled and drained within one layoutNode pass; never read across frames',
    },
    'src/ui/anchor_transition.zig': {
        'added': 'LateChild test repro rig: set and cleared within one test of this file',
    },
    'src/ui/components/scroll_area/mod.zig': {
        'target': 'HookMoveProbe test probe: set and cleared within one test of this file',
    },
}

VAR_DECL = re.compile(r'(?:\bpub\s+)?(?:\bthreadlocal\s+)?\bvar\s+([A-Za-z_][A-Za-z0-9_]*)\s*:')
# `*Node`, `*const Node`, `*volatile Node`, `*core.Node`, `*@import(...).Node`: unqualified or
# through a UI module alias. Other packages' `Node` types (`*ast.Node`, `std.zig.Ast.Node`) are not
# UI nodes.
UI_IMPORT = r'@import\s*\(\s*"(?:[^"]*/)?(?:core|ui|node|zenit|ui_core)(?:\.zig)?"\s*\)'
UI_QUALIFIERS = r'(?:core|ui|zenit|node|node_mod|core_mod|ui_core|' + UI_IMPORT + r')'
NODE_TYPE = r'(?:(?:' + UI_QUALIFIERS + r')\s*\.\s*)*Node\b(?!\s*\.)'
NODE_POINTER = re.compile(r'\*\s*(?:(?:const|volatile|allowzero)\s+)*' + NODE_TYPE)
# `const N = core.Node;` / `const N = @import("../core.zig").Node;`: another name for the UI Node.
NODE_TYPE_ALIAS = re.compile(r'\bconst\s+([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(' + NODE_TYPE + r')\s*;')
POINTER_ALIAS = re.compile(r'\bconst\s+([A-Za-z_][A-Za-z0-9_]*)\s*=\s*([^;]*);')
FN_TYPE = re.compile(r'\bfn\s*\(')
CONTAINER_KEYWORD = re.compile(r'\b(struct|union|enum|opaque)\s*(\([^()]*\))?\s*$')


def strip(source):
    """Remove comments and string/char literals, keeping newlines (line numbers stay right)."""
    out = []
    i, n = 0, len(source)
    while i < n:
        c = source[i]
        if c == '/' and source.startswith('//', i):
            j = source.find('\n', i)
            i = n if j < 0 else j
            continue
        if c == '\\' and source.startswith('\\\\', i):  # multiline string line
            j = source.find('\n', i)
            i = n if j < 0 else j
            continue
        if c in '"\'':
            quote = c
            # An @import path is kept: it tells a UI module from another package's `Node`.
            if quote == '"' and re.search(r'@import\s*\(\s*$', ''.join(out[-24:])):
                j = source.find('"', i + 1)
                if j > 0 and '\n' not in source[i:j]:
                    out.append(source[i:j + 1])
                    i = j + 1
                    continue
            out.append(' ')
            i += 1
            while i < n and source[i] != quote and source[i] != '\n':
                if source[i] == '\\':
                    i += 1
                i += 1
            i += 1
            continue
        out.append(c)
        i += 1
    return ''.join(out)


def declaration_type(text, start):
    """The declared type of the `var` whose `:` ends at `start`, up to `=` or `;` at depth 0."""
    depth = 0
    i = start
    while i < len(text):
        c = text[i]
        if c in '([{':
            depth += 1
        elif c in ')]}':
            depth -= 1
        elif depth == 0 and c in '=;':
            break
        i += 1
    return text[start:i]


def without_fn_types(type_text):
    """Drop function-pointer types: `*const fn (...) R` names nodes in parameters only."""
    while True:
        m = FN_TYPE.search(type_text)
        if not m:
            return type_text
        depth, i = 0, m.end() - 1
        while i < len(type_text):
            if type_text[i] == '(':
                depth += 1
            elif type_text[i] == ')':
                depth -= 1
                if depth == 0:
                    break
            i += 1
        # Also drop the return type token run (up to a separator at depth 0).
        j = i + 1
        while j < len(type_text) and type_text[j] not in ',;=)}]':
            j += 1
        type_text = type_text[:m.start()] + type_text[j:]


def container_scopes(text):
    """For each `{` in `text`, whether its body is container scope (file top level counts as
    one): struct/union/enum/opaque bodies are, function bodies and plain blocks are not."""
    kinds = {}
    for i, c in enumerate(text):
        if c != '{':
            continue
        head = text[max(0, i - 200):i]
        kinds[i] = bool(CONTAINER_KEYWORD.search(head.rstrip()))
    return kinds


def is_container_scope(text, pos, kinds):
    """Whether `pos` lies directly in container scope (no enclosing function or block)."""
    stack = []
    for i in range(pos):
        c = text[i]
        if c == '{':
            stack.append(kinds.get(i, False))
        elif c == '}' and stack:
            stack.pop()
    return all(stack)


def node_pointer_aliases(text):
    """Names declared in this file as a pointer to a UI Node (`const Ptr = ?*Node;`)."""
    names = set()
    for m in POINTER_ALIAS.finditer(text):
        if '{' in m.group(2):
            continue  # a struct/union/enum declaration, not a pointer type alias
        value = without_fn_types(m.group(2))
        if NODE_POINTER.search(value):
            names.add(m.group(1))
    return names


def node_type_aliases(text):
    return {m.group(1) for m in NODE_TYPE_ALIAS.finditer(text) if m.group(1) != 'Node'}


def findings(path_label, source):
    text = strip(source)
    kinds = container_scopes(text)
    aliases = node_pointer_aliases(text)
    # Pointers to another name of the Node type count like `*Node`.
    for name in node_type_aliases(text):
        aliases.add('*' + name)
    pointer_names = sorted(a for a in aliases if not a.startswith('*'))
    type_names = sorted(a[1:] for a in aliases if a.startswith('*'))
    parts = []
    if pointer_names:
        parts.append(r'\b(?:' + '|'.join(map(re.escape, pointer_names)) + r')\b')
    if type_names:
        parts.append(r'\*\s*(?:(?:const|volatile|allowzero)\s+)*(?:' + '|'.join(map(re.escape, type_names)) + r')\b(?!\s*\.)')
    alias_pattern = re.compile('|'.join(parts)) if parts else None
    out = []
    for m in VAR_DECL.finditer(text):
        name = m.group(1)
        if not is_container_scope(text, m.start(), kinds):
            continue  # a function's local, not a module-level holder
        type_text = without_fn_types(declaration_type(text, m.end()))
        if not NODE_POINTER.search(type_text) and not (alias_pattern and alias_pattern.search(type_text)):
            continue
        allowed = next((v for suffix, v in ALLOWED.items() if path_label.endswith(suffix)), {})
        if name in allowed:
            continue
        line = text.count('\n', 0, m.start()) + 1
        out.append((path_label, line, name))
    return out


def is_test_file(path):
    return path.name.endswith('_tests.zig') or path.name in ('tests.zig', 'tests_root.zig') or path.name.endswith('_test.zig')


def scan(root):
    results = []
    for path in sorted((root / 'src').rglob('*.zig')):
        if is_test_file(path):
            continue
        label = path.relative_to(root).as_posix()
        results.extend(findings(label, path.read_text(encoding='utf-8', errors='replace')))
    return results


def self_test():
    cases = [
        ('pub var g: ?*Node = null;', ['g']),
        ('threadlocal var t: []*core.Node = &.{};', ['t']),
        ('var arr: [4]*const Node = undefined;', ['arr']),
        # A qualified type through @import (strings are stripped to blanks first).
        ('pub var imp: ?*@import("core.zig").Node = null;', ['imp']),
        ('var spaced: ?* ui . Node = null;', ['spaced']),
        ('var multi: struct {\n    a: u32,\n    owner: ?*Node,\n} = .{};', ['multi']),
        # Hooks name nodes in parameters only.
        ('pub var hook: ?*const fn (node: *Node) void = null;', []),
        ('pub var hook2: ?*const fn (a: *Node, b: *Node) bool = null;', []),
        # A hook returning a node pointer still holds no node.
        ('pub var finder: ?*const fn (key: u64) ?*Node = null;', []),
        # Comments and strings neither hide nor fake.
        ('// var fake: ?*Node = null;\nvar real: u32 = 0;', []),
        ('const s = "var fake: ?*Node = null;";\nvar ok: u8 = 1;', []),
        ('var hidden: ?*Node = null; // var other: u8', ['hidden']),
        # Handles, values and fields inside functions are not module-level node pointers.
        ('var handle: ?NodeHandle = null;', []),
        ('var count: usize = 0;', []),
        ('fn f() void {\n    var local: ?*Node = null;\n    _ = &local;\n}', []),
        # Container scope at any indentation: a struct's static var is a global too.
        ('const S = struct {\n    var cached: ?*Node = null;\n};', ['cached']),
        ('const U = union(enum) {\n    a: u8,\n    pub var shared: ?*Node = null;\n};', ['shared']),
        ('    var indented_top: ?*Node = null;', ['indented_top']),
        # A function's local at column 0 (bad formatting) is still a local.
        ('fn g() void {\nvar local0: ?*Node = null;\n_ = &local0;\n}', []),
        # Methods inside a struct: their locals are locals.
        ('const T = struct {\n    fn m() void {\n        var x: ?*Node = null;\n        _ = &x;\n    }\n};', []),
        ('var vol: *volatile Node = undefined;', ['vol']),
        # Pointer aliases resolve within the file.
        ('const NodeRef = ?*Node;\nvar via_alias: NodeRef = null;', ['via_alias']),
        # Another package's Node is not a UI node.
        ('var tree: ?*ast.Node = null;', []),
        ('var zig_ast: ?*std.zig.Ast.Node = null;', []),
        # @import paths decide: another package's Node is not a UI node; a UI module's is.
        ('var other_pkg: ?*@import("ast.zig").Node = null;', []),
        ('var ui_mod: ?*@import("../core.zig").Node = null;', ['ui_mod']),
        # Another name for the UI Node type.
        ('const N = core.Node;\nvar via_type_alias: ?*N = null;', ['via_type_alias']),
        ('const N2 = @import("core.zig").Node;\nvar list: []*N2 = &.{};', ['list']),
        ('const Other = @import("ast.zig").Node;\nvar not_ui: ?*Other = null;', []),
        # A struct that holds nodes is not a pointer alias to one.
        ('const Watch = struct {\n    node: *Node,\n    previous: ?*Watch,\n};\nvar head: ?*Watch = null;', []),
        # Allowlist entry is honoured only in its own file.
        ('var g_layout_observer_queue: [64]*Node = undefined;', ['g_layout_observer_queue']),
    ]
    failures = 0
    for source, want in cases:
        got = [name for (_, _, name) in findings('fixture.zig', source)]
        if got != want:
            failures += 1
            print(f'self-test FAIL: {source!r}: want {want}, got {got}')
    allowed = findings('src/ui/core/layout_engine.zig', 'var g_layout_observer_queue: [64]*Node = undefined;')
    if allowed:
        failures += 1
        print(f'self-test FAIL: allowlisted declaration reported: {allowed}')
    # Line numbers survive stripping.
    located = findings('fixture.zig', '// c\n"s"\nvar late: ?*Node = null;')
    if located != [('fixture.zig', 3, 'late')]:
        failures += 1
        print(f'self-test FAIL: line number: {located}')
    if failures:
        return 1
    print(f'check_node_globals self-test: {len(cases) + 2} cases pass')
    return 0


def main(argv):
    if '--self-test' in argv:
        return self_test()
    if self_test() != 0:
        return 1
    rest = [a for a in argv if not a.startswith('--')]
    root = Path(rest[0]) if rest else Path(__file__).resolve().parent.parent
    results = scan(root)
    for label, line, name in results:
        print(f'{label}:{line}: module-level `{name}` holds a *Node; keep a NodeHandle instead (or allow it with a reason in scripts/check_node_globals.py)')
    if results:
        return 1
    print('check_node_globals: no module-level *Node holders')
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
