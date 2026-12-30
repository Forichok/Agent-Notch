#!/bin/sh
set -eu
exec /usr/bin/python3 -BI "$(/usr/bin/dirname "$0")/renew-mobile.command" --add "$@"
