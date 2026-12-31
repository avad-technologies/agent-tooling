#!/bin/bash

set -euo pipefail

disk_image=${1:-}
if [[ ! -f "$disk_image" || "$disk_image" != *.dmg ]]; then
  printf 'Usage: verify-dmg.sh /path/to/Agent-Tooling.dmg\n' >&2
  exit 64
fi

hdiutil verify "$disk_image"
mount_root=$(mktemp -d "${TMPDIR:-/tmp}/agent-tooling-dmg-check.XXXXXX")
mounted=false
cleanup() {
  local attempt
  if [[ "$mounted" == true ]]; then
    # The resource verifier can leave the volume briefly busy on macOS.
    # Retry only this mount and report failure before announcing success.
    for attempt in 1 2 3; do
      if hdiutil detach "$mount_root" -quiet; then
        mounted=false
        break
      fi
      if ((attempt < 3)); then sleep "$attempt"; fi
    done
    if [[ "$mounted" == true ]]; then
      printf 'Could not detach the verified image at %s\n' "$mount_root" >&2
      return 1
    fi
  fi
  rmdir "$mount_root"
}
trap cleanup EXIT

hdiutil attach "$disk_image" -readonly -noautoopen -nobrowse -mountpoint "$mount_root" -quiet
mounted=true
app="$mount_root/Agent Tooling.app"
test -d "$app"
test -L "$mount_root/Applications"
test "$(readlink "$mount_root/Applications")" = /Applications
test -x "$app/Contents/Helpers/agent-tooling"
test -x "$app/Contents/Helpers/agent-tooling-mcp"
test -s "$app/Contents/Resources/LICENSE.txt"
codesign --verify --deep --strict "$app"
"$app/Contents/MacOS/AgentTooling" --verify-resources
trap - EXIT
cleanup
printf 'Verified disk image and packaged app: %s\n' "$disk_image"
