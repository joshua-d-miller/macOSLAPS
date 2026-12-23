/*
===============================================================================
 macOSLAPS | Password Tools | LocalPasswordTools.swift
===============================================================================
 Version:   4.0.0
 Author:    Joshua D. Miller, Claude
 Created:   2017-06-13
 Updated:   2026-12-15

 Purpose:
     Changes the local admin's password. Rotation is done in a fixed order
     shared by the AD and Local methods: change the account password
     (FirstPass, stored password or reset), verify it, then store it
     (keychain, then AD). Any failure after the change reverts the account
     when the previous password is known, so the keychain and the account
     never disagree (#110, #96).
===============================================================================
 CHANGELOG
===============================================================================
 Version   Date         Author    Description
 -------   ----------   -------   --------------------------------------------
 4.0.0     2026-12-15   joshua    Only a rejected password
                        claude    (kODErrorCredentialsInvalid) counts as an
                                  outside change; any other Open Directory
                                  error retries next run;
                                  a failed change with a working stored
                                  password says so (and keeps it for revert).
 4.0.0     2026-11-30   joshua    KeychainService.save logs the keychain error.
                        claude
 4.0.0     2026-11-28   joshua    The InventoryHook runs once when it just
                        claude    collected the staged password that is then
                                  applied (it ran twice).
 4.0.0     2026-11-17   joshua    get_expiration_date returns a date;
                        claude    KeychainItem.
 4.0.0     2026-11-12   joshua    Fixed rotation order with revert; secureToken
                        claude    fail-closed; stop signals held off between
                                  change and store; staged rotation; an outside
                                  password change stops rotation instead of a
                                  reset.

                                  New header and section style.
===============================================================================
*/

import Foundation
import OpenDirectory
import Security

// ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
// ---------------------------- //
// | Holding off stop signals | //
// ---------------------------- //
// Between changing the account and storing the password.                    //
/// Keeps SIGTERM / SIGINT / SIGHUP from stopping macOSLAPS between changing the
/// account's password and storing the new one. Being stopped there would leave an
/// account (possibly with a secureToken) on a password nobody has. A request to stop
/// is ignored for those few seconds; the run then finishes normally. launchd's
/// ExitTimeOut (set in the LaunchDaemon) bounds how long a stop can be delayed.
enum CriticalSection {
    private static let signals = [SIGTERM, SIGINT, SIGHUP]
    static func begin() { for s in signals { signal(s, SIG_IGN) } }
    static func end() { for s in signals { signal(s, SIG_DFL) } }
}

// ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
// --------------------- //
// | Account ownership | //
// --------------------- //
// When the stored password stops working, something else changed the        //
// account: stop instead of fighting it.                                     //
enum Ownership {
    /// When macOSLAPS noticed the outside change, or nil.
    static var stoppedSince : String? { RunState.value("externalChange") }

    /// Records the outside change and stops. The account is left as it is.
    static func stop(reason: String) -> Never {
        RunState.set(["externalChange": RunState.iso.string(from: Date()), "externalChangeReason": reason])
        laps_log.print("Not rotating: \(reason). Something other than macOSLAPS changed the password, so macOSLAPS leaves the account alone and stops rotating it. To take it back, run macOSLAPS -firstPass <current password> -resetPassword (or -initialize).", .error)
        exit(1)
    }

    /// At the start of a rotation run: stay stopped unless IT supplied the current password.
    static func exitIfStopped() {
        guard let since = stoppedSince, !Constants.use_firstpass, !Constants.initialize else { return }
        laps_log.print("Not rotating: the password of \(Constants.local_admin) was changed outside macOSLAPS (noticed \(since)). Run macOSLAPS -firstPass <current password> -resetPassword (or -initialize) to manage it again.", .error)
        exit(1)
    }

    static let stateKeys = ["externalChange", "externalChangeReason"]
}

// ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
// ----------------- //
// | Local account | //
// ----------------- //
// Expiration, changing and verifying, reverting and storing.                //
class LocalTools: NSObject {
    class func connect() -> ODRecord {
        // Pull Local Administrator Record
        do {
            let local_node = try ODNode.init(session: ODSession.default(), type: UInt32(kODNodeTypeLocalNodes))
            let local_admin_record = try local_node.record(withRecordType: kODRecordTypeUsers, name: Constants.local_admin, attributes: kODAttributeTypeRecordName)
            return(local_admin_record)
        } catch {
            laps_log.print("Unable to find the local administrator \(Constants.local_admin) (\(describe(error))). Please check that LocalAdminAccount is correct and the account exists.", .error)
            exit(1)
        }
    }
    /// When the stored password expires: its creation date plus DaysTillExpiration.
    /// Without a stored password or a readable date, it expired a week ago.
    class func get_expiration_date() -> Date {
        let expired = Date().addingTimeInterval(-7 * 24 * 3600)
        guard let created = KeychainService.current?.created else { return expired }
        guard let date = Constants.dateFormatter.date(from: created) else {
            laps_log.print("Unable to read the creation date on the macOSLAPS keychain item. Treating the password as expired.", .warn)
            return expired
        }
        return Calendar.current.date(byAdding: .day, value: Constants.days_till_expiration, to: date) ?? expired
    }

    /// Whether Open Directory rejects `password` (true), accepts it (false), or gave no
    /// answer (nil): any other error, e.g. opendirectoryd still busy after a killed run.
    /// Only a rejection proves the password is wrong.
    /// The error behind the last nil from `rejects`, for the log.
    static var uncheckedError : Error?
    class func rejects(_ record: ODRecord, _ password: String) -> Bool? {
        do { try record.verifyPassword(password); return false } catch {
            uncheckedError = error
            let e = error as NSError
            return e.domain == "com.apple.OpenDirectory" && e.code == 5000 ? true : nil   // kODErrorCredentialsInvalid
        }
    }

    /// Changes the local admin's password to `newPassword` and verifies it.
    /// Returns the previous password when known (used to revert). Exits on failure.
    class func changeAndVerify(record: ODRecord, to newPassword: String) -> String? {
        let needs_old_password = Determine_secureToken()   // false only when confirmed DISABLED
        let stored_password = KeychainService.current?.password
        var previous_password : String? = stored_password
        var source = "the password stored in the keychain"
        if Constants.use_firstpass || stored_password == nil {
            if !Constants.first_password.isEmpty {
                previous_password = Constants.first_password
                source = "the FirstPass value"
            }
        }

        if let old = previous_password {
            // Change with the current password whenever we know it. That keeps a secureToken
            // (and works the same for accounts without one).
            if source == "the FirstPass value" {
                laps_log.print("Performing first password change using the FirstPass value.", .info)
            }
            do {
                try record.changePassword(old, toPassword: newPassword)
            } catch {
                // The stored password no longer works: something else changed the account.
                // Never fight it (another tool or the MDM may own the account now): stop
                // rotating until IT runs -firstPass <current password> or -initialize.
                var stillWorks = false
                if source == "the password stored in the keychain" {
                    switch rejects(record, old) {
                    case true?: Ownership.stop(reason: "the stored password no longer works for \(Constants.local_admin) (\(describe(error)))")
                    case nil:
                        laps_log.print("Open Directory could not check the password of \(Constants.local_admin) (\(uncheckedError.map(describe) ?? "no error")) after the change failed (\(describe(error))). Nothing was changed; the next run tries again.", .error)
                        exit(1)
                    case false?: stillWorks = true   // the change failed for another reason
                    }
                }
                guard !needs_old_password else {
                    laps_log.print(stillWorks
                        ? "Unable to change the password for \(Constants.local_admin) (\(describe(error))). The stored password still works, so nothing was changed."
                        : "Unable to change the password for \(Constants.local_admin) using \(source) (\(describe(error))). Make sure \(source) is the account's current password.", .error)
                    exit(1)
                }
                // Confirmed no secureToken, so a plain reset is safe.
                if stillWorks {
                    laps_log.print("Unable to change the password for \(Constants.local_admin) (\(describe(error))) although the stored password still works. The account has no secureToken, so resetting it instead.", .warn)
                } else {
                    laps_log.print("\(source.prefix(1).uppercased() + source.dropFirst()) no longer works for \(Constants.local_admin) (\(describe(error))). The account has no secureToken, so resetting it instead.", .warn)
                    previous_password = nil
                }
                do {
                    try record.changePassword(nil, toPassword: newPassword)
                } catch {
                    laps_log.print("Unable to reset the password for \(Constants.local_admin) (\(describe(error))).", .error)
                    exit(1)
                }
            }
        } else if needs_old_password {
            laps_log.print("\(Constants.local_admin) has (or may have) a secureToken and there is no stored macOSLAPS password. Set FirstPass in your configuration or run macOSLAPS -firstPass <current password>. Nothing was changed.", .error)
            exit(1)
        } else {
            // Confirmed no secureToken and no known password: a reset as root is safe.
            do {
                try record.changePassword(nil, toPassword: newPassword)
            } catch {
                laps_log.print("Unable to reset the password for \(Constants.local_admin) (\(describe(error))).", .error)
                exit(1)
            }
        }

        do {
            try record.verifyPassword(newPassword)
        } catch {
            laps_log.print("The new password could not be verified for \(Constants.local_admin) (\(describe(error))).", .error)
            _ = revert(record: record, from: newPassword, to: previous_password)
            exit(1)
        }
        return previous_password
    }

    /// Puts the account back on the previous password. Returns true on success.
    class func revert(record: ODRecord, from newPassword: String, to previousPassword: String?) -> Bool {
        guard let previous = previousPassword else {
            laps_log.print("The previous password is unknown, so the change cannot be reverted. Run macOSLAPS -resetPassword again.", .error)
            return false
        }
        do {
            try record.changePassword(newPassword, toPassword: previous)
            laps_log.print("Reverted \(Constants.local_admin) to the previous password.", .warn)
            return true
        } catch {
            laps_log.print("Unable to revert \(Constants.local_admin) to the previous password (\(describe(error))). Reset it with sysadminctl and run macOSLAPS -firstPass <password>.", .error)
            return false
        }
    }

    /// Removes the local admin's login keychain if RemoveKeychain is enabled.
    class func removeAdminKeychainIfEnabled(record: ODRecord) {
        guard Constants.remove_keychain else {
            laps_log.print("RemoveKeychain is off. Logging in as \(Constants.local_admin) may show keychain password prompts.", .warn)
            return
        }
        guard let home = (try? record.values(forAttribute: kODAttributeTypeNFSHomeDirectory))?.first as? String else {
            laps_log.print("Unable to find the home folder for \(Constants.local_admin); keychain not removed.", .warn)
            return
        }
        let keychain_path = home + "/Library/Keychains"
        guard FileManager.default.fileExists(atPath: keychain_path) else {
            laps_log.print("Keychain does not currently exist. This may be due to the fact that the user account has never been logged into and is only used for elevation...", .info)
            return
        }
        do {
            laps_log.print("Removing Keychain for local administrator account \(Constants.local_admin)...", .info)
            try FileManager.default.removeItem(atPath: keychain_path)
        } catch {
            laps_log.print("Unable to remove \(Constants.local_admin)'s Keychain (\(describe(error))). If logging in as this user you may be presented with prompts for keychain", .warn)
        }
    }

    /// Rotates the account. `staged` is the pending password when applying a staged
    /// rotation; otherwise a new password is generated.
    class func password_change(staged: String? = nil) {
        let record = connect()
        let password = staged ?? PasswordGen(length: Constants.password_length)
        CriticalSection.begin()
        if staged != nil { Staging.beginApply() }
        let previous_password = changeAndVerify(record: record, to: password)
        // Test-only: widen the window so CI can send a signal inside it.
        if let pause = ProcessInfo.processInfo.environment["MACOSLAPS_TEST_PAUSE_AFTER_CHANGE"].flatMap(Double.init) {
            Thread.sleep(forTimeInterval: min(pause, 30))
        }

        guard KeychainService.save(service: KeychainNames.current, account: Constants.local_admin, value: password) else {
            laps_log.print("Unable to save the new password to the keychain. Reverting.", .error)
            _ = revert(record: record, from: password, to: previous_password)
            exit(1)
        }
        laps_log.print("Password change has been completed locally.", .info)
        Staging.finishApply()
        CriticalSection.end()
        RunState.record("rotated")
        RunState.noteVerified(true, created: KeychainService.current?.created)
        removeAdminKeychainIfEnabled(record: record)
        if Staging.collectedThisRun {
            laps_log.print("The InventoryHook already collected this password in this run; not running it again.", .info)
        } else {
            InventoryHook.run(reason: "password change")
        }
    }
}
