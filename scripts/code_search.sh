# Code search for gate scripts. Source it; do not run it.
#
# Gates run on machines that have git but not necessarily ripgrep (the GitHub macOS runner has
# none), and a missing tool must fail a gate, not make it pass. `code_search` is `git grep -E`
# over tracked and untracked-but-not-ignored files, the set ripgrep searches. Patterns are POSIX
# ERE: write [[:space:]] for \s, [[:alnum:]_] for \w, and spell word boundaries out, e.g.
# (^|[^[:alnum:]_])name([^[:alnum:]_]|$). Paths go after `--` as git pathspecs: 'src/*.zig'
# matches at any depth, ':!src/*_generated.zig' excludes.
#
# Exit status: 0 matches, 1 no match. Any other git failure (not a work tree, a bad pattern)
# exits the calling shell with status 2, so the gate fails whether the call sits in a condition,
# a pipeline or a command substitution.
code_search() {
  local rc=0
  git grep --untracked -I -E "$@" || rc=$?
  if (( rc > 1 )); then
    echo "code_search: git grep failed with status $rc: $*" >&2
    exit 2
  fi
  return "$rc"
}
