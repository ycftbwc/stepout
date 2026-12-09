#!/bin/sh
set -eu
HERE="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
exec "$HERE/stepout.x86_64" --rendering-driver opengl3 "$@"
