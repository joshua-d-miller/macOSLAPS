#!/bin/bash
: <<'HEADER'
===============================================================================
 macOSLAPS | CI | AD | wait-for-mac.sh
===============================================================================
 Version:   4.0.0
 Author:    Joshua D. Miller, Claude
 Created:   2026-11-14
 Updated:   2026-11-30

 Purpose:
     Keeps the stage-2 domain controller up until the Mac job finishes.
     The Mac marks its own computer object's description
     "macoslaps-ci-done" (or "macoslaps-ci-failed") when it is done; this
     script polls for that, then lists which LAPS attributes each joined
     computer holds (names only, never the values). If MAC_HOST is set
     and that Tailscale device leaves without a mark (the Mac job failed
     early), it stops too, instead of waiting out the timeout.
     WAIT_MINUTES counts from when the Mac joins the tailnet, so a Mac job
     still queued for a runner doesn't use it up. With GH_TOKEN, it also
     stops once the ad-mac job has ended (cancelled, failed, or never given
     a runner), so the run fails in a minute and can be retried. Without
     GH_TOKEN, WAIT_MINUTES also counts from the start until the Mac joins,
     so the wait always ends.

 Usage:
     Environment: REALM (default LAPS.TEST), WAIT_MINUTES (default 45),
     MAC_HOST (the Mac's Tailscale host name, optional), GH_TOKEN,
     GITHUB_REPOSITORY, GITHUB_RUN_ID, GITHUB_RUN_ATTEMPT (optional: the
     ad-mac job's state)
===============================================================================
 CHANGELOG
===============================================================================
 Version   Date         Author    Description
 -------   ----------   -------   --------------------------------------------
 4.0.0     2026-11-30   joshua    The wait counts from when the Mac joins;
                        claude    stops when the ad-mac job has ended.
 4.0.0     2026-11-14   joshua    New file.
                        claude
===============================================================================
HEADER

# ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: #
### --------- ###
### | Setup | ###
### --------- ###
set -uo pipefail
REALM=${REALM:-LAPS.TEST}
BASEDN=$(echo "$REALM" | tr 'A-Z' 'a-z' | sed 's/^/DC=/; s/\./,DC=/g')
SAM=/var/lib/samba/private/sam.ldb
WAIT=$(( ${WAIT_MINUTES:-45} * 60 ))
DEADLINE=""   # set when the Mac joins the tailnet
# Without the job's state, nothing else ends the wait for a Mac that never joins.
[ -n "${GH_TOKEN:-}" ] || DEADLINE=$(( $(date +%s) + WAIT ))

# ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: #
### ------------------ ###
### | Wait for a mark | ###
### ------------------ ###
### Prints the computers that joined, once, and their marks as they come.   ###
seen=""
mac_seen=0; mac_gone=0
# Present in the netmap (ephemeral devices disappear when their job logs out).
# "Online" is not used: it can read false while a device is idle.
mac_online() {
  tailscale status --json 2>/dev/null | python3 -c 'import json,sys
d=json.load(sys.stdin); h=sys.argv[1]
sys.exit(0 if any(p.get("HostName")==h for p in (d.get("Peer") or {}).values()) else 1)' "$1"
}
# The ad-mac job's status/conclusion in this run attempt, or "" without GH_TOKEN.
mac_job() {
  [ -n "${GH_TOKEN:-}" ] || return 0
  gh api "repos/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID/attempts/$GITHUB_RUN_ATTEMPT/jobs?per_page=100" \
    --jq '.jobs[] | select(.name == "ad-mac") | "\(.status) \(.conclusion // "")"' 2>/dev/null || true
}
while :; do
  joined=$(ldbsearch -H "$SAM" -b "CN=Computers,$BASEDN" "(objectClass=computer)" sAMAccountName 2>/dev/null \
    | sed -n 's/^sAMAccountName: //p' | sort | tr '\n' ' ')
  [ "$joined" != "$seen" ] && { echo "Joined computers: ${joined:-none}"; seen=$joined; }
  marks=$(ldbsearch -H "$SAM" -b "CN=Computers,$BASEDN" "(description=macoslaps-ci-*)" description 2>/dev/null \
    | sed -n 's/^description: //p')
  if grep -q "macoslaps-ci-" <<< "$marks"; then
    echo "The Mac reported: $marks"
    break
  fi
  if [ -n "${MAC_HOST:-}" ]; then
    if mac_online "$MAC_HOST"; then
      if [ "$mac_seen" -eq 0 ]; then
        echo "The Mac ($MAC_HOST) is on the tailnet"
        DEADLINE=$(( $(date +%s) + WAIT ))
      fi
      mac_seen=1; mac_gone=0
    elif [ "$mac_seen" -eq 1 ]; then
      mac_gone=$((mac_gone + 1))
      if [ "$mac_gone" -ge 18 ]; then
        echo "::error::The Mac left the tailnet without reporting a result (see the ad-mac job)"
        exit 1
      fi
    fi
  fi
  if [ -n "$DEADLINE" ] && [ "$(date +%s)" -ge "$DEADLINE" ]; then
    echo "::error::The Mac did not finish within ${WAIT_MINUTES:-45} minutes"
    exit 1
  fi
  # Every minute: has the Mac job ended without a mark?
  if [ $(( ${tick:=0} % 6 )) -eq 0 ]; then
    state=$(mac_job)
    case "$state" in
      completed*)
        # The Mac may have written its mark just after this loop last looked.
        marks=$(ldbsearch -H "$SAM" -b "CN=Computers,$BASEDN" "(description=macoslaps-ci-*)" description 2>/dev/null \
          | sed -n 's/^description: //p')
        if grep -q "macoslaps-ci-" <<< "$marks"; then echo "The Mac reported: $marks"; break; fi
        echo "::error::The ad-mac job ended (${state#completed }) without reporting a result"; exit 1 ;;
      queued*|waiting*|pending*) [ "${queued_said:-0}" -eq 1 ] || { echo "The ad-mac job is waiting for a runner"; queued_said=1; } ;;
      # The lookup failed or found no ad-mac: fall back to WAIT_MINUTES from now.
      "") [ -n "$DEADLINE" ] || DEADLINE=$(( $(date +%s) + WAIT )) ;;
    esac
  fi
  tick=$((tick + 1))
  sleep 10
done

# ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: #
### ---------------------- ###
### | What AD now holds | ###
### ---------------------- ###
### Attribute names only: the values are passwords.                         ###
ldbsearch -H "$SAM" -b "CN=Computers,$BASEDN" "(objectClass=computer)" \
  sAMAccountName ms-Mcs-AdmPwd ms-Mcs-AdmPwdExpirationTime msLAPS-Password msLAPS-PasswordExpirationTime 2>/dev/null \
  | sed -n 's/^\(sAMAccountName: .*\)$/\1/p; s/^\(ms-Mcs-AdmPwd\|msLAPS-Password\): .*/  \1: (set)/p; s/^\(ms[A-Za-z-]*ExpirationTime: .*\)$/  \1/p'
grep -q "macoslaps-ci-done" <<< "$marks"
