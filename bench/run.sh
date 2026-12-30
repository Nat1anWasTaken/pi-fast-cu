#!/bin/sh
# bench/run.sh "<task>": one task through pi with only this extension. PI_ARGS adds arguments, such as --model or -e for a
# provider that comes from an extension; LIMIT is the longest it may take, in seconds.
here=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck disable=SC2086
exec perl -e 'alarm shift; exec @ARGV' "${LIMIT:-60}" pi -p --no-session -ne -nc -ns --no-mcp --tools mac ${PI_ARGS:-} -e "$here/src/index.ts" --mode json "$1" </dev/null
