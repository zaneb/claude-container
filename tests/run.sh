#!/bin/bash
# Run every tests/test_*.sh file. These tests do not need podman.

set -u

tests_dir="$(cd "$(dirname "${0}")" && pwd)"
failed=()

for t in "${tests_dir}"/test_*.sh; do
    [ -e "${t}" ] || continue
    printf '%s\n' "$(basename "${t}")"
    if ! bash "${t}"; then
        failed+=("$(basename "${t}")")
    fi
done

if [ ${#failed[@]} -gt 0 ]; then
    printf 'FAILED: %s\n' "${failed[*]}" >&2
    exit 1
fi
printf 'All test files passed\n'
