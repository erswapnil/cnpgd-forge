#!/usr/bin/env sh
# Installs cnpgd-forge into ~/.local/bin (no sudo needed).
# This repository is private, so it is fetched with git using YOUR GitHub login
# (gh auth login, or an SSH key / credential helper that can read the repo).
#
#   git clone https://github.com/erswapnil/cnpgd-forge.git && sh cnpgd-forge/install.sh
#
# Optional: CNPGD_FORGE_REF=v1.0.0 sh install.sh   (install a specific version)
set -eu

REPO="${CNPGD_FORGE_REPO:-https://github.com/erswapnil/cnpgd-forge.git}"
REF="${CNPGD_FORGE_REF:-}"
DEST="${CNPGD_FORGE_DIR:-$HOME/.local/bin}"

here="$(cd "$(dirname "$0")" 2>/dev/null && pwd || true)"
if [ -n "$here" ] && [ -f "$here/cnpgd-forge.sh" ]; then
  src="$here/cnpgd-forge.sh"
else
  tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
  if [ -n "$REF" ]; then
    git clone --depth 1 --quiet --branch "$REF" "$REPO" "$tmp/repo"
  else
    git clone --depth 1 --quiet "$REPO" "$tmp/repo"
  fi
  src="$tmp/repo/cnpgd-forge.sh"
fi

mkdir -p "$DEST"
cp "$src" "$DEST/cnpgd-forge"
chmod +x "$DEST/cnpgd-forge"
echo "Installed: $DEST/cnpgd-forge"
"$DEST/cnpgd-forge" --version

case ":$PATH:" in
  *":$DEST:"*) ;;
  *) echo ""
     echo "Add it to your PATH to run 'cnpgd-forge' from anywhere:"
     echo "  export PATH=\"$DEST:\$PATH\"     # add to ~/.zshrc or ~/.bashrc to keep it" ;;
esac
