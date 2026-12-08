# shellcheck shell=bash
# Throwaway git directory fixtures for the launcher validator tests.
#
# Usage: source this file, call fx_init once, then build repos, worktrees,
# submodules and attacker-style .git files under "$FX_ROOT". fx_init installs
# an EXIT trap that removes "$FX_ROOT" when the sourcing script exits. The
# user's own git config is never read ($HOME is never touched). Public
# functions print nothing on success and return non-zero if a git command
# fails. All paths, including ones with spaces, are safe to pass in.

# fx_init: create the fixture root and a fake home under it.
#
# Sets FX_ROOT (a fresh mktemp -d), FX_HOME ("$FX_ROOT/home/u"), and exports
# GIT_CONFIG_GLOBAL=/dev/null and GIT_CONFIG_NOSYSTEM=1 so git never reads the
# user's own config. $HOME is not changed.
fx_init() {
    FX_ROOT="$(mktemp -d)" || return 1
    export FX_ROOT
    FX_HOME="$FX_ROOT/home/u"
    export FX_HOME
    mkdir -p "$FX_HOME" || return 1
    trap 'rm -rf "$FX_ROOT"' EXIT
    export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
}

# fx_git <git args...>: run git with a fixture identity and config baked in.
# protocol.file.allow=always is needed because submodule sources are local
# paths, which git treats as the file protocol.
fx_git() {
    git -c user.name=fixture -c user.email=fixture@example.invalid \
        -c init.defaultBranch=main -c protocol.file.allow=always "$@"
}

# _fx_run <git args...>: run fx_git with output captured; print the output on
# failure and return non-zero. Keeps success silent.
_fx_run() {
    local out
    if ! out="$(fx_git "$@" 2>&1)"; then
        printf 'fixtures: git %s failed:\n%s\n' "$*" "$out" >&2
        return 1
    fi
    return 0
}

_FX_N=0
_FX_NAME=''

# _fx_unique <prefix>: set _FX_NAME to a name unique within this process.
# Internal helper; used for branch names and throwaway source repos.
_fx_unique() {
    _FX_N=$((_FX_N + 1))
    _FX_NAME="$1-$$-$_FX_N"
}

# fx_repo <dir>: a normal repository with a README and one commit, so
# <dir>/.git is a directory.
fx_repo() {
    local dir="$1"
    mkdir -p "$dir" || return 1
    _fx_run init -q "$dir" || return 1
    printf '# fixture repo\n' > "$dir/README" || return 1
    _fx_run -C "$dir" add README || return 1
    _fx_run -C "$dir" commit -q -m 'Initial commit' || return 1
}

# fx_bare_repo <dir>: a bare repository containing one commit, built by
# cloning a throwaway normal repo created under "$FX_ROOT".
fx_bare_repo() {
    local bare_dir="$1" src
    _fx_unique bare-src
    src="$FX_ROOT/$_FX_NAME"
    fx_repo "$src" || return 1
    _fx_run clone -q --bare "$src" "$bare_dir" || return 1
    rm -rf "$src"
}

# fx_worktree <main_repo_dir> <worktree_dir>: add <worktree_dir> to
# <main_repo_dir> on a unique new branch. The gitdir paths in <worktree_dir>/.git
# are absolute (git's default).
fx_worktree() {
    local main_dir="$1" wt_dir="$2"
    _fx_unique wt
    _fx_run -C "$main_dir" worktree add -q -b "$_FX_NAME" "$wt_dir" || return 1
}

# fx_worktree_relative <main_repo_dir> <worktree_dir>: same, but the .git file
# and commondir use relative paths (needs git >= 2.47: --relative-paths).
fx_worktree_relative() {
    local main_dir="$1" wt_dir="$2"
    _fx_unique wt
    _fx_run -C "$main_dir" worktree add -q --relative-paths -b "$_FX_NAME" "$wt_dir" || return 1
}

# fx_bare_worktree <bare_repo_dir> <worktree_dir>: add a worktree to a bare
# repository on a unique new branch.
fx_bare_worktree() {
    local bare_dir="$1" wt_dir="$2"
    _fx_unique wt
    _fx_run -C "$bare_dir" worktree add -q -b "$_FX_NAME" "$wt_dir" || return 1
}

# fx_submodule <super_repo_dir> <subpath>: create a source repo under
# "$FX_ROOT", add it as a submodule at <super_repo_dir>/<subpath>, and commit
# in the superproject. <super_repo_dir> must already be a repo with at least
# one commit (fx_repo). Afterwards <super>/<subpath>/.git is a file pointing
# at ../.git/modules/<subpath>.
fx_submodule() {
    local super_dir="$1" subpath="$2" src
    _fx_unique sub-src
    src="$FX_ROOT/$_FX_NAME"
    fx_repo "$src" || return 1
    _fx_run -C "$super_dir" submodule add --quiet "$src" "$subpath" || return 1
    _fx_run -C "$super_dir" commit -q -m "Add submodule $subpath" || return 1
}

# fx_gitfile <project_dir> <gitdir_text>: make <project_dir>/.git a regular
# file containing exactly "gitdir: <gitdir_text>" plus a newline, replacing
# any existing .git. Simulates an attacker-written .git file.
fx_gitfile() {
    local project_dir="$1" gitdir_text="$2"
    mkdir -p "$project_dir" || return 1
    rm -rf "$project_dir/.git"
    printf 'gitdir: %s\n' "$gitdir_text" > "$project_dir/.git" || return 1
}

# fx_fake_worktree_inside <project_dir>: forge a plausible worktree structure
# inside <project_dir>: fake/.git with HEAD ("ref: refs/heads/main"), objects/
# and refs/ directories, and fake/.git/worktrees/x/ holding a gitdir file
# whose content is "<project_dir>/.git" and a commondir file containing
# "../..". Then <project_dir>/.git is written as a file
# "gitdir: <project_dir>/fake/.git/worktrees/x". Simulates a forged worktree
# structure placed inside the project.
fx_fake_worktree_inside() {
    local project_dir="$1" fake_git
    mkdir -p "$project_dir" || return 1
    fake_git="$project_dir/fake/.git"
    mkdir -p "$fake_git/objects" "$fake_git/refs" "$fake_git/worktrees/x" || return 1
    printf 'ref: refs/heads/main\n' > "$fake_git/HEAD" || return 1
    printf '%s\n' "$project_dir/.git" > "$fake_git/worktrees/x/gitdir" || return 1
    printf '../..\n' > "$fake_git/worktrees/x/commondir" || return 1
    printf 'gitdir: %s\n' "$fake_git/worktrees/x" > "$project_dir/.git" || return 1
}

# fx_home_layout: populate "$FX_HOME" with the layout a hostile-worktree test
# wants to see rejected: .config/git, .config/gh/hosts.yml (dummy text), .ssh
# (chmod 700), .kube/cache/discovery, and a normal repo at
# "$FX_HOME/workspace/other".
fx_home_layout() {
    mkdir -p "$FX_HOME/.config/git" || return 1
    mkdir -p "$FX_HOME/.config/gh" || return 1
    printf '# fixture gh hosts\n' > "$FX_HOME/.config/gh/hosts.yml" || return 1
    mkdir -p "$FX_HOME/.ssh" || return 1
    chmod 700 "$FX_HOME/.ssh" || return 1
    mkdir -p "$FX_HOME/.kube/cache/discovery" || return 1
    fx_repo "$FX_HOME/workspace/other" || return 1
}
