#!/bin/bash
# Tests for tests/lib/fixtures.sh. Builds real git trees under a temp root
# and checks the on-disk shapes the launcher validator will rely on.

# shellcheck source=tests/lib/assert.sh
. "$(dirname "${0}")/lib/assert.sh"
# shellcheck source=tests/lib/fixtures.sh
. "$(dirname "${0}")/lib/fixtures.sh"

fx_init

# --- fx_repo ---------------------------------------------------------------
main_dir="$FX_ROOT/main repo"    # spaced path exercises quoting everywhere
fx_repo "$main_dir"
assert_success "fx_repo: .git is a directory" test -d "$main_dir/.git"
assert_success "fx_repo: repo has a commit" git -C "$main_dir" rev-parse --verify HEAD

# --- fx_git propagates failures ---------------------------------------------
assert_failure "fx_git: returns non-zero when git fails" \
    fx_git -C "$main_dir" rev-parse --verify no-such-ref-fixture-xyz

# --- fx_worktree (absolute gitdir) ------------------------------------------
wt_dir="$FX_ROOT/wt one"
fx_worktree "$main_dir" "$wt_dir"
assert_eq "true" "$(git -C "$wt_dir" rev-parse --is-inside-work-tree)" \
    "fx_worktree: rev-parse --is-inside-work-tree prints true"
common_dir="$(git -C "$wt_dir" rev-parse --git-common-dir)"
assert_eq "$(realpath "$main_dir/.git")" "$(realpath "$common_dir")" \
    "fx_worktree: git-common-dir resolves to the main repo's .git"
assert_success "fx_worktree: .git is a regular file" test -f "$wt_dir/.git"
assert_failure "fx_worktree: .git is not a symlink" test -L "$wt_dir/.git"
wt_gitfile="$(cat "$wt_dir/.git")"
assert_eq "gitdir: /" "${wt_gitfile:0:9}" \
    "fx_worktree: .git file starts with 'gitdir: /'"

# --- fx_worktree_relative ----------------------------------------------------
wt_rel_dir="$FX_ROOT/wt-rel"
fx_worktree_relative "$main_dir" "$wt_rel_dir"
rel_gitfile="$(cat "$wt_rel_dir/.git")"
assert_not_contains "$rel_gitfile" "gitdir: /" \
    "fx_worktree_relative: .git file has no absolute gitdir"
assert_success "fx_worktree_relative: git status succeeds" git -C "$wt_rel_dir" status

# --- fx_bare_repo and fx_bare_worktree ---------------------------------------
bare_dir="$FX_ROOT/bare.git"
fx_bare_repo "$bare_dir"
assert_success "fx_bare_repo: is a bare repository" \
    git -C "$bare_dir" rev-parse --is-bare-repository
assert_success "fx_bare_repo: bare repo has a commit" \
    git -C "$bare_dir" rev-parse --verify HEAD
wt_bare_dir="$FX_ROOT/wt-bare"
fx_bare_worktree "$bare_dir" "$wt_bare_dir"
bare_common="$(git -C "$wt_bare_dir" rev-parse --git-common-dir)"
assert_eq "$(realpath "$bare_dir")" "$(realpath "$bare_common")" \
    "fx_bare_worktree: common dir resolves to the bare repo"

# --- fx_submodule -------------------------------------------------------------
super_dir="$FX_ROOT/super repo"
fx_repo "$super_dir"
fx_submodule "$super_dir" "submod"
assert_success "fx_submodule: .git is a regular file" test -f "$super_dir/submod/.git"
sub_gitfile="$(cat "$super_dir/submod/.git")"
assert_eq "gitdir: ../" "${sub_gitfile:0:11}" \
    "fx_submodule: .git file starts with 'gitdir: ../'"
assert_success "fx_submodule: git status succeeds in the submodule" \
    git -C "$super_dir/submod" status

# --- fx_gitfile ----------------------------------------------------------------
attack_dir="$FX_ROOT/proj"
fx_gitfile "$attack_dir" "/etc/attacker/gitdir"
assert_eq "gitdir: /etc/attacker/gitdir" "$(cat "$attack_dir/.git")" \
    "fx_gitfile: content is exactly the given gitdir text"
# An existing .git directory must be replaced by the file.
prev_dir="$FX_ROOT/prev"
fx_repo "$prev_dir"
fx_gitfile "$prev_dir" "/attacker/now"
assert_failure "fx_gitfile: replaced an existing .git directory" \
    test -d "$prev_dir/.git"
assert_success "fx_gitfile: .git is now the attack file" test -f "$prev_dir/.git"

# --- fx_fake_worktree_inside -----------------------------------------------------
fake_dir="$FX_ROOT/fake proj"
fx_fake_worktree_inside "$fake_dir"
assert_eq "gitdir: $fake_dir/fake/.git/worktrees/x" "$(cat "$fake_dir/.git")" \
    "fx_fake_worktree_inside: project .git points at the forged worktree"
assert_eq "ref: refs/heads/main" "$(cat "$fake_dir/fake/.git/HEAD")" \
    "fx_fake_worktree_inside: fake HEAD content"
assert_success "fx_fake_worktree_inside: objects/ exists" \
    test -d "$fake_dir/fake/.git/objects"
assert_success "fx_fake_worktree_inside: refs/ exists" \
    test -d "$fake_dir/fake/.git/refs"
assert_eq "$fake_dir/.git" "$(cat "$fake_dir/fake/.git/worktrees/x/gitdir")" \
    "fx_fake_worktree_inside: gitdir file back-links to the project .git"
assert_eq "../.." "$(cat "$fake_dir/fake/.git/worktrees/x/commondir")" \
    "fx_fake_worktree_inside: commondir content is ../.."

# --- fx_home_layout ---------------------------------------------------------------
fx_home_layout
assert_success "fx_home_layout: .config/git exists" test -d "$FX_HOME/.config/git"
assert_success "fx_home_layout: hosts.yml exists" test -f "$FX_HOME/.config/gh/hosts.yml"
assert_success "fx_home_layout: .ssh exists" test -d "$FX_HOME/.ssh"
assert_eq "700" "$(stat -c '%a' "$FX_HOME/.ssh")" "fx_home_layout: .ssh is chmod 700"
assert_success "fx_home_layout: .kube/cache/discovery exists" \
    test -d "$FX_HOME/.kube/cache/discovery"
assert_success "fx_home_layout: workspace/other is a repo" \
    test -d "$FX_HOME/workspace/other/.git"

# --- cleanup -----------------------------------------------------------------------
# fx_init in a subshell: its EXIT trap must remove that subshell's FX_ROOT.
marker_file="$(mktemp)"
(
    fx_init
    printf '%s\n' "$FX_ROOT" > "$marker_file"
)
cleanup_root="$(cat "$marker_file")"
rm -f "$marker_file"
assert_success "cleanup: subshell fx_init recorded a root" test -n "$cleanup_root"
assert_failure "cleanup: subshell fx_init removed its root on exit" \
    test -d "$cleanup_root"

test_summary
