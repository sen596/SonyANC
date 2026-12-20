#!/usr/bin/env bash
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

echo "=== Running SonyANC Automated Test Suite ==="
if [[ "${FORCE_CLT_BUILD:-0}" != "1" ]] && xcrun --sdk macosx --show-sdk-platform-path >/dev/null 2>&1; then
    swift run SonyANCTestRunner
else
    "$REPO_ROOT/scripts/clt_build.sh" test
fi
