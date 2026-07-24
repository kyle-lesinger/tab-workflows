#!/usr/bin/env bash
# tab-workflows installer.
#
#   Clone + run:   git clone https://github.com/kyle-lesinger/tab-workflows.git
#                  cd tab-workflows && ./install.sh
#   One-liner:     curl -fsSL https://raw.githubusercontent.com/kyle-lesinger/tab-workflows/main/install.sh | bash
#
# What it does (idempotent, non-destructive):
#   1. symlinks tabs.zsh  -> ~/.zshrc.d/tabs.zsh   (so `git pull` updates the engine live)
#   2. ensures ~/.zshrc sources ~/.zshrc.d/*.zsh
#   3. copies workflow data -> ~/.config/tab-workflows/  (never clobbers your real pm.tabs / screens.conf)
set -euo pipefail

REPO_URL="https://github.com/kyle-lesinger/tab-workflows.git"
ZSHD="$HOME/.zshrc.d"
CONFIG_DIR="${TABS_DIR:-$HOME/.config/tab-workflows}"

# Resolve source: run-from-clone if tabs.zsh sits next to this script; else clone to a cache.
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
if [[ -f "$SELF_DIR/tabs.zsh" ]]; then
  SRC="$SELF_DIR"
else
  CACHE="$HOME/.local/share/tab-workflows"
  if [[ -d "$CACHE/.git" ]]; then
    echo "updating cached clone at $CACHE"
    git -C "$CACHE" pull --ff-only
  else
    mkdir -p "$(dirname "$CACHE")"
    echo "cloning $REPO_URL -> $CACHE"
    git clone --depth 1 "$REPO_URL" "$CACHE"
  fi
  SRC="$CACHE"
fi

# 1. Engine -> ~/.zshrc.d (symlink so a later `git pull` in the clone updates it live).
mkdir -p "$ZSHD"
ln -sf "$SRC/tabs.zsh" "$ZSHD/tabs.zsh"
echo "linked  $ZSHD/tabs.zsh -> $SRC/tabs.zsh"

# 2. Make sure ~/.zshrc loads ~/.zshrc.d/*.zsh.
ZSHRC="$HOME/.zshrc"
if [[ -f "$ZSHRC" ]] && grep -q '.zshrc.d' "$ZSHRC"; then
  echo "ok      ~/.zshrc already sources ~/.zshrc.d"
else
  {
    echo ""
    echo "# tab-workflows: load ~/.zshrc.d/*.zsh"
    echo 'for _f in "$HOME"/.zshrc.d/*.zsh(N); do source "$_f"; done; unset _f'
  } >> "$ZSHRC"
  echo "added   ~/.zshrc.d loader to $ZSHRC"
fi

# 3. Workflow data -> ~/.config/tab-workflows (don't destroy your real data).
mkdir -p "$CONFIG_DIR"
cp -f "$SRC/workflows/_template.tabs"       "$CONFIG_DIR/_template.tabs"
cp -f "$SRC/workflows/screens.conf.example" "$CONFIG_DIR/screens.conf.example"
if [[ -e "$CONFIG_DIR/pm.tabs" ]]; then
  echo "kept    existing $CONFIG_DIR/pm.tabs"
else
  cp "$SRC/workflows/pm.tabs" "$CONFIG_DIR/pm.tabs"
  echo "seeded  $CONFIG_DIR/pm.tabs"
fi
[[ -e "$CONFIG_DIR/screens.conf" ]] || echo "note    no screens.conf yet — run 'screen-detect' after reloading your shell"

cat <<'DONE'

✓ installed. Open a new terminal (or run:  source ~/.zshrc.d/tabs.zsh ), then:
    screen-detect     # map your monitors into screens.conf
    tabs ls           # list workflows
    pm                # open the pm workspace  (run pm again to close it)
DONE
