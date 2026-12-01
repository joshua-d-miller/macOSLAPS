/*
===============================================================================
 macOSLAPS | Password Tools | ADPasswordTools.swift
===============================================================================
 Version:   4.0.0
 Author:    Joshua D. Miller, Claude
 Created:   2017-06-13
 Updated:   2026-11-30

 Purpose:
     Reads and writes the password and its expiration in Active Directory,
     for the AD method (the Windows LAPS model), with every ADSchema the
     computer object may use.
===============================================================================
 CHANGELOG
===============================================================================
 Version   Date         Author    Description
 -------   ----------   -------   --------------------------------------------
 4.0.0     2026-11-30   joshua    KeychainService.save logs the keychain error.
                        claude
 4.0.0     2026-11-28   joshua    The InventoryHook runs once when it just
                        claude    collected the staged password that is then
                                  applied (it ran twice).
 4.0.0     2026-11-22   joshua    The writability check and fallback go
                        claude    through Writability.ensure (unit-tested).
                                  When Open Directory can't reach AD, the
                                  first DC in DNS that answers is used over
                                  LDAP; if it is read-only, the next one.
 4.0.0     2026-11-17   joshua    No crash on an incomplete binding or an
                        claude    unreadable expiration time (treated as
                                  expired); TimeConversion.expired.
                                  Reads and writes go through ADComputer:
                                  Open Directory, or LDAP to PreferredDC; a
                                  read-only bound DC falls back to a writable
                                  one from DNS.
 4.0.0     2026-11-11   joshua    Same rotation order as Local; restores every
                        claude    LAPS attribute after a partial write; staged
                                  rotation and finishing an interrupted one;
                                  device mode writes the reveal code
                                  (ADRevealCode) or only the expiration.

                                  New header and section style.
                        joshua    ADRevealCode: writes the code issued for
                        claude    the new password, not the one it replaces.
===============================================================================
*/

import Foundation
import OpenDirectory
import SystemConfiguration

// ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
// -------------------- //
// | Active Directory | //
// -------------------- //
// Connecting, checking the expiration, writing and restoring the            //
// attributes.                                                               //
public class ADTools: NSObject {

    // ADSchema: which LAPS attributes to write.
    //   legacy      ms-Mcs-AdmPwd + ms-Mcs-AdmPwdExpirationTime (default, same as 3.x)
    //   windowsLAPS msLAPS-Password (JSON {"n","t","p"}) + msLAPS-PasswordExpirationTime
    //   both        all four, for domains moving from legacy to Windows LAPS
    // Windows LAPS *encrypted* passwords (msLAPS-EncryptedPassword) are not supported:
    // they require the MS-GKDI group key protocol, which has no macOS implementation.
    static let legacyPassword = "ms-Mcs-AdmPwd"
    static let legacyExpiration = "ms-Mcs-AdmPwdExpirationTime"
    static let windowsPassword = "msLAPS-Password"
    static let windowsExpiration = "msLAPS-PasswordExpirationTime"

    static var schema: String {
        let raw = (GetPreference(preference_key: "ADSchema") as? String ?? "legacy")
            .trimmingCharacters(in: .whitespaces).lowercased()
        switch raw {
        case "windowslaps", "windows", "mslaps": return "windowsLAPS"
        case "both": return "both"
        case "legacy", "": return "legacy"
        default:
            laps_log.print("Unknown ADSchema \"\(raw)\". Using legacy. Valid values: legacy, windowsLAPS, both.", .warn)
            return "legacy"
        }
    }
    static var writesLegacy: Bool { schema != "windowsLAPS" }
    static var writesWindowsLAPS: Bool { schema != "legacy" }
    /// The expiration attribute used to decide when to rotate.
    static var expirationAttribute: String { writesLegacy ? legacyExpiration : windowsExpiration }

    /// The Windows LAPS JSON value: {"n": account, "t": update time as hex FILETIME, "p": password}.
    static func windowsLAPSValue(account: String, password: String, updated: Date = Date()) -> String {
        let filetime = UInt64((updated.timeIntervalSince1970 + 11644473600) * 10_000_000)
        let object : [String: String] = ["n": account, "t": String(filetime, radix: 16), "p": password]
        let data = try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        return String(data: data, encoding: .utf8)!
    }

    /// The binding, from the AD plugin. Exits when the Mac isn't bound.
    class func binding() -> ADBinding {
        let net_config = SCDynamicStoreCreate(nil, "net" as CFString, nil, nil)
        guard let adDict = SCDynamicStoreCopyValue(net_config, "com.apple.opendirectoryd.ActiveDirectory" as CFString) as? [String: Any] else {
            laps_log.print("This machine does not appear to be bound to Active Directory", .error)
            exit(1)
        }
        guard let nodeName = adDict["NodeName"] as? String, let domain = adDict["DomainNameDns"] as? String,
              let trustAccount = adDict["TrustAccount"].map({ "\($0)" }) else {
            laps_log.print("The Active Directory binding is incomplete (NodeName, DomainNameDns or TrustAccount missing). Check it with dsconfigad -show.", .error)
            exit(1)
        }
        return ADBinding(nodeName: nodeName, domain: domain, trustAccount: trustAccount)
    }

    /// The computer's object: over LDAP to PreferredDC when it is set, otherwise
    /// through Open Directory (the bound DC). Exits when it can't be reached.
    class func connect() -> ADComputer {
        let bound = binding()
        let preferred = Constants.preferred_domain_controller.trimmingCharacters(in: .whitespaces)
        if !preferred.isEmpty {
            do {
                let ldap = try LDAPBackend.open(server: preferred, binding: bound)
                laps_log.print("Using PreferredDC \(preferred) (LDAP as \(bound.trustAccount)).", .info)
                return ADComputer(backend: ldap, binding: bound)
            } catch {
                laps_log.print("PreferredDC \(preferred) can't be used: \(error). Make sure it is the domain controller's full DNS name and reachable. Nothing was changed.", .error)
                exit(1)
            }
        }
        var computer_record = [ODRecord]()
        do {
            // The Active Directory path, in case search paths are disabled.
            let node = try ODNode.init(session: ODSession.default(), name: "\(bound.nodeName)/\(bound.domain)")
            let query = try ODQuery.init(node: node, forRecordTypes: [kODRecordTypeServer, kODRecordTypeComputers], attribute: kODAttributeTypeRecordName, matchType: UInt32(kODMatchEqualTo), queryValues: bound.trustAccount, returnAttributes: kODAttributeTypeNativeOnly, maximumResults: 0)
            computer_record = (try query.resultsAllowingPartial(false) as? [ODRecord]) ?? []
        }
        catch {
            // Open Directory can't reach AD (the DC it wants is down?):
            // try the domain's DCs from DNS over LDAP before giving up.
            if let ldap = firstDCFromDNS(bound) {
                laps_log.print("Open Directory can't reach Active Directory (\(describe(error))). Using \(ldap.host) from DNS instead (LDAP as \(bound.trustAccount)). Set PreferredDC to choose the domain controller.", .warn)
                return ADComputer(backend: ldap, binding: bound)
            }
            laps_log.print("Active Directory Node not available (\(describe(error))), and no domain controller in DNS answered over LDAP. Make sure your Active Directory is reachable via direct network connection or VPN.", .error)
            exit(1)
        }
        guard let record = computer_record.first else {
            laps_log.print("This Mac's computer record (\(bound.trustAccount)) was not found in Active Directory.", .error)
            exit(1)
        }
        return ADComputer(backend: ODBackend(record: record), binding: bound)
    }
    /// The first DC in DNS macOSLAPS can sign in to as the computer. It
    /// may be read-only; the writability check then moves on.
    private static func firstDCFromDNS(_ bound: ADBinding) -> LDAPBackend? {
        for server in DomainControllers.fromDNS(domain: bound.domain) {
            do {
                return try LDAPBackend.open(server: server, binding: bound, fromDNS: true)
            } catch {
                laps_log.print("\(server): \(explain(error)).", .info)
            }
        }
        return nil
    }
    /// The expiration time AD holds (Windows time). Missing or unreadable: already expired.
    class func check_pw_expiration(computer_record computer: ADComputer) -> String {
        guard let value = computer.value(expirationAttribute) else {
            laps_log.print("There has never been a random password generated for this device (no \(expirationAttribute)). Forcing a password change...", .warn)
            return TimeConversion.expired
        }
        guard let text = value as? String, TimeConversion.epoch(exp_time: text) != nil else {
            laps_log.print("\(expirationAttribute) in Active Directory is not a valid time (\(value)). Forcing a password change...", .warn)
            return TimeConversion.expired
        }
        return text
    }

    /// Before the local password changes: rewrite the current expiration time(s) to prove
    /// the DC takes writes. Through Open Directory, a DC that refuses (read-only) is
    /// replaced by the first writable DC in DNS, reached over LDAP. Exits when none works.
    class func verify_dc_writability(computer_record computer: ADComputer) {
        let attributes = (writesLegacy ? [legacyExpiration] : []) + (writesWindowsLAPS ? [windowsExpiration] : [])
        let first = computer.backend.server ?? "The domain controller this Mac's binding uses"
        let outcome = Writability.ensure(
            computer, attributes: attributes, placeholder: TimeConversion.expired,
            candidates: { DomainControllers.fromDNS(domain: computer.binding.domain) },
            open: { try LDAPBackend.open(server: $0, binding: computer.binding, fromDNS: true) },
            explain: explain)
        switch outcome {
        case .writable:
            return
        case .refused(let reason):
            laps_log.print("Unable to write the LAPS expiration attribute(s) for ADSchema \(schema) through \(computer.backend.description) (\(reason)). Either the schema is missing, the computer lacks permission to write its own LAPS attributes, or the domain controller is read-only.", .error)
            exit(1)
        case .switched(let server, let refusal, let skipped):
            logRefusal(first, refusal, skipped)
            laps_log.print("Writing to \(server) instead (LDAP as \(computer.binding.trustAccount)). Set PreferredDC to choose the domain controller.", .info)
        case .noWritableDC(let refusal, let skipped):
            logRefusal(first, refusal, skipped)
            laps_log.print("No writable domain controller took the LAPS expiration attribute(s) for ADSchema \(schema). Either the schema is missing, the computer lacks permission to write its own LAPS attributes, or no writable domain controller is reachable (set PreferredDC to one).", .error)
            exit(1)
        }
    }
    private static func logRefusal(_ first: String, _ refusal: String, _ skipped: [Writability.Attempt]) {
        laps_log.print("\(first) didn't take the write (\(refusal)); it may be read-only. Looking for a writable domain controller.", .warn)
        for attempt in skipped {
            laps_log.print("\(attempt.server): \(attempt.reason).", .info)
        }
    }

    /// An error from either backend, readable.
    static func explain(_ error: Error) -> String {
        (error as? LDAPBackend.Failure)?.description ?? describe(error)
    }

    /// Rotates the account and writes AD. `staged` is the pending password when applying a
    /// staged rotation; otherwise a new password is generated.
    class func password_change(computer_record: ADComputer, staged: String? = nil) {
        let password = staged ?? PasswordGen(length: Constants.password_length)
        // Set out next expiration date in a variable x days from what we specified
        let new_ad_exp_date = TimeConversion.windows()
        let formatted_new_exp_date = TimeConversion.epoch(exp_time: new_ad_exp_date).map { Constants.dateFormatter.string(from: $0) } ?? new_ad_exp_date
        // Change and verify the local password (shared with the Local method)
        let local_admin_record = LocalTools.connect()
        CriticalSection.begin()
        if staged != nil { Staging.beginApply() }
        let previous_password = LocalTools.changeAndVerify(record: local_admin_record, to: password)

        // Write our new password to the System Keychain
        guard KeychainService.save(service: KeychainNames.current, account: Constants.local_admin, value: password) else {
            laps_log.print("New password could not be saved to the keychain. Reverting changes and exiting...", .error)
            _ = LocalTools.revert(record: local_admin_record, from: password, to: previous_password)
            exit(1)
        }
        laps_log.print("Password change has been completed locally. Performing changes to Active Directory", .info)

        // Write to Active Directory. On failure, put the account, keychain and every LAPS
        // attribute this ADSchema writes back, so AD never holds a password the Mac doesn't.
        if ADTools.set_password(computer_record: computer_record, password: password, new_ad_exp_date: new_ad_exp_date) != 0 {
            if LocalTools.revert(record: local_admin_record, from: password, to: previous_password), let previous = previous_password {
                KeychainService.save(service: KeychainNames.current, account: Constants.local_admin, value: previous)
                ADTools.restore(computer_record: computer_record, previousPassword: previous)
                laps_log.print("Since the Password or Expiration Time was unable to be written back to Active Directory, changes have been reverted and the application will now exit", .error)
            } else {
                ADTools.restore(computer_record: computer_record, previousPassword: nil)
                laps_log.print("Active Directory could not be updated and the local change could not be reverted. The keychain holds the current password; run macOSLAPS -resetPassword once Active Directory is reachable.", .error)
            }
            exit(1)
        }

        laps_log.print("Password change has been written to Active Directory for the local administrator \(Constants.local_admin). The new expiration date is \(formatted_new_exp_date)", .info)
        Staging.finishApply()
        CriticalSection.end()
        RunState.record("rotated")
        RunState.noteVerified(true, created: KeychainService.current?.created)
        LocalTools.removeAdminKeychainIfEnabled(record: local_admin_record)
        if Staging.collectedThisRun {
            laps_log.print("The InventoryHook already collected this password in this run; not running it again.", .info)
        } else {
            InventoryHook.run(reason: "password change")
        }
    }
    /// Writes the new password and expiration to every attribute the ADSchema uses.
    /// Returns 0 on success, 1 if a legacy attribute failed, 2 if a Windows LAPS one failed.
    /// A failure can leave some attributes written; callers then use restore(...).
    class func set_password(computer_record record: ADComputer, password: String, new_ad_exp_date: String) -> OSStatus {
        // Device mode: the reveal code (ADRevealCode) or only the expiration, never the password.
        let secret = Reveal.directorySecret(password: password, newPassword: true)
        if writesWindowsLAPS { ADTools.noteExperimentalSchemaOnce() }
        if writesLegacy {
            do {
                if let s = secret { try record.write(legacyPassword, s.value) }
                try record.write(legacyExpiration, new_ad_exp_date)
            } catch {
                laps_log.print("There was an error writing the legacy LAPS attributes (\(explain(error)))", .error)
                return(1)
            }
        }
        if writesWindowsLAPS {
            do {
                if let s = secret { try record.write(windowsPassword, windowsLAPSValue(account: s.account, password: s.value)) }
                try record.write(windowsExpiration, new_ad_exp_date)
            } catch {
                laps_log.print("There was an error writing the Windows LAPS attributes (\(explain(error)))", .error)
                return(2)
            }
        }
        return(0)
    }

    /// Best effort after a failed write: put every attribute this ADSchema uses back on
    /// the previous password, already expired so the next run rotates again. When the
    /// previous password is unknown, only the expiration is reset (to "expired").
    class func restore(computer_record record: ADComputer, previousPassword givenPrevious: String?) {
        // Device mode never writes a password to AD; restore the code (or nothing) instead.
        let previousPassword = givenPrevious.flatMap { Reveal.directorySecret(password: $0)?.value }
        let expired = TimeConversion.expired
        var problems : [String] = []
        func attempt(_ value: String, _ attribute: String) {
            do { try record.write(attribute, value) }
            catch { problems.append("\(attribute): \(explain(error))") }
        }
        if writesLegacy {
            if let previous = previousPassword { attempt(previous, legacyPassword) }
            attempt(expired, legacyExpiration)
        }
        if writesWindowsLAPS {
            if let previous = previousPassword { attempt(windowsLAPSValue(account: Constants.local_admin, password: previous), windowsPassword) }
            attempt(expired, windowsExpiration)
        }
        if problems.isEmpty {
            laps_log.print("Active Directory LAPS attributes restored\(previousPassword == nil ? " (marked expired; the previous password is unknown)" : " to the previous password, marked expired") so the next run retries.", .warn)
        } else {
            laps_log.print("Could not restore some Active Directory LAPS attributes (\(problems.joined(separator: "; "))). The directory may not match this Mac until the next successful rotation.", .error)
        }
    }

    /// Interrupted staged apply: the account already uses `password`; bring AD in line.
    class func restoreAfterInterruptedApply(computer_record: ADComputer, password: String) {
        if set_password(computer_record: computer_record, password: password, new_ad_exp_date: TimeConversion.windows()) != 0 {
            laps_log.print("The interrupted rotation was finished locally, but Active Directory could not be updated. The next run will try again.", .error)
            restore(computer_record: computer_record, previousPassword: password)
        }
    }

    private static var experimentalNoted = false
    static func noteExperimentalSchemaOnce() {
        guard !experimentalNoted else { return }
        experimentalNoted = true
        laps_log.print("ADSchema \(schema) is new in 4.0 and experimental: it has not yet been tested from a Mac against a production domain. Please report how it works for you.", .warn)
    }
}
