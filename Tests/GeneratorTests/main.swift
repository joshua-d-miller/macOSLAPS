/*
===============================================================================
 macOSLAPS | Tests | main.swift
===============================================================================
 Version:   4.0.0
 Author:    Joshua D. Miller, Claude
 Created:   2026-11-09
 Updated:   2026-12-22

 Purpose:
     Unit tests for PasswordGenerator
     (macOSLAPS/Extensions/PasswordPolicy.swift). No Xcode project or root
     needed.

 Usage:
     swiftc -O macOSLAPS/Extensions/PasswordPolicy.swift \
         macOSLAPS/Extensions/PassphraseWords.swift \
         Tests/GeneratorTests/main.swift -o generator-tests
     ./generator-tests
===============================================================================
 CHANGELOG
===============================================================================
 Version   Date         Author    Description
 -------   ----------   -------   --------------------------------------------
 4.0.0     2026-12-22   joshua    PasswordStyle passphrase.
                        claude
 4.0.0     2026-11-17   joshua    checkChosen (-newPassword).
                        claude
 4.0.0     2026-11-11   joshua    New file.
                        claude
                                  New header and section style.
===============================================================================
*/

import Foundation

// ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
// ---------- //
// | Checks | //
// ---------- //
// Counting checks and failures.                                             //
var failures = 0
var checks = 0

func expect(_ condition: Bool, _ message: @autoclosure () -> String) {
    checks += 1
    if !condition {
        failures += 1
        print("FAIL: \(message())")
    }
}

func expectThrows(_ policy: PasswordPolicy, _ expected: PasswordGenerationError, _ name: String) {
    do {
        let pw = try PasswordGenerator.generate(policy: policy)
        expect(false, "\(name): expected \(expected), got password of length \(pw.count)")
    } catch let error as PasswordGenerationError {
        expect(error == expected, "\(name): expected \(expected), got \(error)")
    } catch {
        expect(false, "\(name): unexpected error \(error)")
    }
}

func generateOrFail(_ policy: PasswordPolicy, _ name: String) -> String? {
    do {
        return try PasswordGenerator.generate(policy: policy)
    } catch {
        expect(false, "\(name): \(error)")
        return nil
    }
}

func count(_ s: String, _ cls: PasswordCharacterClass) -> Int { s.filter { cls.contains($0) }.count }

// ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
// --------------------- //
// | Issue regressions | //
// --------------------- //
// #109, #93 and requirement counts.                                         //

// #121 / #109: exact length, no off-by-one.
for length in [1, 8, 12, 16, 17, 64] {
    if let pw = generateOrFail(PasswordPolicy(length: length), "length \(length)") {
        expect(pw.count == length, "length \(length): got \(pw.count)")
    }
}

// #109: the reporter's exact settings. 12 characters in groups of 4, separators extra, and
// every character in RemovePassChars honored (they saw `_` and `{`).
let issue109 = PasswordPolicy(length: 12, excludedCharacters: Set("{)^'\"}):;<|>,/\\-.+~`_"),
                              grouping: 4, separator: "-")
for i in 0..<2000 {
    guard let pw = generateOrFail(issue109, "#109 run \(i)") else { break }
    expect(pw.count == 14, "#109: \(pw) has length \(pw.count), expected 14 (12 + 2 separators)")
    let groups = pw.split(separator: "-", omittingEmptySubsequences: false)
    expect(groups.count == 3 && groups.allSatisfy { $0.count == 4 }, "#109: bad grouping \(pw)")
    let body = groups.joined()
    expect(!body.contains(where: { issue109.excludedCharacters.contains($0) }), "#109: excluded character in \(pw)")
}

// #93: 2 of each class in 14 characters must always succeed and be satisfied.
let issue93 = PasswordPolicy(length: 14, excludedCharacters: Set("{}[]|"),
                             requirements: ["Lowercase": 2, "Uppercase": 2, "Number": 2, "Symbol": 2])
for i in 0..<2000 {
    guard let pw = generateOrFail(issue93, "#93 run \(i)") else { break }
    for cls in PasswordCharacterClass.allCases {
        expect(count(pw, cls) >= 2, "#93: \(pw) has \(count(pw, cls)) \(cls.rawValue)")
    }
}

// Requirement of exactly one class must not stop the others being met (old && loop bug).
let single = PasswordPolicy(length: 12, requirements: ["Uppercase": 1, "Number": 3])
for _ in 0..<2000 {
    guard let pw = generateOrFail(single, "single") else { break }
    expect(count(pw, .Uppercase) >= 1 && count(pw, .Number) >= 3, "requirements not met: \(pw)")
}

// Multiple ExclusionSets all apply (old code only applied the last).
let noLettersNoSymbols = PasswordPolicy(length: 20, exclusionSets: ["symbols", "letters"])
for _ in 0..<500 {
    guard let pw = generateOrFail(noLettersNoSymbols, "exclusion sets") else { break }
    expect(pw.allSatisfy { $0.isASCII && $0.isNumber }, "exclusion sets: \(pw) is not digits only")
}

// #118: printable ASCII only.
for _ in 0..<2000 {
    guard let pw = generateOrFail(PasswordPolicy(length: 32), "ascii") else { break }
    expect(pw.unicodeScalars.allSatisfy { (33...126).contains($0.value) }, "non-printable or non-ASCII in \(pw.debugDescription)")
}

// ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
// ------------------ //
// | Readable style | //
// ------------------ //
// Grouped, without look-alike characters.                                   //
let readable = PasswordPolicy(length: 16, grouping: 4, separator: "-", style: "readable")
for _ in 0..<2000 {
    guard let pw = generateOrFail(readable, "readable") else { break }
    let body = pw.replacingOccurrences(of: "-", with: "")
    expect(body.count == 16 && body.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }, "readable: \(pw)")
    expect(!body.contains(where: { PasswordPolicy.lookAlikes.contains($0) }), "readable has a look-alike: \(pw)")
}
expectThrows(PasswordPolicy(length: 12, requirements: ["Symbol": 1], style: "readable"),
             .requirementUnsatisfiable("Symbol"), "readable with a symbol requirement")

// ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
// -------------------- //
// | Passphrase style | //
// -------------------- //
// Copper-Lantern-Orbit-Meadow-Tulip-82: words, then a number.               //
expect(passphraseWords.count == 7772 && Set(passphraseWords).count == 7772, "word list: \(passphraseWords.count) words")
expect(passphraseWords.allSatisfy { (3...9).contains($0.count) && $0.allSatisfy { ("a"..."z").contains($0) } },
       "word list: only 3 to 9 lowercase letters")
let known = Set(passphraseWords.map(\.capitalized))
/// The words and the number of a passphrase, or nil if it isn't one.
func parts(_ pw: String, _ separator: String = "-") -> (words: [String], number: String)? {
    var p = pw.components(separatedBy: separator)
    guard let number = p.popLast(), number.allSatisfy(\.isNumber), p.allSatisfy(known.contains) else { return nil }
    return (p, number)
}
var seen = Set<String>()
for _ in 0..<2000 {
    guard let pw = generateOrFail(PasswordPolicy(length: 12, style: "passphrase"), "passphrase") else { break }
    let p = parts(pw)
    expect(p?.words.count == 5 && p?.number.count == 2, "passphrase: \(pw) is not five words and two digits")
    seen.formUnion(p?.words ?? [])
}
// 10,000 draws from 7772 words leave about 28% unseen.
expect(seen.count > 5_200, "passphrase: only \(seen.count) different words in 2000 passphrases")
if let pw = generateOrFail(PasswordPolicy(length: 12, style: "passphrase", words: 7), "seven words") {
    expect(parts(pw)?.words.count == 7, "PassphraseWords 7: \(pw)")
}
if let pw = generateOrFail(PasswordPolicy(length: 80, style: "passphrase"), "long passphrase") {
    expect((parts(pw).map { $0.words.joined().count + $0.number.count } ?? 0) >= 80, "PasswordLength is a minimum: \(pw)")
}
for _ in 0..<500 {
    guard let pw = generateOrFail(PasswordPolicy(length: 12, excludedCharacters: Set("lO0'"), separator: ".", style: "passphrase"),
                                  "passphrase exclusions") else { break }
    expect(parts(pw, ".") != nil && !pw.contains(where: { "lO0'".contains($0) }), "passphrase has an excluded character: \(pw)")
}
let everyKind = PasswordPolicy(length: 12, requirements: ["Uppercase": 5, "Lowercase": 4, "Number": 3, "Symbol": 5], style: "passphrase")
if let pw = generateOrFail(everyKind, "passphrase requirements") {
    expect(PasswordCharacterClass.allCases.allSatisfy { count(pw, $0) >= everyKind.requiredCount($0) }, "passphrase requirements: \(pw)")
}
func passphraseFails(_ policy: PasswordPolicy, _ name: String) {
    do { let pw = try PasswordGenerator.generate(policy: policy); expect(false, "\(name): got \(pw)") } catch PasswordGenerationError.passphrase { checks += 1 } catch {
        expect(false, "\(name): \(error)")
    }
}
passphraseFails(PasswordPolicy(length: 12, requirements: ["Uppercase": 6], style: "passphrase"), "more capitals than words")
passphraseFails(PasswordPolicy(length: 12, requirements: ["Symbol": 1], separator: "", style: "passphrase"), "a symbol without a separator")
passphraseFails(PasswordPolicy(length: 12, excludedCharacters: Set("aeio"), style: "passphrase"), "too few words left")
passphraseFails(PasswordPolicy(length: 12, exclusionSets: ["letters"], style: "passphrase"), "letters excluded")
passphraseFails(PasswordPolicy(length: 12, exclusionSets: ["numbers"], style: "passphrase"), "numbers excluded")
// Separators are extra, as with grouping: ExclusionSets symbols doesn't remove them.
if let pw = generateOrFail(PasswordPolicy(length: 12, exclusionSets: ["symbols"], style: "passphrase"), "symbols excluded") {
    expect(parts(pw) != nil, "passphrase with symbols excluded: \(pw)")
}
if let pw = generateOrFail(PasswordPolicy(length: 12, exclusionSets: ["symbols"], separator: "", style: "passphrase"), "no separator") {
    expect(pw.allSatisfy { $0.isLetter || $0.isNumber }, "passphrase without a separator: \(pw)")
}

// ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
// ----------------------------- //
// | Impossible policies throw | //
// ----------------------------- //

expectThrows(PasswordPolicy(length: 0), .invalidLength(0), "zero length")
expectThrows(PasswordPolicy(length: 8, exclusionSets: ["symbols", "letters", "numbers"]), .emptyAlphabet, "empty alphabet")
expectThrows(PasswordPolicy(length: 8, exclusionSets: ["symbols"], requirements: ["Symbol": 1]),
             .requirementUnsatisfiable("Symbol"), "symbol required but excluded")
expectThrows(PasswordPolicy(length: 6, requirements: ["Uppercase": 3, "Number": 4]),
             .requirementsExceedLength(required: 7, length: 6), "requirements exceed length")

// ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
// ----------------------- //
// | Grouping edge cases | //
// ----------------------- //

if let pw = generateOrFail(PasswordPolicy(length: 10, grouping: 4, separator: "-"), "uneven groups") {
    expect(pw.count == 12 && pw.split(separator: "-").map(\.count) == [4, 4, 2], "uneven grouping: \(pw)")
}
// "-" is an ordinary character when no grouping happens, so exclude it to make the check meaningful.
if let pw = generateOrFail(PasswordPolicy(length: 8, excludedCharacters: ["-"], grouping: 8, separator: "-"), "group >= length") {
    expect(pw.count == 8 && !pw.contains("-"), "grouping >= length should not add separators: \(pw)")
}
// The separator is never used as a password character when grouping.
for _ in 0..<500 {
    guard let pw = generateOrFail(PasswordPolicy(length: 16, grouping: 4, separator: "-"), "separator excluded") else { break }
    expect(pw.filter { $0 == "-" }.count == 3, "separator appears inside a group: \(pw)")
}

// ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
// ---------------------------- //
// | Randomized property test | //
// ---------------------------- //
// Random policies; every rule must hold on every password.                  //

var rng = SystemRandomNumberGenerator()
let sets = ["symbols", "letters", "numbers"]
var generated = 0
for _ in 0..<10_000 {
    let length = Int.random(in: 1...40, using: &rng)
    var policy = PasswordPolicy(length: length)
    policy.excludedCharacters = Set((0..<Int.random(in: 0...15, using: &rng)).map { _ in
        Character(UnicodeScalar(UInt8.random(in: 33...126, using: &rng)))
    })
    if Bool.random(using: &rng) { policy.exclusionSets = [sets.randomElement(using: &rng)!] }
    for cls in PasswordCharacterClass.allCases where Bool.random(using: &rng) {
        policy.requirements[cls.rawValue] = Int.random(in: 0...3, using: &rng)
    }
    if Bool.random(using: &rng) {
        policy.grouping = Int.random(in: 1...8, using: &rng)
        policy.separator = ["-", "_", ".", " "].randomElement(using: &rng)!
    }
    do {
        let pw = try PasswordGenerator.generate(policy: policy)
        try PasswordGenerator.validate(pw, policy: policy)
        generated += 1
    } catch PasswordGenerationError.validationFailed(let reason) {
        expect(false, "property: \(reason) for \(policy)")
    } catch {
        // An impossible policy may throw, but only for a reason that is really true.
        if case PasswordGenerationError.requirementsExceedLength(let required, _) = error {
            expect(required > policy.length, "property: wrongly rejected \(policy)")
        }
    }
}
expect(generated > 5_000, "property: only \(generated) of 10000 random policies generated")

// -newPassword: a chosen password is checked against the same settings.
func chosenOK(_ pw: String, _ policy: PasswordPolicy) -> Bool { (try? PasswordGenerator.checkChosen(pw, policy: policy)) != nil }
let chosenPolicy = PasswordPolicy(length: 12, excludedCharacters: ["|"], requirements: ["Number": 2])
expect(chosenOK("Chosen-Pass-24", chosenPolicy), "chosen: a password meeting the settings is accepted")
expect(chosenOK("Chosen-Pass-24-and-longer", chosenPolicy), "chosen: longer than PasswordLength is fine")
expect(!chosenOK("Short-24", chosenPolicy), "chosen: shorter than PasswordLength is refused")
expect(!chosenOK("Chosen|Pass-24", chosenPolicy), "chosen: an excluded character is refused")
expect(!chosenOK("Chosen-Pass-x4", chosenPolicy), "chosen: too few numbers is refused")
expect(!chosenOK("Chosen-Pass-24", PasswordPolicy(length: 12, style: "readable")), "chosen: symbols refused with PasswordStyle readable")
expect(chosenOK("ABCD-EFGH-JKMN", PasswordPolicy(length: 12, grouping: 4, separator: "-", style: "readable")), "chosen: separators don't count toward the length")
let phrase = "Banana-Cactus-Cabana-Attach-Cramp-24"
expect(chosenOK(phrase, PasswordPolicy(length: 12, exclusionSets: ["symbols"], style: "passphrase")), "chosen: a passphrase's separators are allowed, as when generated")
expect(chosenOK(phrase, PasswordPolicy(length: 12, requirements: ["Symbol": 1], style: "passphrase")), "chosen: a passphrase's separators count as symbols, as when generated")

print("\(checks) checks, \(failures) failures")
exit(failures == 0 ? 0 : 1)
