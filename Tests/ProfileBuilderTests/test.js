/*
===============================================================================
 macOSLAPS | Tests | ProfileBuilderTests/test.js
===============================================================================
 Version:   4.0.0
 Author:    Joshua D. Miller, Claude
 Created:   2026-12-22
 Updated:   2026-12-23

 Purpose:
     Tests for the docs site's profile builder
     (docs/javascripts/profile-builder.js). No browser needed; python3
     reads the profiles back.

 Usage:
     node --test Tests/ProfileBuilderTests/test.js
===============================================================================
 CHANGELOG
===============================================================================
 Version   Date         Author    Description
 -------   ----------   -------   --------------------------------------------
 4.0.0     2026-12-23   joshua    Certificates survive opening a profile and
                        claude    changing the answers; new header and section
                                  style.
 4.0.0     2026-12-22   joshua    New file.
                        claude
===============================================================================
*/

const test = require("node:test");
const assert = require("node:assert/strict");
const { execFileSync } = require("node:child_process");
const b = require("../../docs/javascripts/profile-builder.js");
const schema = require("../../Profile Manifests/com.joshua-d-miller.macoslaps.json");

// ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
// ----------- //
// | Helpers | //
// ----------- //
// A stand-in certificate, a set of answers, and a plist reader.             //
const PEM = n => `-----BEGIN CERTIFICATE-----\nAAAA${n}\n-----END CERTIFICATE-----`;
const answers = (more) => ({ mdm: "jamf", mode: "plain", account: "ladmin", admins: "", certs: "", ...more });
const readPlist = xml => JSON.parse(execFileSync("python3",
  ["-c", "import json,plistlib,sys; print(json.dumps(plistlib.loads(sys.stdin.buffer.read())))"], { input: xml }));

// ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
// ------------------------ //
// | Answers and settings | //
// ------------------------ //
// What the answers turn into, and what is refused.                          //
test("answers become settings the schema knows", () => {
  assert.deepEqual(b.fromAnswers(answers()), { LocalAdminAccount: "ladmin", Method: "Local", InventoryHook: "jamf", AdminGroupPolicy: "report" });
  assert.deepEqual(b.fromAnswers(answers({ mdm: "intune", mode: "device", admins: " alice \n\ngroup:helpdesk" })),
    { LocalAdminAccount: "ladmin", Method: "Local", RetrievalMode: "device", RevealGracePeriod: 4, ApprovedAdmins: ["alice", "group:helpdesk"], AdminGroupPolicy: "report" });
  assert.deepEqual(b.fromAnswers(answers({ mode: "ad" })), { LocalAdminAccount: "ladmin", Method: "AD", ADSchema: "legacy", AdminGroupPolicy: "report" });
  for (const mode of ["plain", "cms", "device", "ad"])
    for (const [key, value] of Object.entries(b.fromAnswers(answers({ mode, certs: PEM(1) })))) {
      const p = schema.properties[key];
      assert.ok(p, key);
      if (p.enum) assert.ok(p.enum.includes(value), `${key}=${value}`);
    }
});

test("only certificates are kept from the pasted text", () => {
  const key = "-----BEGIN PRIVATE KEY-----\nSECRET\n-----END PRIVATE KEY-----";
  assert.deepEqual(b.fromAnswers(answers({ mode: "cms", certs: `${PEM(1)}\n${key}\n${PEM(2)}` })).EscrowCertificates, [PEM(1), PEM(2)]);
});

test("a removed or edited setting stays that way until its own answer changes", () => {
  const s = b.newState(answers());
  b.remove(s, "InventoryHook"); b.set(s, "Method", "auto"); b.set(s, "PasswordLength", 20);
  b.answer(s, { mode: "device" });
  assert.deepEqual(b.settings(s), { LocalAdminAccount: "ladmin", RetrievalMode: "device", RevealGracePeriod: 4, Method: "auto", PasswordLength: 20, AdminGroupPolicy: "report" });
  b.answer(s, { mode: "ad" });
  assert.equal(b.settings(s).Method, "AD");
  b.set(s, "LocalAdminAccount", "old"); b.answer(s, { account: "new" });
  assert.equal(b.settings(s).LocalAdminAccount, "new");
  b.set(s, "InventoryHook", "jamf");
  assert.equal(b.settings(s).InventoryHook, "jamf");
});

test("a profile that would not do what was asked is refused", () => {
  const check = (a, more) => b.problem(a, { ...b.fromAnswers(a), ...more });
  assert.equal(check(answers()), "");
  assert.match(check(answers({ account: " " })), /account/);
  assert.match(check(answers({ mode: "cms" })), /certificate/);
  assert.equal(check(answers({ mode: "cms", certs: PEM(1) })), "");
  assert.match(check(answers({ mode: "device" }), { RetrievalMode: "escrow" }), /RetrievalMode/);
  assert.match(check(answers({ mode: "ad" }), { Method: "Local" }), /Method/);
  assert.match(check(answers(), { Method: "AD" }), /Method/);
  assert.equal(check(answers({ mode: "device" }), { Method: "AD" }), "");   // device mode works with AD
});

// ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
// ------------- //
// | Downloads | //
// ------------- //
// The files the admin gets, and the scripts the page links to.              //
test("the .mobileconfig is a valid plist with every value intact", () => {
  const all = Object.fromEntries(Object.entries(schema.properties).filter(([, p]) => "default" in p).map(([k, p]) => [k, p.default]));
  Object.assign(all, { RemovePassChars: `<&>'"`, PasswordSeparator: " ", PreferredDC: "a\u0001b", ApprovedAdmins: ["zoë", "group:x & y"], EscrowCertificates: [PEM(1)] });
  const profile = readPlist(b.mobileconfig(all)), [payload, items] = profile.PayloadContent;
  assert.equal(profile.PayloadType, "Configuration");
  assert.equal(profile.PayloadScope, "System");
  assert.equal(payload.PayloadType, "com.joshua-d-miller.macoslaps");
  assert.equal(new Set([profile, payload, items].map(p => p.PayloadUUID)).size, 3);
  assert.equal(items.PayloadType, "com.apple.servicemanagement");
  assert.deepEqual(items.Rules.map(x => [x.RuleType, x.RuleValue]), [["TeamIdentifier", "9UYK4F9BSM"]]);
  for (const [k, v] of Object.entries(all)) assert.deepEqual(payload[k], k === "PreferredDC" ? "ab" : v, k);
  assert.notEqual(readPlist(b.mobileconfig(all)).PayloadUUID, profile.PayloadUUID);
});

test("only device mode gets a Notifications payload, on or off as chosen", () => {
  const notes = (s, on) => readPlist(b.mobileconfig(s, on)).PayloadContent.find(p => p.PayloadType === "com.apple.notificationsettings")?.NotificationSettings;
  for (const mode of ["plain", "cms", "ad"]) assert.equal(notes(b.fromAnswers(answers({ mode })), true), undefined, mode);
  const device = b.fromAnswers(answers({ mode: "device" }));
  assert.deepEqual(notes(device, true), [{ BundleIdentifier: "com.joshua-d-miller.macoslaps", NotificationsEnabled: true }]);
  assert.equal(notes(device, false)[0].NotificationsEnabled, false);
});

test("the Jamf Pro schema carries the choices as defaults and changes nothing else", () => {
  const before = JSON.stringify(schema);
  const out = JSON.parse(b.jamfSchema(schema, { LocalAdminAccount: "ladmin" }));
  assert.equal(out.properties.LocalAdminAccount.default, "ladmin");
  out.properties.LocalAdminAccount.default = schema.properties.LocalAdminAccount.default;
  assert.deepEqual(out, schema);
  assert.equal(JSON.stringify(schema), before);
});

test("every script the page links to exists", () => {
  const fs = require("node:fs"), path = require("node:path");
  for (const m of Object.values(b.MDMS)) for (const f of [m.escrow, m.status])
    assert.ok(fs.existsSync(path.join(__dirname, "../../integrations", f)), f);
});

// ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
// ------------------------ //
// | Converting a profile | //
// ------------------------ //
// Existing profiles, 3.x and 4.0, as different MDMs write them.             //
// Python stands in for the browser's XML parser: nested { tagName, children, textContent }.
const parse = xml => JSON.parse(execFileSync("python3", ["-c", `
import json, sys, xml.etree.ElementTree as E
def d(e): return {"tagName": e.tag, "children": [d(c) for c in e], "textContent": "".join(e.itertext())}
print(json.dumps(d(E.fromstring(sys.stdin.buffer.read()))))`], { input: xml }));
const convert = xml => b.convert(schema, b.fromPlist(parse(b.plistText(xml)).children[0]), answers());
const plist = body => `<?xml version="1.0" encoding="UTF-8"?>\n<plist version="1.0"><dict>${body}</dict></plist>`;
const LEGACY = "edu.psu.macoslaps";

test("converting never drops encryption", () => {
  const certs = body => convert(plist(`<key>Method</key><string>Local</string><key>EscrowCertificates</key><array>${body}</array>`));
  const some = certs(`<dict/><string>${PEM(1)}</string>`);
  assert.deepEqual(b.settings(some.state).EscrowCertificates, [PEM(1)]);
  assert.match(some.notes.join("\n"), /EscrowCertificates/);
  const none = certs("<dict/>").state;
  assert.equal(none.answers.mode, "cms");
  assert.match(b.problem(none.answers, b.settings(none)), /certificate/);
  // The reveal code is encrypted to them too, so device mode waits as well.
  const device = body => convert(plist(`<key>RetrievalMode</key><string>device</string><key>EscrowCertificates</key>${body}`)).state;
  for (const body of ["<dict/>", "<array><dict/></array>"]) {
    const state = device(body);
    assert.match(b.problem(state.answers, b.settings(state)), /certificate/, body);
    b.remove(state, "EscrowCertificates");
    assert.equal(b.problem(state.answers, b.settings(state)), "", body);
  }
  // Empty on purpose stays in the profile: left out, a 3.x profile's certificates would count.
  for (const body of ["<array/>", "<array><string> </string></array>"]) {
    const empty = device(body);
    assert.deepEqual([b.settings(empty).EscrowCertificates, b.problem(empty.answers, b.settings(empty))], [[], ""], body);
    // Edited since, it no longer counts as on purpose.
    b.set(empty, "EscrowCertificates", [PEM(1)]);
    assert.equal(b.problem(empty.answers, b.settings(empty)), "", body);
    b.set(empty, "EscrowCertificates", []);
    assert.match(b.problem(empty.answers, b.settings(empty)), /certificate/, body);
  }
  // Added in the list but left empty isn't on purpose.
  const added = b.newState(answers({ mode: "device" }));
  b.set(added, "EscrowCertificates", []);
  assert.match(b.problem(added.answers, b.settings(added)), /certificate/);
  // Blank entries never counted as encryption on the Mac either.
  const blank = certs("<string></string><string> </string>").state;
  assert.deepEqual([blank.answers.mode, b.problem(blank.answers, b.settings(blank))], ["plain", ""]);
});

test("changing how IT gets the password never drops encryption", () => {
  const modes = ["plain", "cms", "device", "ad"], KEY = "EscrowCertificates";
  const open = (retrieval, certs) => b.convert(schema, { Method: "Local", ...retrieval, [KEY]: certs }, answers()).state;
  const result = state => { const s = b.settings(state); return [s[KEY], b.problem(state.answers, s)]; };
  for (const retrieval of [{}, { RetrievalMode: "device" }]) for (const one of modes) for (const two of modes) for (const end of ["cms", "device"]) {
    const go = state => { for (const mode of [one, two, end]) b.answer(state, { mode }); return result(state); };
    const path = `${Object.keys(retrieval)} ${one} ${two} ${end}`;
    assert.deepEqual(go(open(retrieval, [PEM(1)])), [[PEM(1)], ""], path);
    assert.match(go(open(retrieval, [{}]))[1], /certificate/, path);
    // Empty on purpose stays so, and "encrypted" asks for a certificate.
    const [certs, why] = go(open(retrieval, []));
    assert.deepEqual([certs, why === ""], [[], end === "device"], path);
    // Added in the list of settings instead.
    const added = b.newState(answers({ mode: "device" }));
    b.set(added, KEY, [PEM(2)]);
    assert.deepEqual(go(added), [[PEM(2)], ""], path);
  }
  // Plain text, chosen outright, is plain text, and says so: the opened profile may stay installed.
  for (const body of [[PEM(1)], [{}], []]) for (const edit of [undefined, [PEM(2)], []]) {
    const state = open({}, body);
    b.answer(state, { mode: "device" });
    if (edit) b.set(state, KEY, edit);
    const kept = b.settings(state)[KEY];
    b.answer(state, { mode: "plain" });
    assert.deepEqual(result(state), [[], ""], `${body} ${edit}`);
    // Another mode brings back what the list had, or the pasted certificates if it had none.
    b.answer(state, { mode: "device" });
    assert.deepEqual(b.settings(state)[KEY], kept.length || body[0] !== PEM(1) ? kept : body, `${body} ${edit}`);
  }
  assert.ok(!(KEY in b.fromAnswers(answers())), "not written when no profile had it");
  const state = open({}, [PEM(1)]);
  // Removed on purpose stays removed while other answers change; "encrypted" brings the certificates back.
  b.answer(state, { mode: "device" }); b.remove(state, KEY); b.answer(state, { account: "other" });
  assert.deepEqual(result(state), [undefined, ""]);
  b.answer(state, { mode: "cms" });
  assert.deepEqual(result(state), [[PEM(1)], ""]);
  b.answer(state, { certs: PEM(3) });
  assert.deepEqual(result(state), [[PEM(3)], ""]);
});

test("a list where one value belongs is reported, not a crash", () => {
  const { state, notes } = convert(plist("<key>Method</key><array><string>Local</string></array><key>PasswordLength</key><integer>20</integer>"));
  assert.equal(b.settings(state).PasswordLength, 20);
  assert.match(notes.join("\n"), /Not copied.*Method/);
});

test("empty command arguments and a misspelled key in the new domain are kept", () => {
  const payload = (type, body) => `<dict><key>PayloadType</key><string>${type}</string>${body}</dict>`;
  const { state, notes } = convert(plist(`<key>PayloadContent</key><array>
    ${payload(LEGACY, "<key>PasswordSeparator</key><string>-</string>")}
    ${payload("com.joshua-d-miller.macoslaps", `<key>PasswordSeperator</key><string>.</string>
      <key>InventoryHookCommand</key><array><string>/bin/x</string><string></string><string>y</string></array>`)}</array>`));
  const s = b.settings(state);
  assert.equal(s.PasswordSeparator, ".");
  assert.deepEqual(s.InventoryHookCommand, ["/bin/x", "", "y"]);
  // Method auto: Macs that aren't bound to AD still need the escrow script.
  assert.deepEqual([s.Method, state.answers.mode], ["auto", "plain"]);
  assert.match(notes.join("\n"), /bound to Active Directory keep the password there/);
});

test("other admins are removed only when asked", () => {
  assert.equal(schema.properties.AdminGroupPolicy.default, "report");
  assert.equal(b.fromAnswers(answers({ admins: "alice" })).AdminGroupPolicy, "report");
  assert.equal(b.fromAnswers(answers({ enforce: "on" })).AdminGroupPolicy, "auto");
  const { state } = convert(plist(`<key>AdminGroupPolicy</key><string>enforce</string>`));
  assert.ok(state.answers.enforce);
  assert.equal(b.settings(state).AdminGroupPolicy, "enforce");
  // Said outright: a 3.x profile that stays installed would otherwise still remove them.
  b.answer(state, { enforce: null });
  assert.equal(b.settings(state).AdminGroupPolicy, "report");
});

test("the 3.x example converts, and keeps 3.x's choice of Method to the Mac", () => {
  const { state, notes } = convert(require("node:fs").readFileSync(require("node:path").join(__dirname, "../../PLIST Example/edu.psu.macoslaps.plist"), "utf8"));
  const s = b.settings(state);
  assert.deepEqual([s.DaysTillExpiration, s.LocalAdminAccount, s.PasswordLength, s.RemovePassChars, s.Method], [30, "admin", 14, "{}[]|", "auto"]);
  assert.equal(b.problem(state.answers, s), "");
  assert.match(notes.join("\n"), /Method/);
  assert.ok(s.AdminGroupPolicy === "report" && !state.answers.enforce, "converting never turns admin removal on");
});

test("a 3.x profile's values are read the way macOSLAPS reads them", () => {
  const inner = `<key>PayloadType</key><string>${LEGACY}</string><key>PayloadUUID</key><string>x</string>
    <key>Method</key><string>local</string><key>LocalAdminAccount</key><string>ladmin</string>
    <key>PasswordLength</key><string>16</string><key>RemoveKeychain</key><string>no</string>
    <key>PasswordSeperator</key><string>.</string><key>ExclusionSets</key><string>Symbols</string>
    <key>PasswordRequirements</key><dict><key>upper</key><integer>2</integer></dict>
    <key>DaysTillExpiration</key><integer>0</integer><key>FirstPass</key><string>hunter2</string><key>Bogus</key><true/>`;
  // Bytes around the XML, as in a signed profile.
  const { state, notes } = convert("\u0000junk" + plist(`<key>PayloadContent</key><array><dict>${inner}</dict>
    <dict><key>PayloadType</key><string>com.apple.TCC</string></dict></array>`) + "junk");
  const s = b.settings(state), said = notes.join("\n");
  assert.deepEqual([s.Method, s.LocalAdminAccount, s.PasswordLength, s.RemoveKeychain, s.PasswordSeparator, s.ExclusionSets],
    ["Local", "ladmin", 16, false, ".", ["symbols"]]);
  assert.deepEqual(s.PasswordRequirements, { Lowercase: 0, Uppercase: 2, Number: 0, Symbol: 0 });
  assert.ok(!("DaysTillExpiration" in s) && !("FirstPass" in s) && !("Bogus" in s));
  for (const word of [/DaysTillExpiration/, /FirstPass/, /Bogus/, /com\.apple\.TCC/]) assert.match(said, word);
  assert.ok(!said.includes("hunter2"));
});

test("Jamf Pro's wrapping is unwrapped, and the new domain wins", () => {
  const forced = (domain, days) => `<key>${domain}</key><dict><key>Forced</key><array><dict><key>mcx_preference_settings</key>
    <dict><key>DaysTillExpiration</key><integer>${days}</integer><key>ApprovedAdmins</key><array><string>alice</string></array></dict></dict></array></dict>`;
  const { state, notes } = convert(plist(`<key>PayloadContent</key><array><dict><key>PayloadType</key><string>com.apple.ManagedClient.preferences</string>
    <key>PayloadContent</key><dict>${forced("com.joshua-d-miller.macoslaps", 7)}${forced(LEGACY, 90)}</dict></dict></array>`));
  assert.equal(b.settings(state).DaysTillExpiration, 7);
  assert.equal(state.answers.admins, "alice");
  // Written for an earlier 4.0 prerelease, which removed the others by default.
  assert.match(notes.join("\n"), /only lists other admins/);
});

test("escrow certificates survive, as PEM or base64, and set the answer", () => {
  const { state } = convert(plist(`<key>Method</key><string>Local</string><key>EscrowCertificates</key><array><string>${PEM(1)}</string><data>QUJD</data></array>`));
  assert.equal(state.answers.mode, "cms");
  assert.deepEqual(b.settings(state).EscrowCertificates, [PEM(1), "-----BEGIN CERTIFICATE-----\nQUJD\n-----END CERTIFICATE-----"]);
});

test("a file without macOSLAPS settings is refused", () => {
  assert.throws(() => convert(plist("<key>PayloadContent</key><array/>")), /no macOSLAPS settings/);
  assert.throws(() => b.plistText("bplist00..."), /plutil/);
  assert.throws(() => b.plistText("hello"), /isn't/);
});
