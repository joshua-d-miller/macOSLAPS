/*
===============================================================================
 macOSLAPS | Extensions | StatusChecks.swift
===============================================================================
 Version:   4.0.0
 Author:    Joshua D. Miller, Claude
 Created:   2026-12-14
 Updated:   2026-12-23

 Purpose:
     What -status reports and what it means, without reading the Mac:
     the report's fields, its JSON, the -status -v checklist and the
     verdict the app window shows in escrow mode. Foundation only, so
     Tests/StatusTests compiles it alone.

 Used by:
     Status.swift (-status, -status -v), Service.swift, AppUI.swift
===============================================================================
 CHANGELOG
===============================================================================
 Version   Date         Author    Description
 -------   ----------   -------   --------------------------------------------
 4.0.0     2026-12-23   joshua    With an elevation tool, the way to remove
                        claude    other admins is enforce, not auto.
 4.0.0     2026-12-22   joshua    firstPassWorks: -status -v tests FirstPass
                        claude    before the first rotation.
 4.0.0     2026-12-14   joshua    New file: moved from Status.swift; the
                        claude    verdict (protected, setting up before the
                                  first run for up to 24 hours after
                                  install, needs IT); installedAt. A
                                  certificate that expired today fails.
===============================================================================
*/

import Foundation

// ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
// ------------------ //
// | -status report | //
// ------------------ //
// Every field -status prints.                                               //
struct StatusReport: Codable {
    var v = 1
    var version: String
    var method: String
    var adSchema: String?
    var account: String
    var accountExists: Bool
    var accountIsAdmin: Bool?
    var accountHidden: Bool?
    var secureToken: Bool?
    var fileVault: Bool?
    var recoveryKeyEscrowProfile: Bool?
    var bootstrapTokenEscrowed: Bool?
    var passwordStored: Bool
    var passwordVerifies: Bool?
    /// True when the account's password is still the FirstPass from the configuration,
    /// i.e. a known, shared password that local users can read from the profile.
    var passwordIsFirstPass: Bool?
    /// -status -v only: whether FirstPass is the account's current password, tested before
    /// the first rotation. Nil when it wasn't tested or Open Directory gave no answer.
    var firstPassWorks: Bool?
    var lastRotation: String?
    var expires: String?
    var escrow: String
    /// Fingerprints of the escrow recipients; published as `escrowCertificates`.
    var escrowRecipients: [String]
    /// When the first recipient expires; published as `escrowCertificatesExpire`.
    var escrowRecipientsExpire: String?
    var inventoryHook: String
    var stagedRotation: String
    var pending: Bool
    var pendingSince: String?
    var pendingExports: Int?
    var pendingExportsNeeded: Int?
    var lastRun: String?
    var lastResult: String?
    var lastMessage: String?
    var lastSuccess: String?
    /// When this package was installed (its pkg receipt, else the app's creation date).
    var installedAt: String?
    var settingsDomain: String
    var settingsSource: String
    var osVersion: String
    /// Migration from the 3.x / 845 keychain item: none, migrated, required.
    var migration: String
    var migratedAt: String?
    var migratedFrom: String?
    /// Admin group protection: policy, admins not in ApprovedAdmins, an elevation tool
    /// that makes auto report only, and the last admins macOSLAPS removed ("user time").
    var adminGroupPolicy: String
    var unapprovedAdmins: [String]
    var elevationTool: String?
    var demotedAdmins: [String]?
    /// Set when the stored password stopped working because something else changed it;
    /// macOSLAPS stops rotating until -firstPass / -initialize.
    var externalChange: String?
    var externalChangeReason: String?
    /// Admin accounts the MDM created during Automated Device Enrollment (never removed),
    /// whether that list could be read, and whether the managed admin is one of them.
    var mdmAdmins: [String]
    var mdmAdminList: String
    var localAdminIsMDMAccount: Bool
    /// Reveal / deadline: mode, when the current code was made, wrong tries, the wait
    /// after too many, whether an MDM (or AD) holds the code, the last reveal, and when
    /// the password changes.
    var retrievalMode: String
    var revealCodeSet: String?
    var revealFailures: Int?
    /// True while reveals wait after too many wrong codes, until revealRetryAt.
    var revealLocked: Bool?
    var revealRetryAt: String?
    var revealCodeCollected: Bool?
    var revealedAt: String?
    var rotatesAt: String?
    var rotateReason: String?
}

// ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
// -------------------------------- //
// | The JSON, checks and verdict | //
// -------------------------------- //
// Shared by -status, -status -v and the app's escrow-mode window.           //
enum StatusChecks {
    /// -status dates: ISO 8601 with the time zone, like RunState.iso.
    static let iso = ISO8601DateFormatter()

    /// Keys -status published before their Swift names changed; scripts read these.
    private static let publishedKeys = ["escrowRecipients": "escrowCertificates",
                                        "escrowRecipientsExpire": "escrowCertificatesExpire"]
    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    /// The -status JSON, for root and for the service's -status without root.
    static func json(_ report: StatusReport) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.keyEncodingStrategy = .custom { path in
            let key = path.last?.stringValue ?? ""
            return Key(stringValue: publishedKeys[key] ?? key)
        }
        return (try? encoder.encode(report)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// One line of -status -v; the app's Details list shows all but .info.
    struct Check {
        enum Kind { case fail, warn, unknown, pass, info }
        let kind: Kind
        let text: String
        let fix: String?
    }

    /// The -status -v checklist, in order.
    /// migrationHint: the run's advice when the old password must be migrated (root only).
    static func checks(_ report: StatusReport, migrationHint: String? = nil) -> [Check] {
        var out : [Check] = []
        func line(_ ok: Bool?, _ text: String, _ fix: String? = nil) {
            out.append(Check(kind: ok == nil ? .unknown : (ok! ? .pass : .fail), text: text, fix: fix))
        }
        func warn(_ text: String) { out.append(Check(kind: .warn, text: text, fix: nil)) }
        func info(_ text: String) { out.append(Check(kind: .info, text: text, fix: nil)) }
        if let schema = report.adSchema, schema != "legacy" {
            warn("ADSchema \(schema) is experimental in 4.0: not yet tested from a Mac against a production domain. Please report results.")
        }
        line(report.accountExists, "Local admin account \(report.account) exists",
             "Create the account, or set LocalAdminAccount to the right name.")
        if report.accountExists {
            line(report.accountIsAdmin, "\(report.account) is an administrator", "Add it to the admin group.")
            info("Hidden from the login window: \(report.accountHidden == true ? "yes" : "no")")
            if report.secureToken == nil {
                warn("Could not determine whether \(report.account) has a secureToken; rotation will require the current password.")
            } else if report.secureToken == true {
                line(true, "\(report.account) has a secureToken (rotation needs the current password)")
            } else {
                warn("\(report.account) has no secureToken: it can't unlock FileVault, but rotation is a simple reset.")
            }
        }
        info("FileVault: \(report.fileVault == true ? "on" : "off")")
        info("FileVault recovery key escrow profile installed: \(report.recoveryKeyEscrowProfile == true ? "yes" : "no")")
        if let bt = report.bootstrapTokenEscrowed { info("Bootstrap Token escrowed to MDM: \(bt ? "yes" : "no")") }
        if report.migration == "required" {
            line(false, "The password stored by an earlier macOSLAPS has been migrated",
                 migrationHint ?? "Run macOSLAPS -firstPass <current password>.")
        } else if report.migration == "migrated" {
            info("Migrated from an earlier macOSLAPS (\(report.migratedFrom ?? "?")) on \(report.migratedAt ?? "?")")
        }
        line(report.passwordStored, "A macOSLAPS password is stored",
             "Run macOSLAPS -firstPass <current password> (secureToken) or macOSLAPS -resetPassword.")
        if report.passwordStored {
            line(report.passwordVerifies, "The stored password works for \(report.account)",
                 "The account and keychain disagree. Reset the account and run macOSLAPS -firstPass <password>.")
            info("Last rotation: \(report.lastRotation ?? "unknown")   Expires: \(report.expires ?? "unknown")")
        }
        if let works = report.firstPassWorks {
            if works || report.secureToken != false {
                line(works, "FirstPass is \(report.account)'s current password (needed for the first rotation)",
                     "The first rotation will fail. Set FirstPass to the account's current password, or run macOSLAPS -rotate -currentPassword -.")
            } else {
                warn("FirstPass is not \(report.account)'s current password. The account has no secureToken, so the first rotation resets it instead.")
            }
        }
        if report.passwordIsFirstPass == true {
            line(false, "\(report.account)'s password has been rotated away from FirstPass",
                 "The account still uses the FirstPass from the configuration, which local users can read. Run macOSLAPS -resetPassword and remove FirstPass from the profile.")
        }
        if report.escrow == "error" {
            line(false, "Escrow encryption is configured but unusable",
                 "Fix EscrowCertificates (RSA certificates, PEM or base64 DER). -escrow will not print the password until it is fixed.")
        }
        info("Escrow: \(report.escrow)" + (report.escrowRecipients.isEmpty ? "" : " to \(report.escrowRecipients.count) certificate(s): \(report.escrowRecipients.joined(separator: ", "))"))
        info("Inventory hook: \(report.inventoryHook)")
        if !report.mdmAdmins.isEmpty {
            info("Admin accounts your MDM created (never removed): \(report.mdmAdmins.joined(separator: ", "))")
        }
        if report.mdmAdminList.hasPrefix("unreadable") {
            line(false, "The list of admin accounts your MDM created can be read (\(report.mdmAdminList))",
                 "Until it can, admin group protection removes nobody.")
        }
        if report.localAdminIsMDMAccount {
            line(false, "\(report.account) was created by your MDM, which can change its password too",
                 "If your MDM's LAPS is on for this account, let one of them own it (AllowMDMManagedAccount false makes macOSLAPS refuse).")
        }
        if let since = report.externalChange {
            line(false, "The password was changed outside macOSLAPS (noticed \(since)); rotation is stopped",
                 "Find out what changed it (another LAPS tool or the MDM?). To manage the account again: macOSLAPS -firstPass <current password> -resetPassword.")
        }
        if report.retrievalMode == "device" {
            info("Retrieval: device mode (reveal codes); code made \(report.revealCodeSet ?? "not yet")")
            if report.fileVault == true {
                line(report.recoveryKeyEscrowProfile, "Device mode: a FileVault recovery key escrow profile is installed",
                     "A reveal code can't unlock FileVault or the login window, and the MDM doesn't hold the password. Escrow the personal recovery key, or use RetrievalMode escrow.")
            }
            line(report.revealCodeCollected, "An MDM (or AD) holds the current reveal code",
                 "Run macOSLAPS -escrow from your MDM's inventory (or set ADRevealCode), or nobody can reveal the password.")
            if report.revealLocked == true {
                line(false, "Reveals wait until \(report.revealRetryAt ?? "?") after \(report.revealFailures ?? 0) wrong codes in a row",
                     "Wait, or run macOSLAPS -resetPassword: the rotation issues a new code and starts over.")
            }
        }
        if let at = report.rotatesAt {
            info("The password changes at \(at) (\(report.rotateReason ?? "scheduled"))\(report.revealedAt.map { "; revealed \($0)" } ?? "")")
        }
        if report.unapprovedAdmins.isEmpty {
            line(true, "Only approved accounts are admins (AdminGroupPolicy \(report.adminGroupPolicy))")
        } else {
            let enforced = report.adminGroupPolicy == "enforce" || (report.adminGroupPolicy == "auto" && report.elevationTool == nil)
            let text = "Admins not in ApprovedAdmins: \(report.unapprovedAdmins.joined(separator: ", "))"
            if enforced {
                line(false, text, "They are removed on the next run. Add them to ApprovedAdmins to keep them.")
            } else if report.adminGroupPolicy == "report" {
                warn("\(text). Not removed (AdminGroupPolicy report). To have macOSLAPS remove them, set AdminGroupPolicy to \(report.elevationTool.map { "enforce (with auto, \($0) prevents it)" } ?? "auto").")
            } else {
                warn("\(text). Not removed (\(report.elevationTool ?? "an elevation tool") is installed).")
            }
        }
        if let demoted = report.demotedAdmins?.suffix(3), !demoted.isEmpty {
            info("Recently removed from the admin group: \(demoted.joined(separator: "; "))")
        }
        info("Staged rotation: \(report.stagedRotation)")
        if report.pending {
            info("A new password is staged since \(report.pendingSince ?? "?"): collected by the MDM \(report.pendingExports ?? 0) of \(report.pendingExportsNeeded ?? 0) time(s). It becomes the account's password after that.")
        }
        if let expires = report.escrowRecipientsExpire.flatMap(iso.date(from:)) {
            let days = Int(expires.timeIntervalSinceNow / 86400)
            if expires < Date() { line(false, "An escrow certificate has expired", "Replace it in EscrowCertificates.") }
            else if days < 30 { warn("An escrow certificate expires in \(days) day(s) (\(report.escrowRecipientsExpire!)).") }
        }
        if let result = report.lastResult {
            line(result != "failed", "Last run \(report.lastRun ?? "?"): \(result)" + (report.lastMessage.map { " — \($0)" } ?? ""),
                 "Check /Library/Logs/macOSLAPS.log (or log show --predicate 'subsystem == \"com.joshua-d-miller.macoslaps\"'). Last successful run: \(report.lastSuccess ?? "never").")
        } else {
            info("No rotation run recorded yet on this build.")
        }
        return out
    }

    /// Reads the -status JSON back (the app gets it from the service).
    static func report(fromJSON json: String) -> StatusReport? {
        let decoder = JSONDecoder()
        let original = Dictionary(uniqueKeysWithValues: publishedKeys.map { ($1, $0) })
        decoder.keyDecodingStrategy = .custom { path in
            let key = path.last?.stringValue ?? ""
            return Key(stringValue: original[key] ?? key)
        }
        return try? decoder.decode(StatusReport.self, from: Data(json.utf8))
    }

    /// What the escrow-mode window tells the user.
    enum Verdict: Equatable { case protected, settingUp, needsIT }

    /// How long "setting up" may last after install before it counts as a problem.
    static let settingUpLimit : TimeInterval = 24 * 3600

    /// A failing check means IT is needed, unless no run has finished yet and the install
    /// is under a day old: right after install the password isn't stored until the first
    /// run, which is expected. An unknown install date stays "setting up".
    static func verdict(_ report: StatusReport, _ checks: [Check], now: Date = Date()) -> Verdict {
        guard checks.contains(where: { $0.kind == .fail }) else { return .protected }
        guard report.lastResult == nil else { return .needsIT }
        let installed = report.installedAt.flatMap(iso.date(from:))
        return installed.map { now.timeIntervalSince($0) > settingUpLimit } == true ? .needsIT : .settingUp
    }
}
