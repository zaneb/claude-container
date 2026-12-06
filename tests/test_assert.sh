#!/bin/bash
# Self-test for tests/lib/assert.sh.

# shellcheck source=tests/lib/assert.sh
. "$(dirname "${0}")/lib/assert.sh"

assert_eq "a" "a" "assert_eq matches equal strings"
assert_contains "hello world" "lo wo" "assert_contains finds a substring"
assert_not_contains "hello" "xyz" "assert_not_contains rejects a missing substring"
assert_success "assert_success passes on exit 0" true
assert_failure "assert_failure passes on non-zero exit" false

if command -v podman >/dev/null; then
    assert_failure "tests/run.sh blocks real podman" podman --version
fi

test_summary
