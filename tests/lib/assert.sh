# shellcheck shell=bash
# Minimal assertion helpers for plain-bash tests. Source this from a test
# file, call the assert_* functions, and finish with test_summary.

_pass=0
_fail=0

_ok() {
    _pass=$((_pass + 1))
    printf '  ok   %s\n' "$1"
}

_not_ok() {
    _fail=$((_fail + 1))
    printf '  FAIL %s\n' "$1"
    shift
    if [ $# -gt 0 ]; then
        printf '       %s\n' "$@"
    fi
}

# assert_eq <expected> <actual> <description>
assert_eq() {
    if [ "$1" = "$2" ]; then
        _ok "$3"
    else
        _not_ok "$3" "expected: $1" "actual:   $2"
    fi
}

# assert_contains <haystack> <needle> <description>
assert_contains() {
    case "$1" in
    *"$2"*) _ok "$3" ;;
    *) _not_ok "$3" "missing: $2" ;;
    esac
}

# assert_not_contains <haystack> <needle> <description>
assert_not_contains() {
    case "$1" in
    *"$2"*) _not_ok "$3" "unexpected: $2" ;;
    *) _ok "$3" ;;
    esac
}

# assert_success <description> <command> [args...]
assert_success() {
    local desc="$1"
    shift
    if "$@" >/dev/null 2>&1; then
        _ok "$desc"
    else
        _not_ok "$desc" "command failed: $*"
    fi
}

# assert_failure <description> <command> [args...]
assert_failure() {
    local desc="$1"
    shift
    if "$@" >/dev/null 2>&1; then
        _not_ok "$desc" "command unexpectedly succeeded: $*"
    else
        _ok "$desc"
    fi
}

# test_summary: print totals and exit non-zero if anything failed.
test_summary() {
    printf '  %d passed, %d failed\n' "${_pass}" "${_fail}"
    [ "${_fail}" -eq 0 ]
}
