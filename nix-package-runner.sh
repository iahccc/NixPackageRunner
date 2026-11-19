#!/usr/bin/env bash

set -euo pipefail

allow_unfree="${NIX_PACKAGE_RUNNER_ALLOW_UNFREE:-0}"
local_locked_flake_ref="__LOCAL_LOCKED_NIXPKGS__"
readonly -a nix_cli=(nix --extra-experimental-features 'nix-command flakes')

run_nix_eval() {
    if [[ "${allow_unfree}" == "1" ]]; then
        NIXPKGS_ALLOW_UNFREE=1 "${nix_cli[@]}" eval "$@"
    else
        "${nix_cli[@]}" eval "$@"
    fi
}

run_nix_search() {
    if [[ "${allow_unfree}" == "1" ]]; then
        NIXPKGS_ALLOW_UNFREE=1 exec "${nix_cli[@]}" search --quiet "$@"
    else
        exec "${nix_cli[@]}" search --quiet "$@"
    fi
}

run_nix_run() {
    local mode="$1"
    shift

    local -a args=("${nix_cli[@]}" run)
    if [[ "${allow_unfree}" == "1" ]]; then
        args=(env NIXPKGS_ALLOW_UNFREE=1 "${args[@]}" --impure)
    fi
    args+=("$@")

    case "${mode}" in
        print-run-ref) print_shell_command "${args[@]}" ;;
        run-wait|run-ref-wait) run_and_wait "${args[@]}" ;;
        run-ref-logged) run_ref_logged "$1" "${args[@]}" ;;
        run|run-ref) exec "${args[@]}" ;;
    esac
}

resolve_local_locked_nixpkgs() {
    local lock_file="/etc/nixos/flake.lock"
    local flake_ref=""

    if [[ ! -r "${lock_file}" ]]; then
        printf 'nixpkgs\n'
        return 0
    fi

    if ! command -v jq >/dev/null 2>&1; then
        printf 'nixpkgs\n'
        return 0
    fi

    flake_ref="$(
        jq -r '
            .nodes as $nodes
            | .nodes.root.inputs.nixpkgs as $nixpkgs
            | $nodes[$nixpkgs].locked as $locked
            | if ($locked.type == "github"
                and ($locked.owner // "") != ""
                and ($locked.repo // "") != ""
                and ($locked.rev // "") != "")
              then "github:\($locked.owner)/\($locked.repo)/\($locked.rev)"
              else empty
              end
        ' "${lock_file}" 2>/dev/null || true
    )"

    if [[ -z "${flake_ref}" || "${flake_ref}" == "null" ]]; then
        printf 'nixpkgs\n'
        return 0
    fi

    printf '%s\n' "${flake_ref}"
}

resolve_flake_ref() {
    local flake_ref="${1:-}"

    if [[ -z "${flake_ref}" || "${flake_ref}" == "nixpkgs" ]]; then
        printf 'nixpkgs\n'
        return 0
    fi

    if [[ "${flake_ref}" == "${local_locked_flake_ref}" ]]; then
        resolve_local_locked_nixpkgs
        return 0
    fi

    printf '%s\n' "${flake_ref}"
}

resolve_main_program() {
    local flake_ref="${1:-}"
    local attr_path="${2:-}"
    local fallback_pname="${3:-}"
    local main_program=""
    local resolved_flake_ref=""

    if [[ -z "${attr_path}" ]]; then
        echo "missing attr path" >&2
        return 64
    fi

    resolved_flake_ref="$(resolve_flake_ref "${flake_ref}")"

    main_program="$(run_nix_eval --raw "${resolved_flake_ref}#${attr_path}.meta.mainProgram" 2>/dev/null || true)"
    if [[ -z "${main_program}" || "${main_program}" == "null" ]]; then
        main_program="$(run_nix_eval --raw "${resolved_flake_ref}#${attr_path}.pname" 2>/dev/null || true)"
    fi
    if [[ -z "${main_program}" || "${main_program}" == "null" ]]; then
        main_program="${fallback_pname}"
    fi
    if [[ -z "${main_program}" || "${main_program}" == "null" ]]; then
        main_program="${attr_path##*.}"
    fi

    printf '%s\n' "${main_program}"
}

print_shell_command() {
    local word separator=""
    for word in "$@"; do
        if [[ "${word}" =~ ^[a-zA-Z0-9_./:=+-]+$ ]]; then
            printf '%s%s' "${separator}" "${word}"
        else
            printf "%s'%s'" "${separator}" "${word//\'/\'\\\'\'}"
        fi
        separator=" "
    done
    printf '\n'
}

build_command() {
    local flake_ref="${1:-}"
    local attr_path="${2:-}"
    local resolved_flake_ref

    resolved_flake_ref="$(resolve_flake_ref "${flake_ref}")"
    if [[ "${allow_unfree}" == "1" ]]; then
        print_shell_command NIXPKGS_ALLOW_UNFREE=1 "${nix_cli[@]}" shell --impure "${resolved_flake_ref}#${attr_path}"
    else
        print_shell_command "${nix_cli[@]}" shell "${resolved_flake_ref}#${attr_path}"
    fi
}

search_packages() {
    local query="${1:-}"

    if [[ -z "${query}" ]]; then
        printf '{}\n'
        return 0
    fi

    # Replace the helper so stopping the launcher process also stops Nix.
    run_nix_search --json -- nixpkgs "${query}" 2> >(sed '/^evaluation warning:/d' >&2)
}

run_and_wait() {
    local status=0

    "$@" || status=$?
    printf '\n[exit %s] Press Enter to close...' "${status}" >&2
    IFS= read -r _ || true
    return "${status}"
}

run_ref_logged() {
    local installable="$1"
    shift

    local log_dir="${XDG_STATE_HOME:-${HOME}/.local/state}/nix-package-runner"
    local log_file="${log_dir}/last-flake.log"
    local status=0 log_temp details="${installable}"

    if (umask 077; mkdir -p -- "${log_dir}") && log_temp=$(mktemp -- "${log_dir}/.flake.XXXXXX"); then
        {
            # Publish the open file atomically so simultaneous launches never mix output.
            if ! mv -fT -- "${log_temp}" "${log_file}"; then
                rm -f -- "${log_temp}"
            fi
            printf '$ '
            print_shell_command "$@"
            "$@" || status=$?
            printf '\n[exit %s]\n' "${status}"
            if [[ "${log_file}" -ef /dev/fd/1 ]]; then
                details+=$'\n'"${log_file}"
            fi
        } >"${log_temp}" 2>&1
    else
        "$@" || status=$?
    fi

    if ((status != 0)) && command -v notify-send >/dev/null 2>&1; then
        details=${details//&/\&amp;}
        details=${details//</\&lt;}
        details=${details//>/\&gt;}
        notify-send --app-name='Nix Package Runner' -- \
            "Flake exited with status ${status}" "${details}" || true
    fi
    return "${status}"
}

run_package() {
    local mode="$1"
    local flake_ref="${2:-}"
    local attr_path="${3:-}"
    local resolved_flake_ref

    resolved_flake_ref="$(resolve_flake_ref "${flake_ref}")"
    run_nix_run "${mode}" "${resolved_flake_ref}#${attr_path}"
}

is_flake_installable() {
    local installable="$1"
    local flake="${installable%%#*}"
    local base="${flake%%\?*}"
    local github='^github:[^/]+/[^/]+(/[^/]+)*$'
    local https='^git\+https://[^/@]+/[^/]+(/[^/]+)*/?$'

    [[ ! "${installable}" =~ [[:space:][:cntrl:]] && "${installable}" != *\# &&
       "${installable}" != *\#*\#* && "${flake}" != *\? &&
       ( "${base}" =~ ${github} || "${base}" =~ ${https} ) ]]
}

handle_ref() {
    local mode="$1"
    shift

    if [[ "$#" -ne 1 ]] || ! is_flake_installable "$1"; then
        echo 'Expected one github:owner/repo or git+https://host/repo Flake reference.' >&2
        return 64
    fi

    run_nix_run "${mode}" "$1"
}

usage() {
    cat <<'EOF'
usage:
  nix-package-runner.sh [--allow-unfree] search <query>
  nix-package-runner.sh [--allow-unfree] resolve <flakeRef> <attrPath> [fallbackPname]
  nix-package-runner.sh [--allow-unfree] print <flakeRef> <attrPath> [fallbackPname]
  nix-package-runner.sh [--allow-unfree] run <flakeRef> <attrPath> [fallbackPname]
  nix-package-runner.sh [--allow-unfree] run-wait <flakeRef> <attrPath> [fallbackPname]
  nix-package-runner.sh [--allow-unfree] run-ref <installable>
  nix-package-runner.sh [--allow-unfree] run-ref-wait <installable>
  nix-package-runner.sh [--allow-unfree] run-ref-logged <installable>
  nix-package-runner.sh [--allow-unfree] print-run-ref <installable>
EOF
}

main() {
    while [[ $# -gt 0 ]]; do
        case "${1}" in
            --allow-unfree)
                allow_unfree=1
                shift
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                break
                ;;
        esac
    done

    local command="${1:-}"
    shift || true

    case "${command}" in
        search)
            search_packages "$@"
            ;;
        resolve)
            resolve_main_program "$@"
            ;;
        print)
            build_command "$@"
            ;;
        run|run-wait)
            run_package "${command}" "$@"
            ;;
        run-ref|run-ref-wait|run-ref-logged|print-run-ref)
            handle_ref "${command}" "$@"
            ;;
        *)
            usage >&2
            exit 64
            ;;
    esac
}

main "$@"
