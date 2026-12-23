/*
===============================================================================
 macOSLAPS | Tests | StatusTests/main.swift
===============================================================================
 Version:   4.0.0
 Author:    Joshua D. Miller, Claude
 Created:   2026-12-14
 Updated:   2026-12-23

 Purpose:
     Unit tests for StatusChecks (macOSLAPS/Extensions/StatusChecks.swift):
     reading -status JSON back (published key names included), the
     -status -v checklist, and the escrow-mode window's verdict
     (protected, setting up before the first run, needs IT). No Xcode
     project or root needed.

 Usage:
     swiftc macOSLAPS/Extensions/StatusChecks.swift \
         Tests/StatusTests/main.swift -o status-tests
     ./status-tests
===============================================================================
 CHANGELOG
===============================================================================
 Version   Date         Author    Description
 -------   ----------   -------   --------------------------------------------
 4.0.0     2026-12-23   joshua    The advice on other admins names the
                        claude    AdminGroupPolicy value that removes them.
 4.0.0     2026-12-22   joshua    firstPassWorks; other admins only warn when
                        claude    they are not going to be removed.
 4.0.0     2026-12-14   joshua    New file.
                        claude
===============================================================================
*/

import Foundation

// ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
// ------------ //
// | Fixtures | //
// ------------ //
var failures = 0
func expect(_ ok: Bool, _ message: String) { if !ok { failures += 1; print("FAIL: \(message)") } else { print("PASS: \(message)") } }

func iso(days: Double) -> String { StatusChecks.iso.string(from: Date().addingTimeInterval(days * 86400)) }

/// A healthy escrow-mode Mac, as -status prints it (published key names).
let healthy : [String: Any] = [
    "v": 1, "version": "4.0.0.1200", "method": "Local", "account": "ladmin",
    "accountExists": true, "accountIsAdmin": true, "accountHidden": false, "secureToken": true,
    "fileVault": true, "recoveryKeyEscrowProfile": true, "passwordStored": true, "passwordVerifies": true,
    "lastRotation": iso(days: -13), "expires": iso(days: 17), "escrow": "cms",
    "escrowCertificates": ["0123456789abcdef"], "escrowCertificatesExpire": iso(days: 400),
    "inventoryHook": "none", "stagedRotation": "off (inactive)", "pending": false,
    "lastRun": iso(days: 0), "lastResult": "not-due", "lastSuccess": iso(days: 0),
    "settingsDomain": "com.joshua-d-miller.macoslaps", "settingsSource": "managed", "osVersion": "15.2.0",
    "migration": "none", "adminGroupPolicy": "report", "unapprovedAdmins": [String](),
    "mdmAdmins": [String](), "mdmAdminList": "none", "localAdminIsMDMAccount": false, "retrievalMode": "escrow",
]

/// The healthy report with some keys changed (NSNull removes a key).
func report(_ changes: [String: Any] = [:]) -> StatusReport {
    var d = healthy
    for (k, v) in changes { d[k] = v is NSNull ? nil : v }
    let json = String(data: try! JSONSerialization.data(withJSONObject: d), encoding: .utf8)!
    guard let r = StatusChecks.report(fromJSON: json) else { fatalError("fixture does not decode: \(changes)") }
    return r
}

func verdict(_ r: StatusReport) -> StatusChecks.Verdict { StatusChecks.verdict(r, StatusChecks.checks(r)) }
func failing(_ r: StatusReport) -> [StatusChecks.Check] { StatusChecks.checks(r).filter { $0.kind == .fail } }

// ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
// ---------- //
// | Checks | //
// ---------- //

// 1. -status JSON reads back, including the keys published under older names.
let h = report()
expect(h.account == "ladmin" && h.passwordStored && h.lastResult == "not-due", "healthy -status JSON decodes")
expect(h.escrowRecipients == ["0123456789abcdef"] && h.escrowRecipientsExpire != nil,
       "escrowCertificates / escrowCertificatesExpire read into escrowRecipients / escrowRecipientsExpire")
let again = StatusChecks.json(h)
expect(again.contains("\"escrowCertificates\"") && !again.contains("escrowRecipients"), "json() still publishes escrowCertificates")
expect(StatusChecks.report(fromJSON: again).map(StatusChecks.json) == again, "json() → report(fromJSON:) → json() is unchanged")
expect(StatusChecks.report(fromJSON: "{}") == nil && StatusChecks.report(fromJSON: "not json") == nil, "incomplete or bad JSON gives nil")

// 2. Healthy: nothing fails, the window says protected.
expect(failing(h).isEmpty, "healthy: no failing checks (\(failing(h).map(\.text)))")
expect(verdict(h) == .protected, "healthy: protected")
expect(StatusChecks.checks(h).first?.text == "Local admin account ladmin exists", "-status -v starts with the account check")
expect(StatusChecks.checks(h).contains { $0.kind == .info && $0.text.hasPrefix("Escrow: cms") }, "info lines are kept for -status -v")

// 3. Right after install: no password yet and no run finished: setting up, not a problem.
let fresh = report(["passwordStored": false, "passwordVerifies": NSNull(), "lastRotation": NSNull(), "expires": NSNull(),
                    "lastRun": NSNull(), "lastResult": NSNull(), "lastSuccess": NSNull()])
expect(failing(fresh).map(\.text) == ["A macOSLAPS password is stored"], "fresh install: only the stored-password check fails")
expect(verdict(fresh) == .settingUp, "fresh install: setting up")
let justInstalled = report(["passwordStored": false, "passwordVerifies": NSNull(), "lastResult": NSNull(), "lastRun": NSNull(),
                             "installedAt": iso(days: -2.0 / 24)])
expect(verdict(justInstalled) == .settingUp, "installed 2 hours ago, no run yet: setting up")
let stuck = report(["passwordStored": false, "passwordVerifies": NSNull(), "lastResult": NSNull(), "lastRun": NSNull(),
                    "installedAt": iso(days: -25.0 / 24)])
expect(verdict(stuck) == .needsIT, "installed 25 hours ago and still no run: needs IT")
expect(StatusChecks.verdict(stuck, StatusChecks.checks(stuck), now: Date().addingTimeInterval(-2 * 3600)) == .settingUp,
       "the 24-hour limit is measured from now (23 hours after install: setting up)")
expect(verdict(report(["installedAt": iso(days: -400)])) == .protected, "an old install that is healthy stays protected")
let freshNoAccount = report(["accountExists": false, "accountIsAdmin": NSNull(), "passwordStored": false,
                             "passwordVerifies": NSNull(), "lastResult": NSNull(), "lastRun": NSNull()])
expect(verdict(freshNoAccount) == .settingUp, "before the first run, a missing account is still setting up")

// FirstPass is tested before the first rotation (-status -v only).
func firstPassLine(_ changes: [String: Any]) -> StatusChecks.Check? {
    StatusChecks.checks(report(["passwordStored": false, "passwordVerifies": NSNull()].merging(changes) { $1 }))
        .first { $0.text.hasPrefix("FirstPass") }
}
expect(firstPassLine([:]) == nil, "FirstPass not tested: no line")
expect(firstPassLine(["firstPassWorks": true])?.kind == .pass, "a FirstPass that works passes")
let wrongFirstPass = firstPassLine(["firstPassWorks": false])
expect(wrongFirstPass?.kind == .fail && wrongFirstPass?.fix != nil, "a wrong FirstPass fails and says what to do")
expect(firstPassLine(["firstPassWorks": false, "secureToken": false])?.kind == .warn,
       "a wrong FirstPass without a secureToken only warns (the first rotation resets the password)")
expect(!StatusChecks.json(h).contains("firstPassWorks"), "plain -status has no firstPassWorks key")

// 4. Once a run has finished, the same failure needs IT.
let firstRunFailed = report(["passwordStored": false, "passwordVerifies": NSNull(), "lastResult": "failed",
                             "lastMessage": "No secureToken password"])
expect(verdict(firstRunFailed) == .needsIT, "first run failed: needs IT")
expect(failing(firstRunFailed).allSatisfy { $0.fix != nil }, "every failing check carries its fix")
expect(failing(firstRunFailed).contains { $0.text.hasPrefix("Last run") }, "a failed last run is itself a failing check")

// 5. Problems on a Mac that has been running.
expect(verdict(report(["passwordVerifies": false])) == .needsIT, "stored password doesn't work: needs IT")
expect(verdict(report(["externalChange": iso(days: -1)])) == .needsIT, "changed outside macOSLAPS: needs IT")
expect(verdict(report(["escrow": "error"])) == .needsIT, "unusable escrow certificates: needs IT")
expect(verdict(report(["escrowCertificatesExpire": iso(days: -2)])) == .needsIT, "expired escrow certificate: needs IT")
expect(verdict(report(["escrowCertificatesExpire": iso(days: -2.0 / 24)])) == .needsIT, "certificate expired 2 hours ago: needs IT, not \"expires in 0 days\"")
for policy in ["auto", "enforce"] {
    expect(verdict(report(["unapprovedAdmins": ["eve"], "adminGroupPolicy": policy])) == .needsIT, "\(policy): admins about to be removed: needs IT")
}
let listed = report(["unapprovedAdmins": ["eve"]])
expect(verdict(listed) == .protected && StatusChecks.checks(listed).contains { $0.kind == .warn && $0.text.contains("eve") },
       "report (the default): other admins are a warning, not a problem")
let elevated = report(["unapprovedAdmins": ["eve"], "adminGroupPolicy": "auto", "elevationTool": "SAP Privileges"])
expect(verdict(elevated) == .protected, "auto with an elevation tool: other admins are a warning")
let advice = { (r: StatusReport) in StatusChecks.checks(r).filter { $0.text.contains("AdminGroupPolicy to") }.map { $0.text }.joined() }
expect(advice(listed).contains("to auto"), "report: says auto removes them")
expect(advice(report(["unapprovedAdmins": ["eve"], "elevationTool": "SAP Privileges"])).contains("to enforce"),
       "report with an elevation tool: says enforce, since auto wouldn't remove them")
expect(verdict(report(["passwordIsFirstPass": true])) == .needsIT, "still on FirstPass: needs IT")

// 6. Warnings and unknowns alone don't alarm the user.
let soon = report(["escrowCertificatesExpire": iso(days: 10)])
expect(StatusChecks.checks(soon).contains { $0.kind == .warn && $0.text.contains("expires in") }, "certificate expiring within 30 days warns")
expect(verdict(soon) == .protected, "a warning alone stays protected")
let unknownToken = report(["secureToken": NSNull()])
expect(StatusChecks.checks(unknownToken).contains { $0.kind == .warn && $0.text.contains("secureToken") }, "unknown secureToken warns")
expect(verdict(unknownToken) == .protected, "unknown secureToken stays protected")
expect(verdict(report(["passwordVerifies": NSNull()])) == .protected, "an unchecked password (unknown) stays protected")

// 7. The migration advice comes from the caller (root reads it from the run state).
let migrate = report(["migration": "required", "lastResult": "failed"])
let hint = "Run macOSLAPS -firstPass <the 3.x password>."
expect(StatusChecks.checks(migrate, migrationHint: hint).contains { $0.fix == hint }, "migration: the run's advice is the fix")
expect(StatusChecks.checks(migrate).contains { $0.fix == "Run macOSLAPS -firstPass <current password>." }, "migration: default advice without it")

// 8. Device mode adds its own checks.
let device = report(["retrievalMode": "device", "revealCodeCollected": false])
expect(failing(device).contains { $0.text.contains("reveal code") }, "device mode: an uncollected reveal code fails")

print(failures == 0 ? "All status tests passed." : "\(failures) status test(s) failed.")
exit(failures == 0 ? 0 : 1)
