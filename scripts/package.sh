#!/bin/bash
# Swift Build's dependency parser treats ':' inside a source path as a separator.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ "$PWD" == *:* ]]; then
  exec swift "$@" --build-system native
fi
exec swift "$@"
