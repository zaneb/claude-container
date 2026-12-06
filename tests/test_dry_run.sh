#!/bin/bash
# CLAUDE_CONTAINER_DRY_RUN=1 must print the podman command and touch nothing.
# podman and buildah are replaced by stubs: these tests never run either.

# shellcheck source=tests/lib/assert.sh
. "$(dirname "${0}")/lib/assert.sh"

launcher="$(cd "$(dirname "${0}")/.." && pwd)/claude"
tmp="$(mktemp -d)"
trap 'rm -rf "${tmp}"' EXIT

mkdir -p "${tmp}/bin" "${tmp}/home" "${tmp}/proj"
# Fake podman: logs every call; "image exists"/"secret exists" succeed so the
# launcher never tries to build or create anything; everything else exits 0.
cat >"${tmp}/bin/podman" <<STUB
#!/bin/bash
printf '%s\n' "\$*" >>"${tmp}/podman.log"
exit 0
STUB
# Fake buildah: must never be reached.
cat >"${tmp}/bin/buildah" <<STUB
#!/bin/bash
touch "${tmp}/buildah-called"
exit 1
STUB
chmod +x "${tmp}/bin/podman" "${tmp}/bin/buildah"

run_launcher() {
    (cd "${tmp}/proj" && HOME="${tmp}/home" PATH="${tmp}/bin:${PATH}" "${launcher}" "$@")
}

out="$(CLAUDE_CONTAINER_DRY_RUN=1 run_launcher --resume extra-arg)"
rc=$?

assert_eq 0 "${rc}" "dry-run exits 0"
assert_failure "dry-run never calls podman" test -e "${tmp}/podman.log"
assert_failure "dry-run does not create ~/.claude" test -e "${tmp}/home/.claude"
assert_failure "dry-run does not create ~/.claude.json" test -e "${tmp}/home/.claude.json"
assert_failure "dry-run does not create ~/.config/git" test -e "${tmp}/home/.config/git"

assert_eq podman "$(head -n 1 <<<"${out}")" "first line is podman"
assert_contains "${out}" $'\nrun\n' "uses podman run"
assert_contains "${out}" $'\n--rm\n' "container is removed on exit"
assert_contains "${out}" $'\n--userns=keep-id\n' "keeps the user namespace mapping"
assert_contains "${out}" $'\nlabel=type:container_engine_t\n' "sets the SELinux type"
assert_contains "${out}" "${tmp}/proj:/projects/proj:z" "mounts the project"
assert_contains "${out}" "claude-api-key,type=env,target=ANTHROPIC_API_KEY" "passes the API key secret by name"
assert_not_contains "${out}" "ANTHROPIC_API_KEY=" "never prints a secret value"
assert_eq $'localhost/claude:latest\n--resume\nextra-arg' "$(tail -n 3 <<<"${out}")" \
    "image comes last, followed by the user's arguments"

for v in 0 '' false no; do
    rm -f "${tmp}/podman.log"
    CLAUDE_CONTAINER_DRY_RUN="${v}" run_launcher >/dev/null 2>&1
    assert_contains "$(cat "${tmp}/podman.log" 2>/dev/null)" "run -i -t" \
        "CLAUDE_CONTAINER_DRY_RUN='${v}' runs (stub) podman"
done
assert_failure "buildah was never called" test -e "${tmp}/buildah-called"

test_summary
