# Nix Package Runner

A DankMaterialShell launcher plugin for searching nixpkgs and running packages or Git repository Flakes.

## Features

- Search nixpkgs packages using `nix search`
- Launch packages directly with `nix run`
- Run repository Flakes from GitHub or any Git host over HTTPS
- Run packages in terminal
- Copy `nix shell` commands for nixpkgs or `nix run` commands for repository Flakes
- Copy attribute paths
- Shared launch history for packages and repository Flakes
- Configurable trigger prefix
- Allow/unfree package support
- Local locked or latest unstable nixpkgs source

## Installation

```bash
mkdir -p ~/.config/DankMaterialShell/plugins
cd ~/.config/DankMaterialShell/plugins
git clone https://github.com/iahccc/NixPackageRunner.git
```

Then open DMS Settings → Plugins → Scan for Plugins, and enable Nix Package Runner.

## Dependencies

- `nix`
- `jq`
- `wl-clipboard`

## Usage

Open the DMS launcher and enter one of these queries:

```text
nix helix
nix run github:t8y2/dbx/v0.6.42
nix github:t8y2/dbx/v0.6.42
nix run git+https://github.com/t8y2/dbx.git?ref=refs/tags/v0.6.42#dbx-desktop
```

Replace the leading `nix` if you use a custom trigger. For repository runs, enter a single Flake reference without shell quotes. You can specify a tag, branch or revision, Nix URL parameters such as `ref`, `rev` and `dir`, and an optional `#output`. Without `#output`, Nix selects the default app or package. Extra command-line options and application arguments are not accepted in the launcher.

Press Enter to run the selected item, or open its context menu for terminal and copy actions. Use **Run in terminal** to see Nix prompts, build logs and errors. Enter only the trigger to view recent launches, including the exact repository references you ran.

The first launch may fetch or build software. For background Flake runs, follow the latest run with `tail -F "${XDG_STATE_HOME:-$HOME/.local/state}/nix-package-runner/last-flake.log"`. The log includes Nix output and the final exit status. If `notify-send` is available, a failed run also sends a desktop notification.

The plugin adds `--extra-experimental-features 'nix-command flakes'` to its Nix invocations and copied commands. Repository runs resolve the reference you enter. When **Allow unfree packages** is enabled, launches and copied commands set `NIXPKGS_ALLOW_UNFREE=1` and add `--impure`. Only run Flakes you trust, and do not paste credentials into references stored in history.

## Configuration

| Setting | Description | Default |
|---------|-------------|---------|
| Trigger | Prefix to activate the plugin | `nix` |
| Run in terminal by default | Open terminal for package runs | `false` |
| Allow unfree packages | Enable unfree support for nixpkgs actions and repository Flake runs | `true` |
| Run Source | nixpkgs source for launching packages and copying `nix shell` commands | `local_locked` |
| Max results | Number of search results | `8` |
| Terminal | Terminal command | `kitty` |
| Exec flag | Terminal exec flag | `-e` |

## Tests

Run `bash tests/helper.sh` to verify the helper with a fake `nix` executable. It does not fetch or build anything.

## Screenshot

![screenshot](screenshot.png)
