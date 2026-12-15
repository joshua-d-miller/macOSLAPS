#!/bin/bash
: <<'HEADER'
===============================================================================
 macOSLAPS | CI | reset-mac.sh
===============================================================================
 Version:   4.0.0
 Author:    Joshua D. Miller, Claude
 Created:   2026-12-15
 Updated:   2026-12-15

 Purpose:
     Put a runner back to a machine that never had macOSLAPS, so the next
     test script in the same job starts clean: uninstall.sh --purge, the
     test accounts, the preference plists and the scripts' /tmp files.

 Usage:
     sudo bash .github/scripts/reset-mac.sh
===============================================================================
 CHANGELOG
===============================================================================
 Version   Date         Author    Description
 -------   ----------   -------   --------------------------------------------
 4.0.0     2026-12-15   joshua    New file. The Mac tests share one runner
                        claude    per macOS.
===============================================================================
HEADER
set -u
pkill -f /Applications/macOSLAPS.app 2>/dev/null
pkill -f /usr/local/laps/macOSLAPS 2>/dev/null
bash "$(dirname "$0")/../../packaging/uninstall.sh" --purge || true
for u in lapstest lapsupgrade laps3x ladmin; do
    dscl . -read "/Users/$u" >/dev/null 2>&1 && sysadminctl -deleteUser "$u" >/dev/null 2>&1
done
for d in edu.psu.macoslaps com.joshua-d-miller.macoslaps; do
    rm -f "/Library/Preferences/$d.plist" "/Library/Managed Preferences/$d.plist"
done
killall cfprefsd 2>/dev/null
rm -rf /tmp/laps-* /var/root/Library/Preferences/edu.psu.macoslaps.plist
# The next script must find no account left behind.
for u in lapstest lapsupgrade laps3x ladmin; do
    dscl . -read "/Users/$u" >/dev/null 2>&1 && { echo "::error::$u still exists after reset"; exit 1; }
done
echo "runner reset"
