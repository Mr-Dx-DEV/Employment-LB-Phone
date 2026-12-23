#!/bin/sh
# Builds the release ZIP from a committed revision (default: HEAD).
# Usage: sh scripts/package.sh [revision] [output.zip]
set -eu
cd "$(dirname "$0")/.."
rev="${1:-HEAD}"
out="${2:-neon_employment.zip}"
for f in LICENSE THIRD-PARTY-NOTICES.md web/dist/index.html; do
    git cat-file -e "$rev:$f" || { echo "missing in $rev: $f" >&2; exit 1; }
done
git archive --format=zip --prefix=neon_employment/ -o "$out" "$rev"
echo "wrote $out"
