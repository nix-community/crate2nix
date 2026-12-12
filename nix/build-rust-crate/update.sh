#!/usr/bin/env bash
#
# Maintains crate2nix's vendored copy of nixpkgs' buildRustCrate
# (pkgs/build-support/rust/build-rust-crate) in ./vendored.
#
#   ./vendored == upstream directory at the revision in ./upstream.json
#                 + the patches in ./patches/*.patch, applied in file name order
#
# Usage:
#
#   update.sh update [--force] [REV]
#                                Re-copy the upstream directory from nixpkgs
#                                revision REV (default: nixos-unstable), then
#                                apply ./patches. Updates ./upstream.json,
#                                ./COPYING and the revision in ./README.md.
#                                Refuses to overwrite changes in ./vendored
#                                that are not in ./patches, unless --force.
#   update.sh check              Check that ./vendored is exactly
#                                upstream + ./patches.
#   update.sh diff               Show the whole patch layer, i.e. the diff from
#                                the pristine upstream directory to ./vendored.
#   update.sh new-patch NAME     Record the changes in ./vendored that are not
#                                in ./patches yet as ./patches/NNNN-NAME.patch.
#
# See ./README.md for the policy.

set -Eeuo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
upstream_subdir="pkgs/build-support/rust/build-rust-crate"

die() {
  echo "$(basename "$0"): $*" >&2
  exit 1
}

usage() {
  sed -n '/^# Usage:/,/^# See/p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//' >&2
  exit 1
}

for tool in nix jq patch diff; do
  command -v "$tool" >/dev/null || die "needs '$tool' in PATH"
done

nix_cmd() {
  nix --extra-experimental-features "nix-command flakes" "$@"
}

work="$(mktemp -d)"
trap 'chmod -R u+w "$work" 2>/dev/null; rm -rf "$work"' EXIT

# Prints the store path of the nixpkgs source at revision $1 (fetching it if
# needed). If $2 is given, it is the expected narHash.
fetch_nixpkgs() {
  local rev="$1" expected_hash="${2:-}" json
  json="$(nix_cmd flake prefetch --json "github:NixOS/nixpkgs/$rev")"
  if [ -n "$expected_hash" ] && [ "$(jq -r .hash <<<"$json")" != "$expected_hash" ]; then
    die "narHash of nixpkgs $rev is $(jq -r .hash <<<"$json"), expected $expected_hash"
  fi
  echo "$json"
}

# Copies the pristine upstream directory of nixpkgs store path $1 to $2.
copy_upstream() {
  local src="$1/$upstream_subdir" dest="$2"
  [ -d "$src" ] || die "$src does not exist"
  rm -rf "$dest"
  cp -r "$src" "$dest"
  chmod -R u+w "$dest"
}

# Applies ./patches/*.patch to directory $1.
apply_patches() {
  local dir="$1" p
  shopt -s nullglob
  for p in "$here"/patches/*.patch; do
    echo "Applying $(basename "$p")" >&2
    patch --quiet --forward --no-backup-if-mismatch -p1 -d "$dir" <"$p" ||
      die "$(basename "$p") does not apply, fix it (see README.md)"
  done
  shopt -u nullglob
}

# Diffs directory $1 against $2 with paths a/... and b/..., as used by the
# patches. Returns 0 if they are the same, 1 if they differ, and fails
# otherwise.
diff_dirs() {
  local a="$1" b="$2" status=0
  rm -rf "$work/a" "$work/b"
  cp -r "$a" "$work/a"
  cp -r "$b" "$work/b"
  (cd "$work" && diff -ruN a b) >"$work/raw.diff" || status=$?
  [ "$status" -le 1 ] || die "diff failed"
  # Without time stamps, so that patches only change when their content does.
  # (With a literal tab: BSD sed, e.g. on macOS, doesn't know `\t`.)
  local tab=$'\t'
  sed -E "s/^(---|\\+\\+\\+) ([^$tab]*)$tab.*\$/\\1 \\2/" "$work/raw.diff"
  return "$status"
}

# Prints the changes in ./vendored that are not in ./patches. Returns 1 if
# there are any.
unrecorded_changes() {
  local dir
  dir="$(pristine)"
  apply_patches "$dir"
  diff_dirs "$dir" "$here/vendored"
}

current_rev() { jq -r .rev "$here/upstream.json"; }
current_hash() { jq -r .narHash "$here/upstream.json"; }

# Prints the path of a pristine upstream copy of the current revision.
pristine() {
  local store
  store="$(fetch_nixpkgs "$(current_rev)" "$(current_hash)" | jq -r .storePath)"
  copy_upstream "$store" "$work/pristine"
  echo "$work/pristine"
}

cmd="${1:-}"
[ $# -gt 0 ] && shift

case "$cmd" in
update)
  force=""
  if [ "${1:-}" = "--force" ]; then
    force=1
    shift
  fi
  [ $# -le 1 ] || usage
  ref="${1:-nixos-unstable}"
  if [ -z "$force" ] && ! unrecorded_changes >"$work/unrecorded.diff"; then
    cat "$work/unrecorded.diff"
    die "vendored/ has changes that are not in patches/ (diff above). Record them with 'new-patch NAME' or use 'update --force' to discard them."
  fi
  json="$(fetch_nixpkgs "$ref")"
  rev="$(jq -r .locked.rev <<<"$json")"
  store="$(jq -r .storePath <<<"$json")"
  hash="$(jq -r .hash <<<"$json")"
  echo "Vendoring $upstream_subdir from nixpkgs $rev" >&2
  copy_upstream "$store" "$work/new"
  apply_patches "$work/new"
  old_rev="$(current_rev)"
  rm -rf "$here/vendored"
  cp -r "$work/new" "$here/vendored"
  cp "$store/COPYING" "$here/COPYING"
  chmod u+w "$here/COPYING"
  jq -n --arg rev "$rev" --arg narHash "$hash" '{ rev: $rev, narHash: $narHash }' \
    >"$here/upstream.json"
  sed "s/$old_rev/$rev/g" "$here/README.md" >"$work/README.md"
  cat "$work/README.md" >"$here/README.md"
  echo "Done. Review the changes, then check the wiring in default.nix against" >&2
  echo "buildRustCrate in pkgs/top-level/all-packages.nix of nixpkgs $rev" >&2
  echo "and run the tests, see README.md." >&2
  ;;
check)
  [ $# -eq 0 ] || usage
  if ! unrecorded_changes >"$work/unrecorded.diff"; then
    cat "$work/unrecorded.diff"
    die "vendored/ differs from nixpkgs $(current_rev) + patches/ (diff above)"
  fi
  echo "vendored/ is nixpkgs $(current_rev) + $(find "$here/patches" -name '*.patch' | wc -l | tr -d ' ') patch(es)." >&2
  ;;
diff)
  [ $# -eq 0 ] || usage
  dir="$(pristine)"
  diff_dirs "$dir" "$here/vendored" || true
  ;;
new-patch)
  [ $# -eq 1 ] || usage
  name="$1"
  [[ "$name" =~ ^[A-Za-z0-9._-]+$ ]] || die "NAME may only contain letters, digits, '.', '_' and '-'"
  if unrecorded_changes >"$work/new.patch"; then
    die "no unrecorded changes in vendored/"
  fi
  last="$(cd "$here/patches" && find . -name '[0-9][0-9][0-9][0-9]-*.patch' | sed 's|^\./||' | sort | tail -n 1)"
  if [ -n "$last" ]; then
    next="$(printf '%04d' $((10#${last:0:4} + 1)))"
  else
    next="0001"
  fi
  out="$here/patches/$next-$name.patch"
  {
    echo "$name"
    echo ""
    echo "Describe the change and why it is needed here."
    echo "Upstream status: not proposed yet"
    echo ""
    cat "$work/new.patch"
  } >"$out"
  echo "Wrote $out, please edit its description." >&2
  ;;
*)
  usage
  ;;
esac
