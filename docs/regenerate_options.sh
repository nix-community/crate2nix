#!/usr/bin/env bash
# Regenerates the option reference of the docs from the option definitions,
# see options.nix.

set -Eeuo pipefail

top="$(readlink -f "$(dirname "$0")/..")"
page="$top/docs/src/content/docs/90_reference/30_options.md"

nix build --no-link --print-out-paths "$top#docs-options" | {
  read -r generated
  cp "$generated" "$page"
  chmod u+w "$page"
}
echo "Regenerated $page" >&2
