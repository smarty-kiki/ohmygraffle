#!/usr/bin/env bash
set -euo pipefail

if command -v omg >/dev/null 2>&1; then
  command -v omg
  exit 0
fi

# Allow building from a local OhMyGraffle checkout (e.g. OMG_REPO_ROOT=/path/to/ohmygraffle).
ROOT="${OMG_REPO_ROOT:-}"
if [[ -z "$ROOT" ]]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  CANDIDATE="$(cd "$SCRIPT_DIR/../../.." 2>/dev/null && pwd || true)"
  if [[ -d "$CANDIDATE/Core" ]]; then
    ROOT="$CANDIDATE"
  fi
fi

if [[ -n "$ROOT" && -d "$ROOT/Core" ]]; then
  echo "omg not found in PATH; building from $ROOT/Core ..." >&2
  (cd "$ROOT/Core" && swift build -c release --product omg >&2)
  BIN_DIR="$(cd "$ROOT/Core" && swift build -c release --show-bin-path)"
  if [[ -x "$BIN_DIR/omg" ]]; then
    echo "$BIN_DIR/omg"
    exit 0
  fi
fi

echo "omg not found. Install the OhMyGraffle release CLI into PATH, or build with: cd Core && swift build -c release --product omg" >&2
exit 1
