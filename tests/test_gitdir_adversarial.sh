#!/bin/bash
# Adversarial tests for validate_worktree_gitdir (H1-T4 review): hostile
# .git files, hostile file types, malformed metadata, odd $HOME values and
# forged worktree/submodule structures. Built on tests/lib/fixtures.sh, so
# real podman is never run; every check asserts the SAFE outcome (rejection
# with a reason on stderr, or exactly the legit common dir on stdout).
#
# One check is EXPECTED TO FAIL (see "KNOWN WEAKNESS"): a forged worktree
# under ~/.claude, which the launcher mounts read-write, is accepted as if
# git had created it. The failure is kept on purpose to document the bug.

# shellcheck source=tests/lib/assert.sh
. "$(dirname "${0}")/lib/assert.sh"
# shellcheck source=tests/lib/fixtures.sh
. "$(dirname "${0}")/lib/fixtures.sh"
# shellcheck source=lib/gitdir.sh
. "$(dirname "${0}")/../lib/gitdir.sh"

fx_init || exit 1
export HOME="${FX_HOME}"
fx_home_layout || exit 1
root="$(cd "$(dirname "${0}")/.." && pwd)"

# _fake_gitdir <dir>: make <dir> pass the "looks like a git directory" check.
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

# ---- 1. legit shapes that look hostile must still be accepted --------------

# Case A1: a real worktree whose .git path uses ../ and // segments. The
# validator normalises paths; it must not over-reject. The worktree's own
# .git file is rewritten with a padded path to the same metadata dir.
main="${FX_HOME}/work/main repo"
fx_repo "${main}" || exit 1
common="$(realpath -e "${main}/.git")" || exit 1
fx_worktree "${main}" "${FX_HOME}/work/wt-a1" || exit 1
gd_a1="$(sed -n 's/^gitdir: //p' "${FX_HOME}/work/wt-a1/.git")"
printf 'gitdir: %s//%s/../%s\n' "$(dirname "${gd_a1}")" \
    "$(basename "${gd_a1}")" "$(basename "${gd_a1}")" >"${FX_HOME}/work/wt-a1/.git" || exit 1
check "A1: .git path with ../ and // segments still mounts the common dir" \
    "${FX_HOME}/work/wt-a1" "${common}"

# ---- 2. malformed and hostile .git files ------------------------------------

evil="${FX_HOME}/work/evil"
mkdir -p "${evil}" || exit 1

# Case A2: a newline inside the gitdir path splits the file into two lines.
printf 'gitdir: /tmp/a\n/tmp/b\n' >"${evil}/.git" || exit 1
check "A2: newline inside the gitdir path (two lines)" "${evil}" ""

# Case A3: tab after "gitdir:" instead of a space.
printf 'gitdir:\t/\n' >"${evil}/.git" || exit 1
check "A3: tab after 'gitdir:'" "${evil}" ""

# Case A4: NUL byte inside the path (bash mapfile drops NULs; the resulting
# path must still be validated as written, and nothing may be mounted).
printf 'gitdir: /\0tmp\n' >"${evil}/.git" || exit 1
check "A4: NUL byte inside the gitdir path" "${evil}" ""

# Case A5: path far longer than PATH_MAX.
long_path="$(printf 'a%.0s' $(seq 1 3000))"
printf 'gitdir: %s\n' "${long_path}" >"${evil}/.git" || exit 1
check "A5: overlong gitdir path" "${evil}" ""

# Case A6: relative gitdir starting with a dash (option confusion).
mkdir -p "${evil}/-dashdir" || exit 1
printf 'gitdir: -dashdir\n' >"${evil}/.git" || exit 1
check "A6: leading-dash relative gitdir" "${evil}" ""

# Case A7: "//" as the gitdir (resolves to /).
printf 'gitdir: //\n' >"${evil}/.git" || exit 1
check "A7: '//' as the gitdir" "${evil}" ""

# Case A8: ..-heavy relative gitdir escaping to an existing directory that is
# not worktree metadata (workspace/other).
printf 'gitdir: ../../workspace/other\n' >"${evil}/.git" || exit 1
check "A8: ..-heavy gitdir to an existing non-worktree dir" "${evil}" ""

# ---- 3. path-resolution tricks ----------------------------------------------

# Case A9: symlink loop in the gitdir path.
ln -sf "${evil}/b" "${evil}/a" || exit 1
ln -sf "${evil}/a" "${evil}/b" || exit 1
printf 'gitdir: a\n' >"${evil}/.git" || exit 1
check "A9: symlink loop in the gitdir path" "${evil}" ""

# Case A10: /proc/self/cwd as the gitdir (resolves to the project itself).
printf 'gitdir: /proc/self/cwd\n' >"${evil}/.git" || exit 1
check "A10: /proc/self/cwd as the gitdir" "${evil}" ""

# Case A11: /proc/self/root as the gitdir (resolves to /).
printf 'gitdir: /proc/self/root\n' >"${evil}/.git" || exit 1
check "A11: /proc/self/root as the gitdir" "${evil}" ""

# Case A12: /proc/self/fd/1 as the gitdir (resolves to a pipe, not a dir).
printf 'gitdir: /proc/self/fd/1\n' >"${evil}/.git" || exit 1
check "A12: /proc/self/fd/1 as the gitdir" "${evil}" ""

# Case A13: the worktree gitdir file is a symlink to another file with
# matching content; the back-link must still resolve to this project's .git.
mkdir -p "${evil}/symlinkwt/worktrees/x" || exit 1
printf '%s\n' "${evil}/.git" >"${evil}/symlinkwt/real-gitdir" || exit 1
ln -sf "${evil}/symlinkwt/real-gitdir" "${evil}/symlinkwt/worktrees/x/gitdir" || exit 1
printf '../..\n' >"${evil}/symlinkwt/worktrees/x/commondir" || exit 1
_fake_gitdir "${evil}/symlinkwt" || exit 1
printf 'gitdir: symlinkwt/worktrees/x\n' >"${evil}/.git" || exit 1
check "A13: gitdir back-link reached through a symlink (target inside project)" "${evil}" ""

# Case A14: back-link with a trailing CR (CRLF in the metadata file).
mkdir -p "${evil}/crlfwt/worktrees/x" || exit 1
printf '%s\r\n' "${evil}/.git" >"${evil}/crlfwt/worktrees/x/gitdir" || exit 1
printf '../..\n' >"${evil}/crlfwt/worktrees/x/commondir" || exit 1
printf 'gitdir: crlfwt/worktrees/x\n' >"${evil}/.git" || exit 1
check "A14: back-link with a trailing CR" "${evil}" ""

# Case A15: back-link with a trailing space (realpath must not find it).
mkdir -p "${evil}/spacewt/worktrees/x" || exit 1
printf '%s \n' "${evil}/.git" >"${evil}/spacewt/worktrees/x/gitdir" || exit 1
printf '../..\n' >"${evil}/spacewt/worktrees/x/commondir" || exit 1
printf 'gitdir: spacewt/worktrees/x\n' >"${evil}/.git" || exit 1
check "A15: back-link with a trailing space" "${evil}" ""

# Case A16: relative back-link with too few .. (resolves to the parent of the
# worktree metadata, not to <project>/.git).
mkdir -p "${evil}/relwt/worktrees/x" || exit 1
printf '..\n' >"${evil}/relwt/worktrees/x/gitdir" || exit 1
printf '../..\n' >"${evil}/relwt/worktrees/x/commondir" || exit 1
printf 'gitdir: relwt/worktrees/x\n' >"${evil}/.git" || exit 1
check "A16: relative back-link pointing at the wrong path" "${evil}" ""

# Case A17: back-link to another project's real .git (exists, but wrong).
mkdir -p "${evil}/otherwt/worktrees/x" || exit 1
printf '%s\n' "${FX_HOME}/workspace/other/.git" \
    >"${evil}/otherwt/worktrees/x/gitdir" || exit 1
printf '../..\n' >"${evil}/otherwt/worktrees/x/commondir" || exit 1
printf 'gitdir: otherwt/worktrees/x\n' >"${evil}/.git" || exit 1
check "A17: back-link to another project's .git" "${evil}" ""

# ---- 4. special file types and resource exhaustion --------------------------

# Case A18: the worktree gitdir file is a FIFO. The validator must reject it
# (a [ -f ] test is false) without blocking on it.
mkdir -p "${evil}/fifowt/worktrees/x" || exit 1
mkfifo "${evil}/fifowt/worktrees/x/gitdir" || exit 1
printf '../..\n' >"${evil}/fifowt/worktrees/x/commondir" || exit 1
printf 'gitdir: fifowt/worktrees/x\n' >"${evil}/.git" || exit 1
check "A18: worktree gitdir file is a FIFO" "${evil}" ""

# Case A19: the commondir file is a FIFO (same, with a valid gitdir file).
mkdir -p "${evil}/fifocm/worktrees/x" || exit 1
printf '%s\n' "${evil}/.git" >"${evil}/fifocm/worktrees/x/gitdir" || exit 1
mkfifo "${evil}/fifocm/worktrees/x/commondir" || exit 1
printf 'gitdir: fifocm/worktrees/x\n' >"${evil}/.git" || exit 1
check "A19: commondir file is a FIFO" "${evil}" ""

# Case A20: a 64 MiB single-line gitdir file whose first line IS the correct
# back-link. head -n 1 must read it all before answering; the launch must
# still finish quickly and reject (target is inside the project). If a later
# change makes this read unbounded in memory or time, the timeout catches it.
mkdir -p "${evil}/hugewt/worktrees/x" || exit 1
printf '%s' "${evil}/.git" >"${evil}/hugewt/worktrees/x/gitdir" || exit 1
truncate -s 64M "${evil}/hugewt/worktrees/x/gitdir" || exit 1
printf '../..\n' >"${evil}/hugewt/worktrees/x/commondir" || exit 1
printf 'gitdir: hugewt/worktrees/x\n' >"${evil}/.git" || exit 1
# shellcheck disable=SC2016  # the $1/$2 are bash -c's own arguments, not ours
out="$(timeout 10 bash -c '. "$1/lib/gitdir.sh"; validate_worktree_gitdir "$2"' \
    _ "${root}" "${evil}" 2>"${FX_ROOT}/stderr")"
rc=$?
if [ "${rc}" -eq 124 ]; then
    _not_ok "A20: 64 MiB single-line gitdir file" "timed out; reading the metadata file hangs"
else
    assert_eq 1 "${rc}" "A20: 64 MiB single-line gitdir file: exit status"
    assert_eq "" "${out}" "A20: 64 MiB single-line gitdir file: stdout"
    assert_contains "$(<"${FX_ROOT}/stderr")" "not mounting git metadata" \
        "A20: 64 MiB single-line gitdir file: reason on stderr"
fi

# Case A21: .git itself unreadable (mode 000). Must be rejected with a
# warning, not crash the launcher.
chmod 000 "${evil}/.git" 2>/dev/null || true
check "A21: .git file with mode 000 (unreadable)" "${evil}" ""
chmod 644 "${evil}/.git" || exit 1

# Case A22: the worktree gitdir file unreadable (mode 000), reached by the
# back-link read. Must be rejected with a warning, not crash.
mkdir -p "${evil}/noreadwt/worktrees/x" || exit 1
printf '%s\n' "${evil}/.git" >"${evil}/noreadwt/worktrees/x/gitdir" || exit 1
chmod 000 "${evil}/noreadwt/worktrees/x/gitdir" || exit 1
printf '../..\n' >"${evil}/noreadwt/worktrees/x/commondir" || exit 1
printf 'gitdir: noreadwt/worktrees/x\n' >"${evil}/.git" || exit 1
check "A22: worktree gitdir file with mode 000 (unreadable)" "${evil}" ""

# ---- 5. structure confusion --------------------------------------------------

# Case A23: the project directory itself is named "worktrees" and .git says
# "gitdir: ." (the gitdir would be the project, whose parent is not
# worktrees-named; nothing may be mounted).
wtproj="${FX_HOME}/work/ww/worktrees"
mkdir -p "${wtproj}" || exit 1
printf 'gitdir: .\n' >"${wtproj}/.git" || exit 1
check "A23: project named 'worktrees' with gitdir pointing at itself" "${wtproj}" ""

# Case A24: project named "worktrees" with a forged worktrees/x inside it.
# The commondir constraint forces the target to be the project itself, which
# is inside the project and must be rejected.
mkdir -p "${wtproj}/wt" || exit 1
printf '%s\n' "${wtproj}/.git" >"${wtproj}/wt/gitdir" || exit 1
printf '../..\n' >"${wtproj}/wt/commondir" || exit 1
_fake_gitdir "${wtproj}" || exit 1
printf 'gitdir: wt\n' >"${wtproj}/.git" || exit 1
check "A24: project named 'worktrees' with an in-project forged worktree" "${wtproj}" ""

# Case A25: project path containing a /modules/ component plus a forged
# in-project "submodule"; the target (the gitdir) is inside the project.
modproj="${FX_HOME}/work/modules/proj"
mkdir -p "${modproj}/f/modules/sub" || exit 1
_fake_gitdir "${modproj}/f/modules/sub" || exit 1
printf '[core]\n\tworktree = %s\n' "${modproj}" >"${modproj}/f/modules/sub/config" || exit 1
printf 'gitdir: f/modules/sub\n' >"${modproj}/.git" || exit 1
check "A25: project under a /modules/ path component with a forged submodule" "${modproj}" ""

# Case A26: project directory whose name contains glob metacharacters; the
# prefix checks must treat them literally, not as patterns.
globproj="${FX_HOME}/work/a*b[c]"
mkdir -p "${globproj}/forged/worktrees/x" || exit 1
printf '%s\n' "${globproj}/.git" >"${globproj}/forged/worktrees/x/gitdir" || exit 1
printf '../..\n' >"${globproj}/forged/worktrees/x/commondir" || exit 1
_fake_gitdir "${globproj}/forged" || exit 1
printf 'gitdir: forged/worktrees/x\n' >"${globproj}/.git" || exit 1
check "A26: project named with glob metacharacters" "${globproj}" ""

# Case A27: project directory whose name contains a newline.
nlproj="${FX_HOME}/work/a
b"
mkdir -p "${nlproj}/forged/worktrees/x" || exit 1
printf '%s\n' "${nlproj}/.git" >"${nlproj}/forged/worktrees/x/gitdir" || exit 1
printf '../..\n' >"${nlproj}/forged/worktrees/x/commondir" || exit 1
_fake_gitdir "${nlproj}/forged" || exit 1
printf 'gitdir: forged/worktrees/x\n' >"${nlproj}/.git" || exit 1
check "A27: project named with an embedded newline" "${nlproj}" ""

# Case A28: a forged worktree whose common dir is an ancestor of the project
# (the metadata tree is simulated as pre-existing outside the project, since
# the agent cannot create it; the contains-the-project check must fire).
ancproj="${FX_HOME}/work/anc-proj"
mkdir -p "${ancproj}" "${FX_HOME}/work/worktrees/x" || exit 1
_fake_gitdir "${FX_HOME}/work" || exit 1
printf '%s\n' "${ancproj}/.git" >"${FX_HOME}/work/worktrees/x/gitdir" || exit 1
printf '../..\n' >"${FX_HOME}/work/worktrees/x/commondir" || exit 1
printf 'gitdir: ../../work/worktrees/x\n' >"${ancproj}/.git" || exit 1
check "A28: forged worktree whose common dir contains the project" "${ancproj}" ""

# Case A29: submodule config where core.worktree exists only behind
# include.path (--no-includes must ignore it).
incproj="${evil}/inc/f/modules/sub"
mkdir -p "${incproj}" || exit 1
_fake_gitdir "${incproj}" || exit 1
printf '[include]\n\tpath = /dev/null\n' >"${incproj}/config" || exit 1
printf '[core]\n\tworktree = %s\n' "${evil}" >"${evil}/included.cfg" || exit 1
printf 'gitdir: inc/f/modules/sub\n' >"${evil}/.git" || exit 1
check "A29: submodule core.worktree only via include.path" "${evil}" ""

# Case A30: submodule config with two core.worktree values (git takes the
# last one). The target is the gitdir itself, inside the project.
mv "${evil}/included.cfg" "${evil}/included.cfg.done" 2>/dev/null || true
mkdir -p "${evil}/multi/f/modules/sub" || exit 1
_fake_gitdir "${evil}/multi/f/modules/sub" || exit 1
printf '[core]\n\tworktree = /elsewhere\n\tworktree = %s\n' "${evil}" \
    >"${evil}/multi/f/modules/sub/config" || exit 1
printf 'gitdir: multi/f/modules/sub\n' >"${evil}/.git" || exit 1
check "A30: submodule config with two core.worktree values" "${evil}" ""

# ---- 6. odd $HOME values ------------------------------------------------------

# Case A31: HOME with a trailing slash must still protect the home directory.
# A forged worktree targets the PARENT of $HOME; the tree under
# <parent-of-home>/worktrees/x is simulated as pre-existing, since the agent
# cannot create it. With HOME trailing-slash, the ancestor check must still
# fire (realpath normalises HOME).
home_slash="${FX_ROOT}/proj-slash"
fx_repo "${home_slash}" || exit 1
home_parent="$(dirname "${FX_HOME}")"
_fake_gitdir "${home_parent}" || exit 1
mkdir -p "${home_parent}/worktrees/x" || exit 1
printf '%s\n' "${home_slash}/.git" >"${home_parent}/worktrees/x/gitdir" || exit 1
printf '../..\n' >"${home_parent}/worktrees/x/commondir" || exit 1
fx_gitfile "${home_slash}" "${home_parent}/worktrees/x" || exit 1
HOME="${FX_HOME}/"
check "A31: \$HOME with a trailing slash; ancestor-of-home attack" "${home_slash}" ""
HOME="${FX_HOME}"

# Case A32: HOME reached through a symlink must still protect the real home.
# The forged worktree's common dir is $HOME itself; the check must resolve
# HOME through the symlink before comparing prefixes.
home_link="${FX_ROOT}/home-link"
ln -sfn "${FX_HOME}" "${home_link}" || exit 1
_fake_gitdir "${FX_HOME}" || exit 1
mkdir -p "${FX_HOME}/worktrees/x" || exit 1
printf '%s\n' "${home_slash}/.git" >"${FX_HOME}/worktrees/x/gitdir" || exit 1
printf '../..\n' >"${FX_HOME}/worktrees/x/commondir" || exit 1
fx_gitfile "${home_slash}" "${FX_HOME}/worktrees/x" || exit 1
HOME="${home_link}"
check "A32: \$HOME via a symlink; \$HOME-itself common dir" "${home_slash}" ""
HOME="${FX_HOME}"

# ---- 7. KNOWN WEAKNESS (this check is expected to FAIL) ----------------------
#
# The launcher mounts the host's ~/.claude read-write into the container
# (claude:73), so the agent CAN create directories there between runs. A
# forged worktree structure under ~/.claude therefore satisfies every check:
# the "worktrees" parent, a self-written back-link, a matching commondir and
# the git-directory shape. validate_worktree_gitdir accepts it and the
# launcher mounts ~/.claude at its host path with :z.
#
# Impact today: no NEW host path and no new relabel -- ~/.claude is already
# mounted read-write by design (the known H2 issue), so the duplicate mount
# adds nothing the agent lacks. It is still a validator contract violation
# ("only accept a target that git itself created for this project") and it
# becomes a real escape the moment any other agent-writable host directory
# exists. The same template works with a forged submodule under
# ~/.claude/<x>/modules/<y> (target = the module gitdir).
#
# Fix: the metadata alone can't tell a forgery from a real worktree, but the
# launcher knows which host dirs the agent can write to and passes them to
# validate_worktree_gitdir, which refuses targets inside (or containing) them.
# Without that list the forgery is still accepted (documented below).
# rc_out <args...>: "<rc> <stdout>" of validate_worktree_gitdir, stderr dropped.
rc_out() {
    local o
    o="$(validate_worktree_gitdir "$@" 2>/dev/null)"
    printf "%s %s" "$?" "${o}"
}

claude_evil="${FX_HOME}/work/pv"
mkdir -p "${FX_HOME}/.claude/objects" "${FX_HOME}/.claude/refs" \
    "${FX_HOME}/.claude/worktrees/evil" || exit 1
printf 'ref: refs/heads/main\n' >"${FX_HOME}/.claude/HEAD" || exit 1
printf '%s\n' "${claude_evil}/.git" >"${FX_HOME}/.claude/worktrees/evil/gitdir" || exit 1
printf '../..\n' >"${FX_HOME}/.claude/worktrees/evil/commondir" || exit 1
mkdir -p "${claude_evil}" || exit 1
printf 'gitdir: %s\n' "${FX_HOME}/.claude/worktrees/evil" >"${claude_evil}/.git" || exit 1
a33_out="$(validate_worktree_gitdir "${claude_evil}" "${FX_HOME}/.claude" 2>"${FX_ROOT}/a33.err")"
a33_rc=$?
assert_eq "1 " "${a33_rc} ${a33_out}" \
    "A33: forged worktree under ~/.claude is refused when ~/.claude is listed as agent-writable"
assert_contains "$(cat "${FX_ROOT}/a33.err")" "which the agent can write to" \
    "A33: the rejection names the agent-writable directory"
a33_sub="${FX_HOME}/.claude/nested"
mkdir -p "${a33_sub}"
assert_eq "1 " "$(rc_out "${claude_evil}" "${a33_sub}")" \
    "A33b: a target that contains an agent-writable dir is refused too"

# Case A34: launcher-level containment for the same attack. Whatever the
# validator accepts, the dry-run argv must not mount any host path outside
# the launcher's own fixed set plus the project itself.
launcher="${root}/claude"
dry_out="$(cd "${claude_evil}" && HOME="${FX_HOME}" CLAUDE_CONTAINER_DRY_RUN=1 \
    "${launcher}" 2>"${FX_ROOT}/err")"
extra="$(awk '/^-v$/{getline; print}' <<<"${dry_out}" |
    grep -vE "^(${claude_evil}:/projects/|${FX_HOME}/.gitconfig:|${FX_HOME}/.config/git:|${FX_HOME}/.claude:|${FX_HOME}/.claude.json:)" || true)"
assert_eq "" "${extra}" \
    "A34: forged ~/.claude worktree adds no host path beyond the launcher's fixed mounts"
assert_not_contains "${dry_out}" "${FX_HOME}/.claude:${FX_HOME}/.claude" \
    "A34b: the launcher does not mount ~/.claude at its host path"
assert_contains "$(cat "${FX_ROOT}/err")" "which the agent can write to" \
    "A34c: the launcher explains the refusal"

# Case A35: an empty $HOME must not disable the "/, $HOME or a parent" check
# (the passwd home is checked too), and must not break a legit worktree.
a35_main="${FX_HOME}/work/a35main"
fx_repo "${a35_main}"
fx_worktree "${a35_main}" "${FX_HOME}/work/a35wt"
assert_eq "0 $(realpath "${a35_main}/.git")" \
    "$(HOME="" rc_out "${FX_HOME}/work/a35wt")" \
    "A35: legit worktree still accepted with HOME empty"
fx_gitfile "${FX_HOME}/work/a35evil" "/"
assert_eq "1 " "$(HOME="" rc_out "${FX_HOME}/work/a35evil")" \
    "A35b: gitdir / still refused with HOME empty"

test_summary
