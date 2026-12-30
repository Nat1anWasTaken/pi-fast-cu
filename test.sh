#!/bin/sh
# Tests of the parts that need no Mac app and no permission.
set -eu
cd "$(dirname "$0")"
out=$(mktemp -d); trap 'rm -rf "$out"' EXIT
swiftc native/helper/Page.swift native/helper/Keys.swift native/tests/main.swift -o "$out/tests"
"$out/tests"
