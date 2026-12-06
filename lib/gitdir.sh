# shellcheck shell=bash
#
# Decide which git metadata directory, if any, the launcher may mount for a
# project whose .git is a *file* (a linked worktree or a submodule).
#
# The .git file lives inside the project, which the agent can write to, so its
# contents are untrusted. Without checks, a forged "gitdir:" line could make
# the launcher mount (read-write, with SELinux relabelling) any directory on
# the host. We only accept a target that git itself created for this project:
#
#   worktree:  <common>/worktrees/<name>/gitdir must point back at
#              <project>/.git, and <common> comes from the commondir file.
#              Mount <common> (git needs its objects, refs and config).
#   submodule: <super-gitdir>/modules/<path>/config must have core.worktree
#              pointing back at <project>. Mount only that module gitdir.
#
# In both cases the target must look like a git directory (HEAD, objects/,
# refs/), must not be inside the project (it is already mounted), must not
# contain the project, and must not be /, $HOME or any parent of $HOME.
# It also must not be inside (or contain) any other host directory the agent
# can write to, because a forged worktree there would pass every other check.
#
# Host git is only used as "git config --file ... --get", which parses a
# single file and never runs commands from it.

# validate_worktree_gitdir <project_dir> [agent_writable_dir...]
#   agent_writable_dir: other host directories mounted read-write into the
#   container (the project itself is always treated as one).
#   On success: prints the directory to mount on stdout and returns 0.
#   On rejection: prints the reason on stderr, nothing on stdout, returns 1.
validate_worktree_gitdir() {
    local proj dotgit gd target back common wt home_real writable
    local -a lines

    proj="$(realpath -e -- "$1" 2>/dev/null)" || {
        _gitdir_reject "$1" "project directory does not exist"
        return 1
    }
    dotgit="${proj}/.git"

    if [ -L "${dotgit}" ] || ! [ -f "${dotgit}" ]; then
        _gitdir_reject "${proj}" ".git is not a regular file"
        return 1
    fi
    if [ "$(wc -c <"${dotgit}")" -gt 4096 ]; then
        _gitdir_reject "${proj}" ".git file is too large"
        return 1
    fi

    # Exactly one line of the form "gitdir: <path>", no carriage returns.
    mapfile -t lines <"${dotgit}"
    if [ "${#lines[@]}" -ne 1 ] || [[ "${lines[0]}" == *$'\r'* ]] ||
        [[ "${lines[0]}" != "gitdir: "?* ]]; then
        _gitdir_reject "${proj}" ".git file is not a single 'gitdir: <path>' line"
        return 1
    fi
    gd="${lines[0]#gitdir: }"
    [[ "${gd}" == /* ]] || gd="${proj}/${gd}"
    gd="$(realpath -e -- "${gd}" 2>/dev/null)" || {
        _gitdir_reject "${proj}" "gitdir does not exist"
        return 1
    }
    if ! [ -d "${gd}" ]; then
        _gitdir_reject "${proj}" "gitdir is not a directory"
        return 1
    fi

    if [ "$(basename "$(dirname "${gd}")")" = worktrees ]; then
        # Linked worktree. The back-link may be relative to ${gd}.
        [ -f "${gd}/gitdir" ] && [ -f "${gd}/commondir" ] || {
            _gitdir_reject "${proj}" "worktree metadata is incomplete"
            return 1
        }
        back="$(head -n 1 -- "${gd}/gitdir")"
        [[ "${back}" == /* ]] || back="${gd}/${back}"
        back="$(realpath -e -- "${back}" 2>/dev/null)" || back=""
        if [ "${back}" != "${dotgit}" ]; then
            _gitdir_reject "${proj}" "worktree does not link back to this project"
            return 1
        fi
        common="$(head -n 1 -- "${gd}/commondir")"
        [[ "${common}" == /* ]] || common="${gd}/${common}"
        common="$(realpath -e -- "${common}" 2>/dev/null)" || common=""
        if [ -z "${common}" ] || [ "${common}" != "$(realpath -e -- "${gd}/../..")" ]; then
            _gitdir_reject "${proj}" "commondir does not match the worktree location"
            return 1
        fi
        target="${common}"
    elif [[ "${gd}" == */modules/* ]] && [ -f "${gd}/config" ]; then
        # Submodule. core.worktree is relative to ${gd}.
        wt="$(GIT_CONFIG_NOSYSTEM=1 GIT_CONFIG_GLOBAL=/dev/null \
            git config --file "${gd}/config" --no-includes --get core.worktree 2>/dev/null)" || wt=""
        [ -n "${wt}" ] && [[ "${wt}" != /* ]] && wt="${gd}/${wt}"
        wt="$(realpath -e -- "${wt:-/nonexistent}" 2>/dev/null)" || wt=""
        if [ "${wt}" != "${proj}" ]; then
            _gitdir_reject "${proj}" "submodule does not link back to this project"
            return 1
        fi
        target="${gd}"
    else
        _gitdir_reject "${proj}" "gitdir is neither a worktree nor a submodule"
        return 1
    fi

    if ! [ -f "${target}/HEAD" ] || ! [ -d "${target}/objects" ] || ! [ -d "${target}/refs" ]; then
        _gitdir_reject "${proj}" "${target} does not look like a git directory"
        return 1
    fi
    case "${target}/" in
    "${proj}/"*)
        _gitdir_reject "${proj}" "${target} is inside the project"
        return 1
        ;;
    esac
    case "${proj}/" in
    "${target}/"*)
        _gitdir_reject "${proj}" "${target} contains the project"
        return 1
        ;;
    esac
    # Check both $HOME and the passwd home, so an empty or odd $HOME can't
    # switch this check off.
    for home_real in "${HOME:-}" "$(getent passwd "$(id -u)" | cut -d: -f6)"; do
        [ -n "${home_real}" ] || continue
        home_real="$(realpath -e -- "${home_real}" 2>/dev/null)" || continue
        case "${home_real}/" in
        "${target%/}/"*)
            _gitdir_reject "${proj}" "refusing to mount ${target} (/, \$HOME or a parent of it)"
            return 1
            ;;
        esac
    done
    case "${target}" in
    / | "")
        _gitdir_reject "${proj}" "refusing to mount /"
        return 1
        ;;
    esac

    # The back-link and commondir checks only prove the metadata is
    # consistent, not who wrote it: the agent could forge a complete worktree
    # in any host directory it can write to. So refuse targets inside, equal
    # to, or containing any such directory (passed by the launcher).
    for writable in "${@:2}"; do
        writable="$(realpath -e -- "${writable}" 2>/dev/null)" || continue
        case "${target}/" in
        "${writable}/"*)
            _gitdir_reject "${proj}" "${target} is inside ${writable}, which the agent can write to"
            return 1
            ;;
        esac
        case "${writable}/" in
        "${target}/"*)
            _gitdir_reject "${proj}" "${target} contains ${writable}, which the agent can write to"
            return 1
            ;;
        esac
    done

    printf '%s\n' "${target}"
}

_gitdir_reject() {
    printf 'claude-container: not mounting git metadata for %s: %s\n' "$1" "$2" >&2
}
