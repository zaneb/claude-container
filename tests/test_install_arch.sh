#!/bin/bash
# F3-T: install.sh must report an unsupported architecture instead of dying
# on the never-set ARCH variable ("ARCH: unbound variable" under set -u).

# shellcheck source=tests/lib/assert.sh
. "$(dirname "${0}")/lib/assert.sh"

repo="$(cd "$(dirname "${0}")/.." && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "${tmp}"' EXIT

# Stubs: no network (curl logs every call), a GPG key that reports the
# expected fingerprint, and an unsupported architecture.
stub_bin="${tmp}/bin"
home="${tmp}/home"
curl_log="${tmp}/curl.log"
mkdir "${stub_bin}" "${home}"

cat >"${stub_bin}/curl" <<EOF
#!/bin/bash
printf '%s\n' "\$*" >>'${curl_log}'
EOF

cat >"${stub_bin}/gpg" <<'EOF'
#!/bin/bash
for arg in "$@"; do
    if [ "${arg}" = "--fingerprint" ]; then
        printf 'fpr:::::::::31DDDE24DDFAB679F42D7BD2BAA929FF1A7ECACE:\n'
        exit 0
    fi
done
exit 0
EOF

cat >"${stub_bin}/uname" <<'EOF'
#!/bin/bash
if [ "${1:-}" = "-m" ]; then
    printf 'riscv64\n'
    exit 0
fi
exec /usr/bin/uname "$@"
EOF

chmod +x "${stub_bin}/curl" "${stub_bin}/gpg" "${stub_bin}/uname"

out="${tmp}/out"
err="${tmp}/err"
PATH="${stub_bin}:${PATH}" HOME="${home}" bash "${repo}/install.sh" latest >"${out}" 2>"${err}"
status=$?

nonzero=0
[ "${status}" -ne 0 ] && nonzero=1
assert_eq "1" "${nonzero}" "install.sh exits non-zero on an unsupported arch (exit ${status})"

stderr="$(cat "${err}")"
assert_contains "${stderr}" "Unsupported architecture: riscv64" "stderr names the unsupported architecture"
assert_not_contains "${stderr}" "unbound variable" "stderr does not mention an unbound variable"

curl_args=""
[ -e "${curl_log}" ] && curl_args="$(cat "${curl_log}")"
assert_contains "${curl_args}" "keys/claude-code.asc" "curl was called for the signing key"
assert_not_contains "${curl_args}" "claude-code-releases" "no release download was attempted"

test_summary
