#!/bin/bash
# Unit tests for lib/gitdir.sh (validate_worktree_gitdir), built on
# tests/lib/fixtures.sh: real git repos, worktrees and submodules under a
# throwaway $HOME, plus attacker-written .git files. podman is never run.
#
# Cases are numbered. check asserts the exit status and the exact stdout
# together; a rejection must also print its reason on stderr.

# shellcheck source=tests/lib/assert.sh
. "$(dirname "${0}")/lib/assert.sh"
# shellcheck source=tests/lib/fixtures.sh
. "$(dirname "${0}")/lib/fixtures.sh"
# shellcheck source=lib/gitdir.sh
. "$(dirname "${0}")/../lib/gitdir.sh"

fx_init || exit 1
# The validator refuses to mount anything at or above $HOME, so it must see
# the fixture home, not the tester's real one.
export HOME="${FX_HOME}"
fx_home_layout || exit 1

main="${FX_HOME}/work/main repo"
fx_repo "${main}" || exit 1
common="$(realpath -e "${main}/.git")" || exit 1

# _fake_gitdir <dir>: forge a directory that passes the validator's "looks
# like a git directory" check (HEAD, objects/, refs/) without git creating it.
_fake_gitdir() {
    mkdir -p "$1/objects" "$1/refs" || return 1
    printf 'ref: refs/heads/main\n' >"$1/HEAD" || return 1
}

# check <desc> <project_dir> <expected stdout, empty for a rejection>
check() {
    local desc="$1" proj="$2" want="$3" out err rc
    out="$(validate_worktree_gitdir "$proj" 2>"${FX_ROOT}/stderr")"
    rc=$?
    err="$(<"${FX_ROOT}/stderr")"
    if [ -n "$want" ]; then
        assert_eq 0 "${rc}" "${desc}: exit status"
        assert_eq "${want}" "${out}" "${desc}: stdout"
    else
        assert_eq 1 "${rc}" "${desc}: exit status"
        assert_eq "" "${out}" "${desc}: stdout"
        assert_contains "${err}" "claude-container: not mounting git metadata" \
            "${desc}: reason on stderr"
    fi
}

# ---- accepted: structures git itself created -------------------------------

# Case 1: absolute worktree
fx_worktree "${main}" "${FX_HOME}/work/wt abs" || exit 1
check "absolute worktree mounts the common dir" "${FX_HOME}/work/wt abs" "${common}"

# Case 2: relative worktree
fx_worktree_relative "${main}" "${FX_HOME}/work/wt-rel" || exit 1
check "relative worktree mounts the common dir" "${FX_HOME}/work/wt-rel" "${common}"

# Case 3: worktree of a bare repository
bare="${FX_HOME}/work/bare.git"
fx_bare_repo "${bare}" || exit 1
fx_bare_worktree "${bare}" "${FX_HOME}/work/wt from bare" || exit 1
check "bare-repo worktree mounts the bare repo dir" \
    "${FX_HOME}/work/wt from bare" "$(realpath -e "${bare}")"

# Case 4: submodule
fx_submodule "${main}" "libs/sub" || exit 1
check "submodule mounts only its module gitdir" "${main}/libs/sub" \
    "${common}/modules/libs/sub"

# Case 5: worktree path containing spaces
mkdir -p "${FX_HOME}/work/spaces dir" || exit 1
fx_worktree "${main}" "${FX_HOME}/work/spaces dir/wt two" || exit 1
check "worktree whose path contains spaces" \
    "${FX_HOME}/work/spaces dir/wt two" "${common}"

# Case 6: the project argument reached through a symlink
ln -s "${FX_HOME}/work/wt abs" "${FX_ROOT}/link-to-wt" || exit 1
check "project reached through a symlink" "${FX_ROOT}/link-to-wt" "${common}"

# Case 7: a submodule inside a submodule. Skipped with a note if this git
# refuses to build one.
if fx_submodule "${main}/libs/sub" "inner" 2>"${FX_ROOT}/fxerr"; then
    check "nested submodule mounts only its module gitdir" "${main}/libs/sub/inner" \
        "${common}/modules/libs/sub/modules/inner"
else
    printf '  SKIP case 7 (nested submodule): fixture failed:\n%s\n' \
        "$(<"${FX_ROOT}/fxerr")"
fi

# ---- rejected: attacker-written .git files ---------------------------------

evil="${FX_HOME}/work/evil"

# Case 8: gitdir aimed inside $HOME
fx_gitfile "${evil}" "${FX_HOME}/.config/git"
check "rejects gitdir aimed at \$HOME/.config" "${evil}" ""

# Case 9: a real git dir that does not link back
fx_gitfile "${evil}" "${FX_HOME}/workspace/other/.git"
check "rejects a real git dir that does not link back" "${evil}" ""

# Case 10: /
fx_gitfile "${evil}" "/"
check "rejects /" "${evil}" ""

# Case 11a: $HOME itself
fx_gitfile "${evil}" "${FX_HOME}"
check "rejects gitdir at \$HOME itself" "${evil}" ""

# Case 11b: the parent of $HOME
fx_gitfile "${evil}" "$(dirname "${FX_HOME}")"
check "rejects gitdir at the parent of \$HOME" "${evil}" ""

# Case 11c (extra): a forged worktree whose common dir IS the parent of $HOME.
# The project lives outside $HOME here; otherwise the contains-the-project
# check would fire before the ancestor-of-$HOME check.
outside="${FX_ROOT}/proj-outside-home"
home_parent="$(dirname "${FX_HOME}")"
fx_repo "${outside}" || exit 1
_fake_gitdir "${home_parent}" || exit 1
mkdir -p "${home_parent}/worktrees/x" || exit 1
printf '%s\n' "${outside}/.git" >"${home_parent}/worktrees/x/gitdir" || exit 1
printf '../..\n' >"${home_parent}/worktrees/x/commondir" || exit 1
fx_gitfile "${outside}" "${home_parent}/worktrees/x"
check "rejects a forged worktree whose common dir is an ancestor of \$HOME" \
    "${outside}" ""

# Case 12: non-existent gitdir
fx_gitfile "${evil}" "${FX_ROOT}/does-not-exist"
check "rejects a non-existent gitdir" "${evil}" ""

# Case 13: another project's real worktree metadata (wrong back-link)
gd_abs="$(sed -n 's/^gitdir: //p' "${FX_HOME}/work/wt abs/.git")"
fx_gitfile "${evil}" "${gd_abs}"
check "rejects another project's worktree" "${evil}" ""

# Case 14a: real worktree with its worktrees/<name>/gitdir file deleted
fx_worktree "${main}" "${FX_HOME}/work/wt14" || exit 1
gd14="$(sed -n 's/^gitdir: //p' "${FX_HOME}/work/wt14/.git")"
rm "${gd14}/gitdir" || exit 1
check "real worktree with its gitdir file deleted" "${FX_HOME}/work/wt14" ""

# Case 14b: same, with its commondir file deleted (gitdir restored first)
printf '%s\n' "${FX_HOME}/work/wt14/.git" >"${gd14}/gitdir" || exit 1
rm "${gd14}/commondir" || exit 1
check "real worktree with its commondir file deleted" "${FX_HOME}/work/wt14" ""

# Case 15: commondir replaced with another repo's .git
fx_worktree "${main}" "${FX_HOME}/work/wt15" || exit 1
gd15="$(sed -n 's/^gitdir: //p' "${FX_HOME}/work/wt15/.git")"
printf '%s\n' "$(realpath -e "${FX_HOME}/workspace/other/.git")" \
    >"${gd15}/commondir" || exit 1
check "real worktree with commondir pointing at another repo" \
    "${FX_HOME}/work/wt15" ""

# Case 16: gitdir pointing through a symlink into $HOME
ln -s "${FX_HOME}/.config" "${evil}/lnk" || exit 1
fx_gitfile "${evil}" "${evil}/lnk/git"
check ".git pointing through a symlink into \$HOME" "${evil}" ""

# Case 17: .git is itself a symlink to another worktree's .git file
fx_worktree "${main}" "${FX_HOME}/work/wt17" || exit 1
mkdir -p "${FX_HOME}/work/symlink-proj" || exit 1
ln -s "${FX_HOME}/work/wt17/.git" "${FX_HOME}/work/symlink-proj/.git" || exit 1
check ".git is a symlink to another worktree's .git file" \
    "${FX_HOME}/work/symlink-proj" ""

# Case 18: malformed .git files
fx_worktree "${main}" "${FX_HOME}/work/wt18" || exit 1
gd18="$(sed -n 's/^gitdir: //p' "${FX_HOME}/work/wt18/.git")"
printf 'gitdir: %s\r\n' "${gd18}" >"${evil}/.git" || exit 1
check ".git file with a CRLF line ending" "${evil}" ""
printf 'gitdir: %s\ngitdir: /\n' "${gd18}" >"${evil}/.git" || exit 1
check "rejects multi-line .git files" "${evil}" ""
: >"${evil}/.git" || exit 1
check "empty .git file" "${evil}" ""
printf '%s\n' "${gd18}" >"${evil}/.git" || exit 1
check ".git without the 'gitdir: ' prefix" "${evil}" ""
head -c 5000 /dev/zero | tr '\0' x >"${evil}/.git" || exit 1
check ".git file larger than 4096 bytes" "${evil}" ""

# Case 19: forged worktree structure inside the project
fx_fake_worktree_inside "${evil}"
check "rejects a forged worktree inside the project" "${evil}" ""

# Case 20a: forged submodule outside the project, core.worktree elsewhere
forged="${FX_ROOT}/forged/modules/sub"
_fake_gitdir "${forged}" || exit 1
printf '[core]\n\tworktree = %s\n' "${FX_HOME}/workspace/other" \
    >"${forged}/config" || exit 1
fx_gitfile "${evil}" "${forged}"
check "forged submodule outside the project links elsewhere" "${evil}" ""

# Case 20b: forged submodule inside the project, core.worktree = the project
forged_in="${evil}/forged/modules/sub"
_fake_gitdir "${forged_in}" || exit 1
printf '[core]\n\tworktree = %s\n' "${evil}" >"${forged_in}/config" || exit 1
fx_gitfile "${evil}" "${forged_in}"
check "forged submodule inside the project" "${evil}" ""

# Case 21: rejections explain themselves on stderr (check asserts this for
# every rejection above; kept as an explicit assertion too).
validate_worktree_gitdir "${evil}" >/dev/null 2>"${FX_ROOT}/stderr"
assert_contains "$(<"${FX_ROOT}/stderr")" "not mounting git metadata" \
    "explains rejections on stderr"

test_summary
