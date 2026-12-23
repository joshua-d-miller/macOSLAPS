#!/bin/bash
: <<'HEADER'
===============================================================================
 macOSLAPS | CI | jamf-ea-test.sh
===============================================================================
 Version:   4.0.0
 Author:    Joshua D. Miller, Claude
 Created:   2026-12-22
 Updated:   2026-12-22

 Purpose:
     The Jamf Pro extension attributes when macOSLAPS can't give them a
     password. Jamf Pro stores whatever they print over the last value, so
     they must try again, and then print an error, never nothing. Uses a
     stand-in for macOSLAPS, so nothing is installed or changed.

 Usage:
     bash .github/scripts/jamf-ea-test.sh
===============================================================================
 CHANGELOG
===============================================================================
 Version   Date         Author    Description
 -------   ----------   -------   --------------------------------------------
 4.0.0     2026-12-22   joshua    New file.
                        claude
===============================================================================
HEADER
# ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: #
### ----------------------- ###
### | Stand-in and helper | ###
### ----------------------- ###
### Prints the first file in the queue, then moves on to the next; the      ###
### last one stays. The scripts run without their waits.                    ###
cd "$(dirname "$0")/../.." || exit 2
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
FAILURES=0
cat > "$WORK/laps" <<'LAPS'
#!/bin/bash
cd "$(dirname "$0")" || exit 2
case "$1" in
    -help) echo "-escrow -status" ;;
    -escrow|-status)
        echo x >> runs
        set -- out.*
        cat "$1"
        [ $# -gt 1 ] && rm "$1" ;;
esac
exit 0
LAPS
chmod 755 "$WORK/laps"
# check <script> <expected result> <runs of macOSLAPS> <what> <output> [output …]
check() {
    local script=$1 want="<result>$2</result>" runs=$3 what=$4 n=0 got o; shift 4
    rm -f "$WORK"/out.* "$WORK/runs"
    for o in "$@"; do printf '%s' "$o" > "$WORK/out.$n"; n=$((n + 1)); done
    sed -e "s|^LAPS=.*|LAPS=$WORK/laps|" -e 's|/bin/sleep [0-9]*|:|' "integrations/jamf/$script" > "$WORK/ea.zsh"
    got=$(zsh "$WORK/ea.zsh" 2>&1); n=$(wc -l < "$WORK/runs")
    if [ "$got" = "$want" ] && [ "$n" -eq "$runs" ]; then echo "PASS: $script: $what"
    else echo "::error::$script: $what: $n run(s), got: $got"; FAILURES=$((FAILURES + 1)); fi
}

# ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: #
### ---------- ###
### | Checks | ###
### ---------- ###
GOOD='{"account":"ladmin","expires":"2026-12-30T10:00:00-05:00","password":"a}b\"c","v":1}'
CODE='{"account":"ladmin","mode":"device","revealCode":"AAAA-BBBB-CCCC-DDDD","v":1}'
CMS=$'-----BEGIN CMS-----\nMIIB\n-----END CMS-----'
BAD='{"v":1,"status":"error","error":"encryption failed"}'
NONE='{"v":1,"status":"no-password","account":"ladmin"}'
E=macOSLAPS-Escrow-EA.zsh
check $E "$GOOD" 1 "a password is passed on" "$GOOD"
check $E "$CODE" 1 "a reveal code is passed on" "$CODE"
check $E "$CMS" 1 "a CMS block is passed on" "$CMS"
check $E "$GOOD" 3 "two failures, then the password" "" "$BAD" "$GOOD"
check $E "$BAD" 3 "an error stays an error" "$BAD"
check $E "$NONE" 3 "no password yet is reported" "$NONE"
check $E '{"v":1,"status":"error","error":"macOSLAPS -escrow gave no usable output"}' 3 "nothing printed becomes an error" ""
check $E '{"v":1,"status":"error","error":"macOSLAPS -escrow gave no usable output"}' 3 "a cut-off block becomes an error" "-----BEGIN CMS-----"
for P in macOSLAPS-Password-EA.zsh macOSLAPS-Password-Expiration-EA.zsh; do
    [ $P = macOSLAPS-Password-EA.zsh ] && X="" || X=" Expiration: 2026-12-30 10:00:00 |"
    check $P "| Password: a}b\"c |$X" 2 "one failure, then the password" "$BAD" "$GOOD"
    check $P "$CMS" 1 "a CMS block is passed on" "$CMS"
    check $P "| Error: encryption failed |" 3 "an error is shown" "$BAD"
    check $P "| Error: no-password |" 3 "no password yet is shown" "$NONE"
    check $P "| Error: device mode, use macOSLAPS-Escrow-EA.zsh |" 1 "device mode is named" "$CODE"
    check $P "| Error: macOSLAPS gave no password |" 3 "nothing printed becomes an error" ""
done
P=macOSLAPS-Expiration-EA.zsh
check $P "| Expiration: 2026-12-30 10:00:00 |" 1 "the date is shown" "$GOOD"
check $P "| Error: macOSLAPS gave no expiration date |" 1 "no date becomes an error" "$NONE"
check macOSLAPS-Status-EA.zsh '{"v":1,"status":"error","error":"macOSLAPS -status printed nothing"}' 1 "nothing printed becomes an error" ""

[ "$FAILURES" -eq 0 ] || { echo "$FAILURES check(s) failed."; exit 1; }
echo "All Jamf extension attribute checks passed."
