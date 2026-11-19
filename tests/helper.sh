#!/usr/bin/env bash
set -euo pipefail

# The test installs a copy of itself as the fake nix executable.
if [[ ${0##*/} == nix ]]; then
    printf '%s\0' "${NIXPKGS_ALLOW_UNFREE:-}" "$@" > "$NIX_RUNNER_TEST_TRACE"
    case "${3:-}" in
        search)
            printf '{"legacyPackages.x86_64-linux.helix":{"pname":"helix"}}\n'
            printf 'evaluation warning: hidden\n' >&2
            ;;
        eval) printf 'helix' ;;
        run)
            if [[ ${NIX_RUNNER_TEST_EXIT:-0} != 0 ]]; then
                printf 'error: simulated Nix failure\n' >&2
            fi
            ;;
    esac
    exit "${NIX_RUNNER_TEST_EXIT:-0}"
fi
if [[ ${0##*/} == notify-send ]]; then
    printf '%s\n' "$@" > "$NIX_RUNNER_TEST_NOTIFICATION"
    exit 0
fi

repo=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
helper="$repo/nix-package-runner.sh"
test_dir=$(mktemp -d)
trap 'rm -rf -- "$test_dir"' EXIT
for fake in nix notify-send; do
    cp -- "$repo/tests/helper.sh" "$test_dir/$fake"
    chmod +x "$test_dir/$fake"
done
export PATH="$test_dir:$PATH"
export NIX_RUNNER_TEST_TRACE="$test_dir/trace"
export NIX_RUNNER_TEST_NOTIFICATION="$test_dir/notification"
export XDG_STATE_HOME="$test_dir/state with space"
unset NIXPKGS_ALLOW_UNFREE NIX_PACKAGE_RUNNER_ALLOW_UNFREE NIX_RUNNER_TEST_EXIT

fail() {
    printf 'FAIL: %s\n' "$*" >&2
    exit 1
}

assert_call() {
    local unfree="$1" index
    shift
    local -a actual expected=("$unfree" --extra-experimental-features 'nix-command flakes' "$@")
    mapfile -d '' -t actual < "$NIX_RUNNER_TEST_TRACE"
    [[ ${#actual[@]} == "${#expected[@]}" ]] || fail "unexpected Nix argument count for $*"
    for index in "${!expected[@]}"; do
        [[ ${actual[index]} == "${expected[index]}" ]] || fail "argument $index: '${actual[index]}' != '${expected[index]}'"
    done
}

github='github:t8y2/dbx/v0.6.42'
https="git+https://forge.example/team/tool.git?ref=refs/tags/V1&dir=tool's#NamedApp"
for ref in "$github" "$github#dbx-desktop" "$https"; do
    "$helper" run-ref "$ref"
    assert_call '' run "$ref"
    "$helper" --allow-unfree run-ref "$ref"
    assert_call 1 run --impure "$ref"

    : > "$NIX_RUNNER_TEST_TRACE"
    printed=$("$helper" print-run-ref "$ref")
    [[ ! -s $NIX_RUNNER_TEST_TRACE ]] || fail 'printing a command invoked Nix'
    sh -c "$printed"
    assert_call '' run "$ref"

    : > "$NIX_RUNNER_TEST_TRACE"
    printed=$("$helper" --allow-unfree print-run-ref "$ref")
    [[ ! -s $NIX_RUNNER_TEST_TRACE ]] || fail 'printing a command invoked Nix'
    sh -c "$printed"
    assert_call 1 run --impure "$ref"
done

reject_ref() {
    local status=0
    : > "$NIX_RUNNER_TEST_TRACE"
    "$helper" run-ref "$@" >/dev/null 2>&1 || status=$?
    [[ $status == 64 && ! -s $NIX_RUNNER_TEST_TRACE ]] || fail "invalid reference was not rejected: $*"
}

reject_ref
reject_ref ''
reject_ref 'github:t8y2'
reject_ref 'git+https://forge.example/'
reject_ref 'git+https://user:password@forge.example/repo'
reject_ref "$github#"
reject_ref "$github?#dbx-desktop"
reject_ref "$github#app#extra"
reject_ref "${github} --impure"
reject_ref '--impure' "$github"
reject_ref "$github" '--' '--help'

status=0
output=$(NIX_RUNNER_TEST_EXIT=23 "$helper" run-ref-wait "$https" </dev/null 2>&1) || status=$?
[[ $status == 23 && $output == *'error: simulated Nix failure'* && $output == *'[exit 23]'* ]] || fail 'terminal launch did not retain the Nix error and status'
assert_call '' run "$https"
"$helper" --allow-unfree run-ref-wait "$https" </dev/null >/dev/null 2>&1
assert_call 1 run --impure "$https"

log="$XDG_STATE_HOME/nix-package-runner/last-flake.log"
status=0
NIX_RUNNER_TEST_EXIT=23 "$helper" --allow-unfree run-ref-logged "$https" || status=$?
assert_call 1 run --impure "$https"
output=$(<"$log")
[[ $status == 23 && $output == *'error: simulated Nix failure'* && $output == *'[exit 23]'* ]] || fail 'background launch did not log the error and status'
output=$(<"$NIX_RUNNER_TEST_NOTIFICATION")
[[ $output == *'Flake exited with status 23'* && $output == *"$log"* && $output == *'&amp;dir='* ]] || fail 'failure notification is missing its exit status or log path'

: > "$NIX_RUNNER_TEST_NOTIFICATION"
"$helper" run-ref-logged "$github"
assert_call '' run "$github"
output=$(<"$log")
[[ $output == *"$github"* && $output == *'[exit 0]'* && $output != *'simulated Nix failure'* && ! -s $NIX_RUNNER_TEST_NOTIFICATION ]] || fail 'success did not replace the log or sent a spurious notification'

output=$("$helper" --allow-unfree search helix 2>&1)
[[ $output == '{"legacyPackages.x86_64-linux.helix":{"pname":"helix"}}' ]] || fail 'search output or warning filter changed'
assert_call 1 search --quiet --json -- nixpkgs helix

[[ $("$helper" --allow-unfree resolve nixpkgs helix) == helix ]] || fail 'resolve output changed'
assert_call 1 eval --raw 'nixpkgs#helix.meta.mainProgram'

"$helper" run nixpkgs helix
assert_call '' run 'nixpkgs#helix'
unstable=github:NixOS/nixpkgs/nixos-unstable
"$helper" --allow-unfree run "$unstable" helix
assert_call 1 run --impure "$unstable#helix"

printed=$("$helper" --allow-unfree print "$unstable" helix)
sh -c "$printed"
assert_call 1 shell --impure "$unstable#helix"
printf 'Helper tests passed.\n'
