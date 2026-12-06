#!/bin/bash
# Run every tests/test_*.sh file. These tests do not need podman.
#
# Safety net: podman, buildah and skopeo are replaced by stubs that fail, so
# no test can pull, build or run a container by accident. Tests that need a
# fake podman put their own stub earlier in PATH.

set -u

tests_dir="$(cd "$(dirname "${0}")" && pwd)"
guard_bin="$(mktemp -d)"
trap 'rm -rf "${guard_bin}"' EXIT
for tool in podman buildah skopeo; do
    printf '#!/bin/sh\necho "tests: refusing to run real %s $*" >&2\nexit 99\n' "${tool}" \
        >"${guard_bin}/${tool}"
    chmod +x "${guard_bin}/${tool}"
done
export PATH="${guard_bin}:${PATH}"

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
