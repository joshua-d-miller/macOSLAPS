#!/bin/zsh
: <<'HEADER'
===============================================================================
 macOSLAPS | Integrations | jamf/macOSLAPS-Status-EA.zsh
===============================================================================
 Version:   4.0.0
 Author:    Joshua D. Miller, Claude
 Created:   2026-11-11
 Updated:   2026-12-22

 Purpose:
     Jamf Pro extension attribute (String) with one line of macOSLAPS 4.0
     -status JSON: the account, secureToken, FileVault, whether the stored
     password works, escrow, staging and migration. Build smart or dynamic
     groups on fields such as "passwordVerifies":false or
     "migration":"required".
===============================================================================
 CHANGELOG
===============================================================================
 Version   Date         Author    Description
 -------   ----------   -------   --------------------------------------------
 4.0.0     2026-12-22   joshua    An error instead of an empty result.
                        claude
 4.0.0     2026-11-11   joshua    New file for macOSLAPS 4.0.
                        claude
                                  Finds the app in /Applications, falling back
                                  to /usr/local/laps; new header and section
                                  style.
===============================================================================
HEADER
# ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: #
### ---------------------- ###
### | Where macOSLAPS is | ###
### ---------------------- ###
### The app in /Applications, or the legacy /usr/local/laps path (removed   ###
### in macOSLAPS 5.0).                                                      ###
LAPS=/Applications/macOSLAPS.app/Contents/MacOS/macOSLAPS
[[ -x "$LAPS" ]] || LAPS=/usr/local/laps/macOSLAPS

# ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: #
### -------- ###
### | Main | ###
### -------- ###
### Prints the -status output. Log messages go to stderr, so only the       ###
### result is captured.                                                     ###
if [[ ! -x "$LAPS" ]]
then
    /bin/echo "<result>Not Installed</result>"
    exit 0
fi
OUT=$("$LAPS" -status 2>/dev/null)
[[ -n "$OUT" ]] || OUT='{"v":1,"status":"error","error":"macOSLAPS -status printed nothing"}'
/usr/bin/printf '%s\n' "<result>$OUT</result>"
exit 0
