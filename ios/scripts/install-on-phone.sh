#!/bin/zsh
# Builds NETRIX and installs it on the iPhone plugged into this Mac.
# Works even when Xcode is too old to "Run" on the phone's iOS version
# (Xcode then calls the phone a "build-only device").
# Needs: Xcode signed in (Settings > Accounts), iPhone unlocked with Developer Mode on.
set -euo pipefail
cd "$(dirname "$0")/.."
# Use Apple's own tools only: a MacPorts/Homebrew rsync on PATH makes Xcode's upload hang forever.
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"

# Two builds at once corrupt Xcode's build database ("disk I/O error"), so allow one at a time.
LOCK=/tmp/netrix-build.lock
if ! mkdir "$LOCK" 2>/dev/null; then
  echo "Another NETRIX build is already running. Wait for it to finish, then try again."
  exit 1
fi
trap 'rmdir "$LOCK"' EXIT

# A real iPhone only: newer Xcode also lists simulators here (marked "simulated").
LIST=$(xcrun devicectl list devices 2>/dev/null | grep -v simulated)
pick() { { echo "$LIST" | grep -E "$1" | grep -oE '[0-9A-F]{8}-[0-9A-F]{4,16}(-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12})?' | head -1; } || true; }
DEVICE=$(pick '[[:space:]]connected[[:space:]]')
[[ -z "$DEVICE" ]] && DEVICE=$(pick '[[:space:]]available[[:space:]]')
if [[ -z "$DEVICE" ]] && echo "$LIST" | grep -q 'unavailable'; then
  echo "Your iPhone shows as unavailable. Plug it in with a cable, unlock it, tap Trust if asked,"
  echo "and check Settings > Privacy & Security > Developer Mode is on. Then run this again."
  exit 1
fi
if [[ -z "$DEVICE" ]]; then
  echo "No iPhone found. Plug it in, unlock it, and try again."
  exit 1
fi
echo "Using $(echo "$LIST" | grep "$DEVICE" | awk '{print $1, $2}')"


echo "Building NETRIX..."
xcodebuild -project NETRIX.xcodeproj -scheme NETRIX -configuration Debug \
  -destination 'generic/platform=iOS' -derivedDataPath build/DerivedData \
  -allowProvisioningUpdates build -quiet

echo "Installing on your iPhone..."
xcrun devicectl device install app --device "$DEVICE" build/DerivedData/Build/Products/Debug-iphoneos/NETRIX.app > /dev/null
xcrun devicectl device process launch --device "$DEVICE" com.alkhaldi.netrix > /dev/null 2>&1 || true
echo "Done. NETRIX is updated on your iPhone."
