// Tests for the docs site's profile builder (docs/javascripts/profile-builder.js).
// Run: node --test Tests/ProfileBuilderTests/test.js   (python3 reads the plists back)
const test = require("node:test");
const assert = require("node:assert/strict");
const { execFileSync } = require("node:child_process");
const b = require("../../docs/javascripts/profile-builder.js");
const schema = require("../../Profile Manifests/com.joshua-d-miller.macoslaps.json");

const PEM = n => `-----BEGIN CERTIFICATE-----\nAAAA${n}\n-----END CERTIFICATE-----`;
const answers = (more) => ({ mdm: "jamf", mode: "plain", account: "ladmin", admins: "", certs: "", ...more });
const readPlist = xml => JSON.parse(execFileSync("python3",
  ["-c", "import json,plistlib,sys; print(json.dumps(plistlib.loads(sys.stdin.buffer.read())))"], { input: xml }));

test("answers become settings the schema knows", () => {
  assert.deepEqual(b.fromAnswers(answers()), { LocalAdminAccount: "ladmin", Method: "Local", InventoryHook: "jamf" });
  assert.deepEqual(b.fromAnswers(answers({ mdm: "intune", mode: "device", admins: " alice \n\ngroup:helpdesk" })),
    { LocalAdminAccount: "ladmin", Method: "Local", RetrievalMode: "device", RevealGracePeriod: 4, ApprovedAdmins: ["alice", "group:helpdesk"] });
  assert.deepEqual(b.fromAnswers(answers({ mode: "ad" })), { LocalAdminAccount: "ladmin", Method: "AD", ADSchema: "legacy" });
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
  assert.deepEqual(b.settings(s), { LocalAdminAccount: "ladmin", RetrievalMode: "device", RevealGracePeriod: 4, Method: "auto", PasswordLength: 20 });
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
});

test("the .mobileconfig is a valid plist with every value intact", () => {
  const all = Object.fromEntries(Object.entries(schema.properties).filter(([, p]) => "default" in p).map(([k, p]) => [k, p.default]));
  Object.assign(all, { RemovePassChars: `<&>'"`, PasswordSeparator: " ", PreferredDC: "a\u0001b", ApprovedAdmins: ["zoë", "group:x & y"], EscrowCertificates: [PEM(1)] });
  const profile = readPlist(b.mobileconfig(all)), [payload] = profile.PayloadContent;
  assert.equal(profile.PayloadType, "Configuration");
  assert.equal(profile.PayloadScope, "System");
  assert.equal(payload.PayloadType, "com.joshua-d-miller.macoslaps");
  assert.notEqual(profile.PayloadUUID, payload.PayloadUUID);
  for (const [k, v] of Object.entries(all)) assert.deepEqual(payload[k], k === "PreferredDC" ? "ab" : v, k);
  assert.notEqual(readPlist(b.mobileconfig(all)).PayloadUUID, profile.PayloadUUID);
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
