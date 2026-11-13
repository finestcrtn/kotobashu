#!/usr/bin/env bash
set -euo pipefail

cat <<'EOF'
macOS engine bundle is not available yet.

The Windows and Linux engine bundles are published as GitHub Release assets.
The macOS developer must supply the known-good macOS engine archive, verify its
architecture and dynamic libraries, upload it to the engine bundle release, and
update engines/engines.lock.json before this script can be completed.

See ENGINES.md and the latest commit message for the required macOS steps.
EOF
exit 1