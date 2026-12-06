#!/bin/bash
# F4-T: build-claude.sh must exit on an invalid argument instead of looping
# forever in the argument-parsing while loop.

# shellcheck source=tests/lib/assert.sh
. "$(dirname "${0}")/lib/assert.sh"

repo="$(cd "$(dirname "${0}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "${tmp}"' EXIT

# Stub buildah: record each invocation and do nothing. Every case runs under
# timeout, so an argument-parsing loop cannot hang the test.
stub_bin="${tmp}/bin"
buildah_log="${tmp}/buildah.log"
mkdir "${stub_bin}"

cat >"${stub_bin}/buildah" <<EOF
#!/bin/bash
printf '%s\n' "\$*" >>'${buildah_log}'
EOF
chmod +x "${stub_bin}/buildah"

run_build() {
    # run_build <stdout-file> <stderr-file> [args...]
    local out="$1" err="$2"
    shift 2
    PATH="${stub_bin}:${PATH}" timeout 5 bash "${repo}/build-claude.sh" "$@" >"${out}" 2>"${err}"
}

# Case 1: an invalid argument must be rejected, not looped over.
run_build "${tmp}/c1.out" "${tmp}/c1.err" --bogus
status=$?

assert_eq "2" "${status}" "invalid arg exits 2, not 124/timeout (exit ${status})"
stderr="$(cat "${tmp}/c1.err")"
assert_contains "${stderr}" "Invalid arg" "stderr reports the invalid argument"
assert_contains "${stderr}" "--bogus" "stderr names the offending argument"
assert_contains "${stderr}" "Usage:" "stderr prints a usage line"

called=0
[ -e "${buildah_log}" ] && called=1
assert_eq "0" "${called}" "buildah is not called for an invalid arg"

# Case 2: valid arguments reach buildah unchanged in meaning.
rm -f "${buildah_log}"
run_build "${tmp}/c2.out" "${tmp}/c2.err" --rebuild --version stable
status=$?

assert_eq "0" "${status}" "--rebuild --version stable exits 0 (exit ${status})"
log="$(cat "${buildah_log}" 2>/dev/null)"
assert_contains "${log}" "--no-cache" "--rebuild maps to --no-cache"
assert_contains "${log}" "VERSION=stable" "--version stable becomes a build arg"
assert_contains "${log}" "-t claude:latest" "the image is tagged claude:latest"

# Case 3: no arguments still builds with the defaults.
rm -f "${buildah_log}"
run_build "${tmp}/c3.out" "${tmp}/c3.err"
status=$?

assert_eq "0" "${status}" "no arguments exits 0 (exit ${status})"
count="$(wc -l <"${buildah_log}")"
assert_eq "1" "${count}" "buildah is called exactly once"

# Case 4: --version with no value must explain itself, not exit silently.
rm -f "${buildah_log}"
run_build "${tmp}/c4.out" "${tmp}/c4.err" --version
status=$?

assert_eq "2" "${status}" "--version without a value exits 2 (exit ${status})"
stderr="$(cat "${tmp}/c4.err")"
assert_contains "${stderr}" "Missing value for --version" "stderr explains the missing value"
assert_contains "${stderr}" "Usage:" "stderr prints a usage line"
called=0
[ -e "${buildah_log}" ] && called=1
assert_eq "0" "${called}" "buildah is not called when --version has no value"

test_summary
