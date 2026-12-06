#!/bin/bash
# The launcher must mount a worktree's common git dir only after
# validate_worktree_gitdir accepts it. Uses CLAUDE_CONTAINER_DRY_RUN, so
# podman and buildah are never run.

# shellcheck source=tests/lib/assert.sh
. "$(dirname "${0}")/lib/assert.sh"
# shellcheck source=tests/lib/fixtures.sh
. "$(dirname "${0}")/lib/fixtures.sh"

launcher="$(cd "$(dirname "${0}")/.." && pwd)/claude"
fx_init
fx_home_layout

dry_run() { # dry_run <project_dir>: prints the podman argv, stderr to $FX_ROOT/err
    (cd "$1" && HOME="${FX_HOME}" CLAUDE_CONTAINER_DRY_RUN=1 "${launcher}" 2>"${FX_ROOT}/err")
}

main="${FX_HOME}/work/main repo"
fx_repo "${main}"
fx_worktree "${main}" "${FX_HOME}/work/wt one"
common="$(realpath "${main}/.git")"

out="$(dry_run "${FX_HOME}/work/wt one")"
assert_contains "${out}" $'\n-v\n'"${common}:${common}:z"$'\n' "legit worktree: common dir is mounted"
assert_eq "" "$(cat "${FX_ROOT}/err")" "legit worktree: no warning"

evil="${FX_HOME}/work/evil"
fx_gitfile "${evil}" "${FX_HOME}/.config/git"
out="$(dry_run "${evil}")"
assert_not_contains "${out}" "${FX_HOME}:" "\$HOME attack: home is not mounted"
assert_not_contains "${out}" "${FX_HOME}/.config:" "\$HOME attack: ~/.config is not mounted"
assert_contains "${out}" "${FX_HOME}/.config/git:/home/claude/.config/git:ro,z" "\$HOME attack: the usual read-only git config mount is unchanged"
assert_contains "$(cat "${FX_ROOT}/err")" "not mounting git metadata" "\$HOME attack: warns on stderr"

fx_gitfile "${evil}" "${FX_HOME}/workspace/other/.git"
out="$(dry_run "${evil}")"
assert_not_contains "${out}" "${FX_HOME}/workspace" "workspace attack: workspace is not mounted"

plain="${FX_HOME}/work/plain"
fx_repo "${plain}"
out="$(dry_run "${plain}")"
assert_eq 1 "$(grep -c "^${FX_HOME}/work" <<<"${out}")" \
    "normal repo (.git directory): only the project itself is mounted from work/"
assert_eq "" "$(cat "${FX_ROOT}/err")" "normal repo: no warning"

test_summary
