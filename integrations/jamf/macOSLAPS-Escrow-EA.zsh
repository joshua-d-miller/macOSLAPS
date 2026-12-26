#!/bin/zsh
: <<'HEADER'
===============================================================================
 macOSLAPS | Integrations | jamf/macOSLAPS-Escrow-EA.zsh
===============================================================================
 Version:   4.0.0
 Author:    Joshua D. Miller, Claude
 Created:   2026-11-11
 Updated:   2026-12-22

 Purpose:
     Jamf Pro extension attribute (String) with the local admin's password
     from macOSLAPS 4.0 -escrow: JSON with the current password (and a
     staged pending one), or a CMS block when EscrowCertificates is set.
     Keep every value Jamf stores: during staged rotation the Mac switches
     to the pending password only after it has been collected. See
     integrations/README.md.
===============================================================================
 CHANGELOG
===============================================================================
 Version   Date         Author    Description
 -------   ----------   -------   --------------------------------------------
 4.0.0     2026-12-22   joshua    Tries three times, and reports an error
                        claude    instead of an empty result, which Jamf Pro
                                  would store over the last password.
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
### ------------------------ ###
### | Reading the password | ###
### ------------------------ ###
### Jamf Pro stores whatever this prints over the last value, so -escrow    ###
### gets three tries before an error is reported.                           ###
escrow () {
    local out try
    for try in 1 2 3
    do
        out=$("$LAPS" -escrow 2>/dev/null)
        case "$out" in
            -----BEGIN*END\ CMS-----|\{*\"password\":*\}|\{*\"revealCode\":*\}) break ;;
        esac
        (( try < 3 )) && /bin/sleep 3
    done
    /usr/bin/printf '%s' "$out"
}

# ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: #
### -------- ###
### | Main | ###
### -------- ###
### Prints the -escrow output, or an error ("status":"error"), never an     ###
### empty result. Log messages go to stderr, so only the result is captured.###
if [[ ! -x "$LAPS" ]]
then
    /bin/echo "<result>Not Installed</result>"
    exit 0
fi
OUT=$(escrow)
case "$OUT" in
    -----BEGIN*END\ CMS-----|\{*\}) ;;
    *) OUT='{"v":1,"status":"error","error":"macOSLAPS -escrow gave no usable output"}' ;;
esac
/usr/bin/printf '%s\n' "<result>$OUT</result>"
exit 0
