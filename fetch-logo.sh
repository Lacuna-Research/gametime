#!/usr/bin/env bash
# Downloads a team logo into GameTime's cache and prints the cached file's path.
#   fetch-logo.sh <cache-dir> <league>-<team>.png <https://a.espncdn.com/...>
# The logo goes in <cache-dir>/omarchy-gametime/logos/. Both of those folders
# must be real folders owned by this user, never symlinks. The download lands
# in a temporary file first; only a PNG within the size limit is renamed into
# place, and the rename replaces whatever has the logo's name rather than
# writing through it.
set -euo pipefail

max_bytes=300000

fail() {
  echo "fetch-logo: $*" >&2
  exit 1
}

[[ $# -eq 3 ]] || fail "usage: fetch-logo.sh <cache-dir> <league>-<team>.png <https-url>"
base=$1 name=$2 url=$3
[[ $base == /* ]] || fail "the cache dir must be an absolute path: $base"
[[ $name =~ ^[a-z0-9]+-[a-z0-9]+\.png$ ]] || fail "not a logo name: $name"
[[ $url == https://a.espncdn.com/* ]] || fail "the logo must come from https://a.espncdn.com/: $url"

# Moves into the folder named $1 inside the current folder, making it if it is
# missing. Refuses a symlink, a file, or a folder of another user, and checks
# the real path afterwards so a folder swapped in meanwhile is caught too.
enter() {
  local dir=$1 expected
  expected=$(pwd -P)/$dir
  if [[ ! -e $dir && ! -L $dir ]]; then
    mkdir -m 700 -- "$dir" || fail "cannot create $expected"
  fi
  [[ ! -L $dir ]] || fail "refusing a symlinked cache folder: $expected"
  [[ -d $dir && -O $dir ]] || fail "not a folder owned by $(id -un): $expected"
  cd -P -- "$dir"
  [[ $(pwd -P) == "$expected" ]] || fail "the cache folder moved while in use: $expected"
}

if [[ ! -e $base ]]; then
  mkdir -p -- "$base" || fail "cannot create $base"
fi
cd -P -- "$base" || fail "cannot enter $base"
[[ -O . ]] || fail "not a folder owned by $(id -un): $base"
enter omarchy-gametime
enter logos

tmp=$(mktemp .logo.XXXXXX)
trap 'rm -f -- "$tmp"' EXIT

# Without -L curl follows no redirect, so the logo can only come from $url.
curl -fsS --max-time 10 --max-filesize "$max_bytes" --proto =https -A omarchy-gametime -o "$tmp" -- "$url"

size=$(stat -c %s -- "$tmp")
((size > 0 && size <= max_bytes)) || fail "the download is $size bytes; expected 1 to $max_bytes"
signature=$(head -c 8 -- "$tmp" | od -An -tx1 | tr -d ' \n')
[[ $signature == 89504e470d0a1a0a ]] || fail "the download is not a PNG: $url"

chmod 600 -- "$tmp"
mv -fT -- "$tmp" "$name"
trap - EXIT
printf '%s\n' "$(pwd -P)/$name"
