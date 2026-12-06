#!/usr/bin/env sh
# Installs cnpgd-forge into ~/.local/bin (no sudo needed).
#
#   curl -sSfL https://github.com/erswapnil/cnpgd-forge/raw/main/install.sh | sh
#
# Optional:
#   CNPGD_FORGE_REF=v1.0.0   install a specific tag instead of main
#   CNPGD_FORGE_DIR=/path    install somewhere other than ~/.local/bin
#
# Some corporate proxies silently stall raw.githubusercontent.com, so the download
# has short timeouts and falls back to `git clone`, which stays on github.com.
#
# If even the one-liner above hangs (the proxy stalls before this file arrives):
#   git clone https://github.com/erswapnil/cnpgd-forge.git && cd cnpgd-forge && ./install.sh
# or download cnpgd-forge.sh from the Releases page. See the README for details.
set -eu

REPO_SLUG="erswapnil/cnpgd-forge"
REF="${CNPGD_FORGE_REF:-main}"
DEST="${CNPGD_FORGE_DIR:-$HOME/.local/bin}"

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
here="$(cd "$(dirname "$0")" 2>/dev/null && pwd || true)"

if [ -n "$here" ] && [ -f "$here/cnpgd-forge.sh" ]; then
  src="$here/cnpgd-forge.sh"                       # run from a clone
elif curl --connect-timeout 10 --max-time 30 -sSfL \
       -o "$tmp/cnpgd-forge.sh" "https://raw.githubusercontent.com/$REPO_SLUG/$REF/cnpgd-forge.sh" 2>/dev/null; then
  src="$tmp/cnpgd-forge.sh"
else
  echo "Direct download failed or timed out; trying git clone..."
  git clone --depth 1 --quiet --branch "$REF" "https://github.com/$REPO_SLUG.git" "$tmp/repo"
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
