#!/bin/sh
# Builds the helper and the cursor into bin/. UNIVERSAL=1 for Apple silicon and Intel in one file, as published.
set -eu
cd "$(dirname "$0")"
out=${1:-bin}
mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
if [ "${UNIVERSAL:-}" = 1 ]; then archs="arm64 x86_64"; else archs=$(uname -m); fi
one() { # name, sources...
  name=$1; shift
  for arch in $archs; do swiftc -O -whole-module-optimization -target "$arch-apple-macos14.0" "$@" -o "$work/$name-$arch" & done
}
one fastcu native/helper/*.swift
one cursor native/cursor/main.swift
wait
for name in fastcu cursor; do
  set --
  for arch in $archs; do set -- "$@" "$work/$name-$arch"; done
  lipo -create "$@" -output "$out/$name.new"
  codesign --force --sign - "$out/$name.new" 2>/dev/null
  mv "$out/$name.new" "$out/$name"
done
