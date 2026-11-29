#!/bin/zsh
# Makes a fresh, single-commit copy of the public files in a new folder, ready to push to a
# NEW public GitHub repository. It does not push anything.
#   scripts/export-public.sh ../bororea-public
# Leaves out: git history, the Windows version (not ready yet) and its brief, private notes
# (notes/: launch plans, legal-name research, support drafts), local files.
set -euo pipefail
git --version >/dev/null 2>&1 || export DEVELOPER_DIR=/Library/Developer/CommandLineTools
cd "$(dirname "$0")/.."
DEST="${1:?Usage: scripts/export-public.sh <empty folder>}"
[[ -e "$DEST" ]] && { echo "$DEST already exists; give an empty, new path."; exit 1; }
mkdir -p "$DEST"
git ls-files -co --exclude-standard -z | while IFS= read -r -d '' f; do
    case "$f" in
        windows/*|WINDOWS_PORT.md|notes/*|.signing-identity) continue ;;
    esac
    mkdir -p "$DEST/$(dirname "$f")"
    cp -p "$f" "$DEST/$f"
done
cd "$DEST"
git init -q -b main
git config user.name "Bororea"
git config user.email "356232131+bororea-1@users.noreply.github.com"
git add -A
git commit -q -m "Bororea Halo 1.3.0"
echo "Made $DEST with one commit by $(git log -1 --format='%an <%ae>')."
echo "Next (only when you've said go): create an empty public repo on GitHub, then"
echo "  git -C \"$DEST\" remote add origin https://github.com/bororea-1/bororea.git"
echo "  git -C \"$DEST\" push -u origin main"
