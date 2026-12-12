#!/bin/bash
# Set up rbackup from this checkout:
#   1. make sure uv is available (set up through mise; otherwise it says what to install)
#   2. create config/config.yaml from the example if there is none
#   3. link rbackup into ~/.local/bin
#   4. link this repo's config/ folder to ~/.config/rbackup
#   5. run `rbackup validate`
#
# Safe to run again: links that already point here are left alone, and an
# existing real file or folder is never overwritten unless you pass --force
# (which moves it aside to <name>.bak-<timestamp>).
#
# Usage: ./install.sh [--force] [--skip-uv]
#   --force    replace an existing ~/.config/rbackup or ~/.local/bin/rbackup
#   --skip-uv  don't install uv (you manage it yourself)
#
# BIN_DIR and CONFIG_LINK can be set in the environment to link elsewhere.

set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
BIN_DIR="${BIN_DIR:-$HOME/.local/bin}"
CONFIG_LINK="${CONFIG_LINK:-$HOME/.config/rbackup}"

force=0
skip_uv=0
for arg in "$@"; do
  case "$arg" in
    --force) force=1 ;;
    --skip-uv) skip_uv=1 ;;
    -h|--help) sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "install.sh: unknown option: $arg" >&2; exit 2 ;;
  esac
done

say()  { printf '==> %s\n' "$*"; }
warn() { printf '!!  %s\n' "$*" >&2; }

# Link $1 -> $2, refusing to clobber anything that isn't already our link.
link() {
  local target="$1" link="$2"
  mkdir -p "$(dirname "$link")"
  if [ -L "$link" ]; then
    if [ "$(readlink "$link")" = "$target" ]; then
      say "$link already links to $target"
      return
    fi
    if [ "$force" -eq 0 ]; then
      warn "$link links to $(readlink "$link"), not $target. Rerun with --force to replace it."
      return 1
    fi
    rm "$link"
  elif [ -e "$link" ]; then
    if [ "$force" -eq 0 ]; then
      warn "$link already exists and isn't a link. Rerun with --force to move it aside."
      return 1
    fi
    local backup="$link.bak-$(date +%Y%m%d-%H%M%S)"
    mv "$link" "$backup"
    say "moved the existing $link to $backup"
  fi
  ln -s "$target" "$link"
  say "linked $link -> $target"
}

# --- rclone ------------------------------------------------------------------
if command -v rclone >/dev/null 2>&1; then
  say "rclone: $(rclone version | head -1)"
else
  warn "rclone isn't installed. See https://rclone.org/install/ (then run rclone config)"
fi

# --- uv ----------------------------------------------------------------------
if [ "$skip_uv" -eq 0 ]; then
  uv_ok=0
  if uv --version >/dev/null 2>&1; then
    say "uv: $(uv --version)"
    uv_ok=1
  elif command -v mise >/dev/null 2>&1; then
    # Prefer a uv that mise already has: it needs no download.
    installed="$(mise latest --installed uv 2>/dev/null || true)"
    if [ -n "$installed" ]; then
      say "setting the installed uv $installed as mise's global uv (mise use -g uv@$installed)"
      mise use -g "uv@$installed" && uv_ok=1
    else
      say "installing uv with mise (mise use -g uv@latest)"
      mise use -g uv@latest && uv_ok=1
    fi
    [ "$uv_ok" -eq 1 ] || warn "mise couldn't set up uv (see its error above)"
  fi
  if [ "$uv_ok" -eq 0 ]; then
    warn "uv is needed to run rbackup, and it couldn't be set up automatically."
    if command -v mise >/dev/null 2>&1; then
      warn "Install uv by hand, then rerun ./install.sh --skip-uv:"
      warn "  https://docs.astral.sh/uv/getting-started/installation/"
    else
      warn "Install one of these by hand, then rerun ./install.sh:"
      warn "  uv:   https://docs.astral.sh/uv/getting-started/installation/"
      warn "  mise: https://mise.jdx.dev/getting-started.html (install.sh then sets up uv)"
    fi
    exit 1
  fi
fi

# --- config ------------------------------------------------------------------
new_config=0
if [ -e "$REPO/config/config.yaml" ]; then
  say "using the existing config/config.yaml"
else
  cp "$REPO/config/config.example.yaml" "$REPO/config/config.yaml"
  new_config=1
  say "created config/config.yaml from the example; edit it for this machine"
fi

# --- links -------------------------------------------------------------------
chmod +x "$REPO/rbackup"
status=0
link "$REPO/rbackup" "$BIN_DIR/rbackup" || status=1
link "$REPO/config" "$CONFIG_LINK" || status=1

case ":$PATH:" in
  *":$BIN_DIR:"*) ;;
  *)
    warn "$BIN_DIR isn't on your PATH. Add it:"
    warn "  fish: fish_add_path $BIN_DIR"
    warn "  zsh:  echo 'export PATH=\"$BIN_DIR:\$PATH\"' >> ~/.zshrc"
    ;;
esac

# --- check -------------------------------------------------------------------
if [ "$status" -ne 0 ]; then
  warn "some links weren't created; see above"
  exit 1
fi

if uv --version >/dev/null 2>&1 || mise exec -- uv --version >/dev/null 2>&1; then
  say "checking the config"
  run_uv=(uv)
  uv --version >/dev/null 2>&1 || run_uv=(mise exec -- uv)
  "${run_uv[@]}" run --quiet --script "$REPO/rbackup" -c "$CONFIG_LINK/config.yaml" validate
  if [ "$new_config" -eq 1 ]; then
    say "done. Next: edit $REPO/config/config.yaml, then run rbackup plan"
  else
    say "done. Try: rbackup plan"
  fi
else
  warn "uv not found, so the config wasn't checked. Once uv works, run: rbackup validate"
fi
