/*
===============================================================================
 macOSLAPS | Password Tools | GeneratePassword.swift
===============================================================================
 Version:   4.0.0
 Author:    Joshua D. Miller, Claude
 Created:   2017-06-13
 Updated:   2026-12-22

 Purpose:
     Builds a PasswordPolicy from the preferences and generates a password
     with PasswordGenerator (Extensions/PasswordPolicy.swift).
===============================================================================
 CHANGELOG
===============================================================================
 Version   Date         Author    Description
 -------   ----------   -------   --------------------------------------------
 4.0.0     2026-12-22   joshua    PasswordStyle passphrase works;
                        claude    PassphraseWords.
 4.0.0     2026-11-17   joshua    Uses the -newPassword password when given.
                        claude
 4.0.0     2026-11-11   joshua    Uses PasswordPolicy: exact length,
                        claude    requirements always met, every excluded
                                  character honored (#109, #93, #121).

                                  New header and section style.
===============================================================================
*/

import Foundation

// ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
// ---------------------------- //
// | Policy from the settings | //
// ---------------------------- //
// PasswordLength, requirements, exclusions, grouping and style.             //
func currentPasswordPolicy(length: Int) -> PasswordPolicy {
    var style = (GetPreference(preference_key: "PasswordStyle") as? String ?? "random").lowercased()
    if !["random", "readable", "passphrase"].contains(style) {
        laps_log.print("Unknown PasswordStyle \"\(style)\". Using random.", .warn)
        style = "random"
    }
    var grouping = GetPreference(preference_key: "PasswordGrouping") as! Int
    var separator = GetPreference(preference_key: "PasswordSeparator") as! String
    // Readable passwords are meant to be read aloud: group them by 4 unless told otherwise.
    if style == "readable" && grouping == 0 {
        grouping = 4
        if separator.isEmpty { separator = "-" }
    }
    if style == "passphrase" { grouping = 0 }   // the words are the groups
    return PasswordPolicy(
        length: length,
        excludedCharacters: Set(Constants.characters_to_remove),
        exclusionSets: Constants.character_exclusion_sets ?? [],
        requirements: Constants.passwordrequirements,
        grouping: grouping,
        separator: separator,
        style: style,
        words: min(10, max(4, GetPreference(preference_key: "PassphraseWords") as! Int))
    )
}

// ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
// -------------- //
// | Generating | //
// -------------- //
// A new password, or the run stops with the policy's error.                 //
// Generate a randomized password from printable ASCII using the configured policy
func PasswordGen(length: Int) -> String {
    // -newPassword: the password given (already checked against the settings).
    if let chosen = Constants.new_password { return chosen }
    let policy = currentPasswordPolicy(length: length)
    for name in policy.unknownExclusionSets {
        laps_log.print("Unknown ExclusionSets value \"\(name)\" ignored. Valid values: symbols, letters, numbers.", .warn)
    }
    do {
        return try PasswordGenerator.generate(policy: policy)
    } catch {
        laps_log.print("Unable to generate a password: \(error). Please adjust your password settings.", .error)
        exit(1)
    }
}
