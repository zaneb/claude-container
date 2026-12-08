#!/bin/bash

set -e

print_usage() {
    printf 'Usage: %s [--rebuild] [--version VERSION]\n' "$(basename "${0}")" >&2
}

build_args=()
while [[ $# -gt 0 ]]; do
    case $1 in
    --help)
        print_usage
        exit 0
        ;;
    --rebuild)
        build_args+=(--no-cache)
        shift
        ;;
    --version)
        if [[ $# -lt 2 ]]; then
            printf 'Missing value for --version\n' >&2
            print_usage
            exit 2
        fi
        shift
        build_args+=(--build-arg VERSION="$1")
        shift
        ;;
    *)
        printf 'Invalid arg \"%s\"\n' "$1" >&2
        print_usage
        exit 2
        ;;
    esac
done

buildah build -t claude:latest --pull=newer --layers --build-arg UID="$(id -ru)" --build-arg GID="$(id -rg)" "${build_args[@]}" "$(dirname "${0}")"
