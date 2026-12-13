#!/bin/zsh
# Publishes a new version on GitHub. Installed copies of ebieb then show the update button.
# Usage: scripts/release.sh 1.2.0 "Wat er nieuw is"
set -e
cd "${0:A:h:h}"
version="$1" notes="$2"
[[ "$version" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' && -n "$notes" ]] || { echo 'Usage: scripts/release.sh 1.2.0 "Wat er nieuw is"'; exit 1; }
[[ "$(git branch --show-current)" == main ]] || { echo "Release from main."; exit 1; }
[[ -z "$(git status --porcelain)" ]] || { echo "Commit your changes first."; exit 1; }
git fetch -q origin main
[[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || { echo "Push main first."; exit 1; }
scripts/test.sh
UNIVERSAL=1 scripts/build.sh "$version"
ditto -c -k --keepParent build/ebieb.app build/ebieb.zip
gh release create "v$version" build/ebieb.zip --title "ebieb $version" --notes "$notes" --target "$(git rev-parse HEAD)"
