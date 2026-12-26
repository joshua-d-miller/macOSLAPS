/*
===============================================================================
 macOSLAPS | Extensions | Status.swift
===============================================================================
 Version:   4.0.0
 Author:    Joshua D. Miller, Claude
 Created:   2026-11-10
 Updated:   2026-12-22

 Purpose:
     -status prints one line of JSON for an MDM inventory attribute or
     smart group; -status -v prints the same checks as a readable
     checklist for a technician.
===============================================================================
 CHANGELOG
===============================================================================
 Version   Date         Author    Description
 -------   ----------   -------   --------------------------------------------
 4.0.0     2026-12-22   joshua    -status -v tests FirstPass before the
                        claude    first rotation.
 4.0.0     2026-12-14   joshua    StatusReport, the JSON and the -status -v
                        claude    checks moved to StatusChecks.swift (shared
                                  with the app window, unit tested);
                                  installedAt from the pkg receipt.
 4.0.0     2026-11-30   joshua    escrowRecipients and escrowRecipientsExpire,
                        claude    still published as escrowCertificates and
                                  escrowCertificatesExpire; one json() for
                                  -status and the service.
 4.0.0     2026-11-17   joshua    Split from Reporting.swift (the inventory
                        claude    hook and RunState have their own files);
                                  revealRetryAt for the reveal wait.
 4.0.0     2026-11-12   joshua    New file: -status (account, secureToken,
                        claude    FileVault, stored password, escrow, staging,
                                  migration, admin group, reveal); device mode
                                  warns without a FileVault recovery key
                                  escrow profile; externalChange; MDM-created
                                  admins.

                                  New header and section style.
===============================================================================
*/

import Foundation
import OpenDirectory
import Security

// ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
// -------------------------- //
// | -status and -status -v | //
// -------------------------- //
// Collects the checks and prints them as JSON or as a checklist.            //
enum Status {
    private static func shell(_ path: String, _ args: [String]) -> String {
        guard FileManager.default.isExecutableFile(atPath: path) else { return "" }
        return Shell.run(launchPath: path, arguments: args)
    }

    /// The app's pkg receipt, else the app's creation date (an app copied without a pkg).
    private static func installDate() -> Date? {
        let receipt = NSDictionary(contentsOfFile: "/var/db/receipts/com.joshua-d-miller.macoslaps.plist")?["InstallDate"] as? Date
        return receipt ?? (try? FileManager.default.attributesOfItem(atPath: Bundle.main.bundlePath))?[.creationDate] as? Date
    }

    /// testFirstPass: -status -v only. A wrong password counts as a failed login, so an
    /// inventory's -status must never try it.
    static func collect(testFirstPass: Bool = false) -> StatusReport {
        let prefs = PreferenceStore.shared
        let account = Constants.local_admin
        var record : ODRecord? = nil
        if let node = try? ODNode(session: ODSession.default(), type: UInt32(kODNodeTypeLocalNodes)) {
            record = try? node.record(withRecordType: kODRecordTypeUsers, name: account, attributes: nil)
        }
        let exists = record != nil

        var isAdmin: Bool? = nil, hidden: Bool? = nil, token: Bool? = nil
        if exists {
            if let node = try? ODNode(session: ODSession.default(), type: UInt32(kODNodeTypeLocalNodes)),
               let admins = try? node.record(withRecordType: kODRecordTypeGroups, name: "admin", attributes: nil),
               let user = record {
                isAdmin = (try? admins.isMemberRecord(user)) != nil
            }
            hidden = ((try? record?.values(forAttribute: "dsAttrTypeNative:IsHidden"))?.first as? String).map { $0 == "1" || $0.uppercased() == "YES" } ?? false
            switch secureTokenStatus(for: account) {
            case .enabled: token = true
            case .disabled: token = false
            case .unknown: token = nil
            }
        }
        let fv = shell("/usr/bin/fdesetup", ["status"]).contains("FileVault is On")
        let prk = shell("/usr/bin/profiles", ["show", "-type", "configuration"]).contains("com.apple.security.FDERecoveryKeyEscrow")
        let bootstrapOutput = shell("/usr/bin/profiles", ["status", "-type", "bootstraptoken"])
        let bootstrap: Bool? = bootstrapOutput.contains("escrowed to server: YES") ? true
            : (bootstrapOutput.contains("escrowed to server: NO") ? false : nil)

        let stored = KeychainService.current
        let password = stored?.password, created = stored?.created
        var verifies: Bool? = nil
        if let pw = password, let rec = record {
            verifies = RunState.storedPasswordWorks(pw, created: created, record: rec)
        }
        let configuredFirstPass = GetPreference(preference_key: "FirstPass") as? String ?? ""
        var isFirstPass: Bool? = nil
        if !configuredFirstPass.isEmpty {
            if verifies == true {
                // The stored password is the live one, so a comparison answers it without
                // another (possibly failing) authentication against the account.
                isFirstPass = (password == configuredFirstPass)
            }
            // Otherwise unknown: checking FirstPass against the account on every inventory
            // could add failed logins toward a lockout policy.
        }
        var firstPassWorks: Bool? = nil
        if testFirstPass, password == nil, !configuredFirstPass.isEmpty, let rec = record {
            firstPassWorks = LocalTools.rejects(rec, configuredFirstPass).map { !$0 }
            if firstPassWorks == nil { laps_log.print("Open Directory could not check FirstPass (\(LocalTools.uncheckedError.map(describe) ?? "no error")).", .warn) }
        }
        let expires = password == nil ? nil : Constants.dateFormatter.string(from: LocalTools.get_expiration_date())
        let staged = Staging.pending()
        let recipientConfig = Escrow.recipientConfig()
        let recipients = recipientConfig.recipients
        let hook = (GetPreference(preference_key: "InventoryHook") as? String ?? "").lowercased()
        let osv = ProcessInfo.processInfo.operatingSystemVersion

        return StatusReport(
            version: fullVersion(),
            method: Constants.method,
            adSchema: Constants.method == "AD" ? ADTools.schema : nil,
            account: account,
            accountExists: exists,
            accountIsAdmin: isAdmin,
            accountHidden: hidden,
            secureToken: token,
            fileVault: fv,
            recoveryKeyEscrowProfile: prk,
            bootstrapTokenEscrowed: bootstrap,
            passwordStored: password != nil,
            passwordVerifies: verifies,
            passwordIsFirstPass: isFirstPass,
            firstPassWorks: firstPassWorks,
            lastRotation: isoDate(created),
            expires: isoDate(expires),
            escrow: recipientConfig.unusable ? "error" : (recipientConfig.configured ? "cms" : "plaintext"),
            escrowRecipients: recipients.map { String(Escrow.fingerprint($0).prefix(16)) },
            escrowRecipientsExpire: earliestExpiry(recipients).map { RunState.iso.string(from: $0) },
            inventoryHook: hook.isEmpty ? "none" : hook,
            stagedRotation: Staging.mode + (Staging.active ? " (active)" : " (inactive)"),
            pending: staged != nil,
            pendingSince: isoDate(staged?.created),
            pendingExports: staged == nil ? nil : Staging.exports,
            pendingExportsNeeded: staged == nil ? nil : Staging.confirmationsNeeded,
            lastRun: RunState.lastRun().run,
            lastResult: RunState.lastRun().result,
            lastMessage: RunState.lastRun().message,
            lastSuccess: RunState.lastRun().success,
            installedAt: installDate().map { RunState.iso.string(from: $0) },
            settingsDomain: prefs.domain,
            settingsSource: prefs.source.rawValue,
            osVersion: "\(osv.majorVersion).\(osv.minorVersion).\(osv.patchVersion)",
            migration: Migration.status,
            migratedAt: RunState.value("migratedAt"),
            migratedFrom: RunState.value("migratedFrom"),
            adminGroupPolicy: AdminGroup.policy,
            unapprovedAdmins: AdminGroup.unapproved(),
            elevationTool: AdminGroup.elevationTool(),
            demotedAdmins: { let d = RunState.arrayValue("demotedAdmins"); return d.isEmpty ? nil : d }(),
            externalChange: RunState.value("externalChange"),
            externalChangeReason: RunState.value("externalChangeReason"),
            mdmAdmins: MDMAccounts.createdByMDM(),
            mdmAdminList: MDMAccounts.listState,
            localAdminIsMDMAccount: MDMAccounts.isCreatedByMDM(Constants.local_admin),
            retrievalMode: Reveal.deviceMode ? "device" : "escrow",
            revealCodeSet: Reveal.deviceMode ? RunState.value("revealCodeSet") : nil,
            revealFailures: Reveal.deviceMode ? Reveal.failures : nil,
            revealLocked: Reveal.deviceMode ? Reveal.locked : nil,
            revealRetryAt: Reveal.deviceMode ? Reveal.retryAt.map { RunState.iso.string(from: $0) } : nil,
            revealCodeCollected: Reveal.deviceMode ? Reveal.codeCollected : nil,
            revealedAt: RunState.value("revealedAt"),
            rotatesAt: RunState.value("rotatesAt"),
            rotateReason: RunState.value("rotateReason"))
    }

    static func run(verbose: Bool) -> Never {
        let report = collect(testFirstPass: verbose)
        if !verbose {
            print(StatusChecks.json(report))
            exit(0)
        }
        PreferenceStore.shared.emitNotices()
        print("macOSLAPS \(report.version) status on macOS \(report.osVersion)\n")
        print("Settings: \(report.settingsDomain) (\(report.settingsSource))")
        print("Method: \(report.method)\(report.adSchema.map { " (ADSchema \($0))" } ?? "")\n")
        for c in StatusChecks.checks(report, migrationHint: RunState.value("migrationRequired")) {
            switch c.kind {
            case .warn: print("⚠️  \(c.text)")
            case .info: print("ℹ️  \(c.text)")
            case .fail: print("❌ \(c.text)" + (c.fix.map { "\n     → \($0)" } ?? ""))
            case .pass: print("✅ \(c.text)")
            case .unknown: print("⚪️ \(c.text)")
            }
        }
        exit(0)
    }
}

// ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
// ----------- //
// | Helpers | //
// ----------- //
// Certificate expiry for -status.                                           //
/// Earliest expiry among certificates (nil if none or unreadable).
func earliestExpiry(_ recipients: [SecCertificate]) -> Date? {
    recipients.compactMap { recipient -> Date? in
        guard let values = SecCertificateCopyValues(recipient, [kSecOIDX509V1ValidityNotAfter] as CFArray, nil) as? [String: Any],
              let entry = values[kSecOIDX509V1ValidityNotAfter as String] as? [String: Any],
              let number = entry[kSecPropertyKeyValue as String] as? NSNumber else { return nil }
        return Date(timeIntervalSinceReferenceDate: number.doubleValue)
    }.min()
}
