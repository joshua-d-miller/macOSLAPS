/*
===============================================================================
 macOSLAPS | Docs | profile-builder.js
===============================================================================
 Version:   4.0.0
 Author:    Joshua D. Miller, Claude
 Created:   2026-12-22
 Updated:   2026-12-23

 Purpose:
     The profile builder on the docs site (docs/profile-builder.md). Turns
     a few answers into settings, lets the admin add, change or remove any
     of them, and saves a .mobileconfig or a Jamf Pro custom schema. It can
     also open an existing profile, 3.x included, and convert it.
     All of it runs in the browser; nothing is uploaded. The settings come
     from settings.json, a link to the Jamf Pro schema in
     "Profile Manifests/".

 Tests:
     node --test Tests/ProfileBuilderTests/test.js
===============================================================================
 CHANGELOG
===============================================================================
 Version   Date         Author    Description
 -------   ----------   -------   --------------------------------------------
 4.0.0     2026-12-23   joshua    Opening a profile or changing the answers
                        claude    never drops encryption. SimpleMDM: its job
                                  log keeps the script's output. New header
                                  and section style.
 4.0.0     2026-12-22   joshua    New file. Converts 3.x profiles; adds the
                        claude    Managed Login Items payload and, in device
                                  mode, Notifications.
===============================================================================
*/

// In a function: the site's instant navigation can run this file twice.
(() => {
  // ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
  // ------------------- //
  // | Names and links | //
  // ------------------- //
  // The preference domain, and each MDM's name and scripts.                 //
  const DOMAIN = "com.joshua-d-miller.macoslaps";
  const REPO = "https://github.com/joshua-d-miller/macOSLAPS/blob/main/integrations/";
  // A shared password must not sit in a downloaded file.
  const NOT_OFFERED = ["FirstPass"];

  const MDMS = {
    jamf: { name: "Jamf Pro", as: "extension attributes", escrow: "jamf/macOSLAPS-Escrow-EA.zsh", status: "jamf/macOSLAPS-Status-EA.zsh" },
    intune: { name: "Microsoft Intune", as: "custom attributes for macOS", escrow: "intune/macOSLAPS-Escrow-CustomAttribute.zsh", status: "intune/macOSLAPS-Status-CustomAttribute.zsh" },
    simplemdm: { name: "SimpleMDM", as: "recurring script jobs that store their output in a custom attribute. macOSLAPS hasn't been tested with SimpleMDM yet, so try one Mac first. Its job log also keeps what a script printed, so set EscrowCertificates to encrypt it, in device mode too", escrow: "generic/macOSLAPS-Escrow.zsh", status: "generic/macOSLAPS-Status.zsh" },
    other: { name: "your MDM", as: "custom inventory scripts that run as root. Workspace ONE has its own in integrations/workspace-one", escrow: "generic/macOSLAPS-Escrow.zsh", status: "generic/macOSLAPS-Status.zsh" },
  };

  // ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
  // ------------------------ //
  // | Answers and settings | //
  // ------------------------ //
  // The answers give a set of settings; the admin's own changes go on top.  //
  const lines = text => text.split("\n").map(s => s.trim()).filter(Boolean);
  const certificates = text => text.match(/-----BEGIN CERTIFICATE-----[\s\S]*?-----END CERTIFICATE-----/g) || [];

  function fromAnswers(a) {
    const s = { LocalAdminAccount: a.account.trim(), Method: a.mode === "ad" ? "AD" : "Local" };
    if (a.mode === "ad") s.ADSchema = "legacy";
    // In device mode they encrypt the reveal code.
    const certs = certificates(a.certs);
    if (a.mode === "cms" || (a.mode === "device" && certs.length)) s.EscrowCertificates = certs;
    // Said outright, as the opened profile and its certificates may stay installed.
    if (a.mode === "plain" && a.hadCertificates) s.EscrowCertificates = [];
    if (a.mode === "device") { s.RetrievalMode = "device"; s.RevealGracePeriod = 4; }
    if (a.mdm === "jamf" && a.mode !== "ad") s.InventoryHook = "jamf";
    if (lines(a.admins).length) s.ApprovedAdmins = lines(a.admins);
    // Always written: a 3.x profile that stays installed fills in whatever this one leaves out.
    s.AdminGroupPolicy = a.enforce ? "auto" : "report";
    return s;
  }

  // changes: what the admin did in the list, over the answers (undefined: removed).
  // parked: the certificate list, while plain text is chosen.
  const newState = answers => ({ answers, changes: {}, parked: undefined });
  const set = (state, key, value) => { state.changes[key] = value; };
  const remove = (state, key) => { state.changes[key] = undefined; };
  const settings = state => Object.fromEntries(
    Object.entries({ ...fromAnswers(state.answers), ...state.changes }).filter(([, v]) => v !== undefined));
  function answer(state, more) {
    const { mode, certs } = state.answers, before = fromAnswers(state.answers);
    Object.assign(state.answers, more);
    const a = state.answers, after = fromAnswers(a);
    // A new answer replaces a change to the same setting, and only that one.
    for (const key of Object.keys({ ...before, ...after }))
      if (key !== "EscrowCertificates" && JSON.stringify(before[key]) !== JSON.stringify(after[key])) delete state.changes[key];
    // Another mode alone never drops certificates: only new ones do, or those pasted before if the list has none.
    if (a.certs !== certs || (a.mode !== mode && certificates(a.certs).length && !state.changes.EscrowCertificates?.length))
      delete state.changes.EscrowCertificates;
    if (a.mode !== mode && a.mode === "plain") {
      state.parked = state.changes.EscrowCertificates;
      delete state.changes.EscrowCertificates;
    } else if (a.mode !== mode && mode === "plain") {
      if (state.parked && !state.changes.EscrowCertificates) state.changes.EscrowCertificates = state.parked;
      state.parked = undefined;
    }
  }

  // ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
  // ------------------------ //
  // | Checks before saving | //
  // ------------------------ //
  // Stops a download that wouldn't do what was asked, such as encryption    //
  // without a certificate.                                                  //
  // Why this profile wouldn't do what the answers say, or "".
  function problem(a, s) {
    if (!(s.LocalAdminAccount || "").trim()) return "Enter the local admin account's short name.";
    // noCertificates: the opened profile's own empty list, fine until it's edited (then it's another array).
    if ((a.mode === "cms" || (a.mode !== "plain" && s.EscrowCertificates && s.EscrowCertificates !== a.noCertificates)) && !(s.EscrowCertificates || []).length)
      return "Paste at least one certificate (PEM). Without one, the password or reveal code would be collected in plain text."
        + (a.mode === "cms" ? "" : " If you don't want encryption, remove EscrowCertificates above.");
    if (a.mode === "device" && s.RetrievalMode !== "device")
      return "Device mode needs RetrievalMode set to device. Without it, the MDM would collect the password itself.";
    if (a.mode !== "device" && (a.mode === "ad") !== (s.Method === "AD") && (s.Method ?? "auto") !== "auto")
      return `You chose ${a.mode === "ad" ? "Active Directory" : "your MDM"} for the password, but Method is ${s.Method}.`;
    return "";
  }

  // ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
  // --------------------- //
  // | Reading a profile | //
  // --------------------- //
  // Finds the macOSLAPS settings in a .mobileconfig or .plist, and reads    //
  // each value the way macOSLAPS does.                                      //
  const LEGACY_DOMAIN = "edu.psu.macoslaps";
  // Same aliases as macOSLAPS/Preferences/Preferences.swift.
  const KEY_ALIASES = { PasswordSeperator: "PasswordSeparator" };
  const REQUIREMENTS = { upper: "Uppercase", lower: "Lowercase", number: "Number", symbol: "Symbol" };

  // The XML inside a .mobileconfig or .plist (a signed profile wraps it in other bytes).
  function plistText(text) {
    if (text.startsWith("bplist")) throw new Error("This is a binary property list. Convert it first: plutil -convert xml1 <file>");
    const xml = text.match(/<\?xml[\s\S]*<\/plist>/);
    if (!xml) throw new Error("This isn't a configuration profile or a property list.");
    return xml[0];
  }
  // An XML element of a plist, as a JavaScript value.
  function fromPlist(e) {
    const items = [...e.children];
    if (e.tagName === "dict") return Object.fromEntries(items.flatMap((c, i) =>
      c.tagName === "key" && items[i + 1] ? [[c.textContent, fromPlist(items[i + 1])]] : []));
    if (e.tagName === "array") return items.map(fromPlist);
    if (e.tagName === "integer" || e.tagName === "real") return Number(e.textContent);
    if (e.tagName === "true" || e.tagName === "false") return e.tagName === "true";
    return e.textContent;
  }

  const isDict = v => typeof v === "object" && v !== null && !Array.isArray(v);
  const pem = c => c.includes("-----BEGIN") ? c
    : `-----BEGIN CERTIFICATE-----\n${c.replace(/\s/g, "").replace(/(.{64})(?=.)/g, "$1\n")}\n-----END CERTIFICATE-----`;
  // A value as macOSLAPS would read it ("16" is a number, "no" is false), or undefined.
  function coerce(p, v) {
    if (p.type === "object") {
      if (!isDict(v)) return undefined;
      const out = { ...p.default };
      for (const [k, x] of Object.entries(v)) {
        const name = REQUIREMENTS[k.toLowerCase().replace(/case$|s$/, "")];
        if (name) out[name] = coerce(p.properties[name], x) ?? 0;
      }
      return out;
    }
    if (p.type === "array") {
      const list = (Array.isArray(v) ? v : [v]).map(x => coerce(p.items, x)).filter(x => x !== undefined);
      return list.length || Array.isArray(v) ? list : undefined;
    }
    if (isDict(v) || Array.isArray(v)) return undefined;
    const text = String(v).trim();
    if (p.type === "boolean") return { true: true, yes: true, 1: true, false: false, no: false, 0: false }[text.toLowerCase()];
    if (p.type === "integer") {
      const n = Number(text);
      return /^-?\d+$/.test(text) && n >= (p.minimum ?? n) && n <= (p.maximum ?? n) ? n : undefined;
    }
    if (p.enum) return p.enum.find(x => x.toLowerCase() === text.toLowerCase().replace(/^active ?directory$/, "ad"));
    return String(v);
  }

  // The settings for each macOSLAPS domain in a profile, however its MDM wrapped them.
  function findSettings(profile) {
    const found = {}, others = [];
    const add = (domain, s) => { found[domain] = { ...found[domain], ...s }; };
    if (!Array.isArray(profile.PayloadContent)) { add(LEGACY_DOMAIN, profile); return { found, others }; }
    for (const payload of profile.PayloadContent.filter(isDict)) {
      if ([DOMAIN, LEGACY_DOMAIN].includes(payload.PayloadType)) { add(payload.PayloadType, payload); continue; }
      let ours = false;
      for (const domain of [DOMAIN, LEGACY_DOMAIN]) for (const forced of payload.PayloadContent?.[domain]?.Forced || []) {
        add(domain, forced.mcx_preference_settings); ours = true;
      }
      if (!ours) others.push(payload.PayloadType);
    }
    return { found, others };
  }

  // ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
  // ------------------------ //
  // | Converting a profile | //
  // ------------------------ //
  // Fills in the answers and settings from it, and says what wasn't copied  //
  // or needs a look.                                                        //
  // The builder's state for an existing profile, and what the admin should know.
  function convert(schema, profile, answers) {
    const { found, others } = findSettings(isDict(profile) ? profile : {});
    const notes = [], imported = {}, unread = [], unknown = [];
    // In one domain, the right spelling wins.
    const named = s => ({
      ...Object.fromEntries(Object.entries(KEY_ALIASES).filter(([wrong]) => wrong in s).map(([wrong, key]) => [key, s[wrong]])),
      ...Object.fromEntries(Object.entries(s).filter(([key]) => !(key in KEY_ALIASES))),
    });
    // The new domain wins key by key, as on the Mac.
    const given = { ...named(found[LEGACY_DOMAIN] || {}), ...named(found[DOMAIN] || {}) };
    for (const [key, value] of Object.entries(given)) {
      const p = schema.properties[key];
      if (key.startsWith("Payload")) continue;
      if (!p) { unknown.push(key); continue; }
      if (NOT_OFFERED.includes(key)) { notes.push(`${key} was left out, so the password isn't in the new file. See “The account's current password” below.`); continue; }
      const v = coerce(p, value);
      if (v === undefined) unread.push(key); else imported[key] = v;
      if (Array.isArray(value) && Array.isArray(v) && v.length < value.length) notes.push(`${key}: ${value.length - v.length} of ${value.length} entries can't be used, so they weren't copied.`);
    }
    if (!Object.keys(imported).length) throw new Error("There are no macOSLAPS settings in this file.");
    // Kept, even if no certificate could be read: the download waits for one. Blank entries don't count, as on the Mac.
    const encrypted = [given.EscrowCertificates ?? []].flat().some(c => typeof c !== "string" || c.trim());
    // An empty list stays too: left out, a 3.x profile's certificates would count.
    if (encrypted || imported.EscrowCertificates) imported.EscrowCertificates = (imported.EscrowCertificates || []).filter(c => c.trim()).map(pem);

    const from3x = !("Method" in imported) && !found[DOMAIN];
    imported.Method ??= "auto";
    if (from3x)
      notes.push("Your profile doesn't set Method. 3.x used Active Directory then; 4.0 uses it only on Macs bound to it, and stores the password for your MDM on the others. Check that Method below is what you want.");
    else if (imported.Method === "auto" && imported.RetrievalMode !== "device")
      notes.push("Method is auto: Macs bound to Active Directory keep the password there, and your MDM collects it from the others.");
    if (imported.ApprovedAdmins?.length && !("AdminGroupPolicy" in imported))
      notes.push("Your profile lists approved admins but doesn't set AdminGroupPolicy. macOSLAPS now only lists other admins then. Tick “Remove every other admin” if you want them removed.");
    if (unread.length) notes.push(`Not copied, because the value isn't valid (macOSLAPS uses its default): ${unread.join(", ")}.`);
    if (unknown.length) notes.push(`Not macOSLAPS settings, so not copied: ${unknown.join(", ")}.`);
    if (others.length) notes.push(`Other payloads in the file, not copied: ${others.join(", ")}.`);

    const state = newState({
      ...answers, hadCertificates: "EscrowCertificates" in imported, noCertificates: encrypted ? undefined : imported.EscrowCertificates,
      mode: imported.RetrievalMode === "device" ? "device" : imported.Method === "AD" ? "ad"
        : encrypted ? "cms" : "plain",
      account: imported.LocalAdminAccount || "admin",
      admins: (imported.ApprovedAdmins || []).join("\n"),
      certs: (imported.EscrowCertificates || []).join("\n"),
      enforce: ["auto", "enforce"].includes(imported.AdminGroupPolicy),
    });
    const answered = fromAnswers(state.answers);
    for (const [key, value] of Object.entries(imported))
      // An empty certificate list is always kept, so it outlives another mode.
      if (JSON.stringify(value) !== JSON.stringify(answered[key]) || (key === "EscrowCertificates" && !value.length)) set(state, key, value);
    return { state, notes };
  }

  // ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
  // ------------- //
  // | Downloads | //
  // ------------- //
  // The .mobileconfig and the Jamf Pro custom schema.                       //
  // XML 1.0 has no control characters, not even escaped.
  const xml = s => String(s).replace(/[\x00-\x08\x0b\x0c\x0e-\x1f]/g, "")
    .replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  function plist(v) {
    if (typeof v === "boolean") return `<${v}/>`;
    if (typeof v === "number") return `<integer>${v}</integer>`;
    if (Array.isArray(v)) return `<array>\n${v.map(x => plist(x) + "\n").join("")}</array>`;
    if (typeof v === "object") return `<dict>\n${Object.entries(v).map(([k, x]) => `<key>${xml(k)}</key>\n${plist(x)}\n`).join("")}</dict>`;
    return `<string>${xml(v)}</string>`;
  }
  function mobileconfig(s, notify) {
    const payload = (type, name, content) => {
      const id = crypto.randomUUID().toUpperCase();
      return { PayloadType: type, PayloadIdentifier: `${DOMAIN}.${id}`, PayloadUUID: id, PayloadVersion: 1, PayloadDisplayName: name, ...content };
    };
    const outer = crypto.randomUUID().toUpperCase();
    return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
${plist({
      PayloadContent: [
        payload(DOMAIN, "macOSLAPS settings", s),
        // No "Background Items Added" notice, and users can't turn the items off.
        payload("com.apple.servicemanagement", "macOSLAPS background items",
          { Rules: [{ RuleType: "TeamIdentifier", RuleValue: "9UYK4F9BSM", Comment: "macOSLAPS (Joshua D. Miller)" }] }),
        // Escrow Macs never notify. Off needs the payload too, or macOS asks the user.
        ...(s.RetrievalMode === "device" ? [payload("com.apple.notificationsettings", "macOSLAPS notifications",
          { NotificationSettings: [{ BundleIdentifier: DOMAIN, NotificationsEnabled: notify }] })] : []),
      ],
      PayloadDisplayName: "macOSLAPS", PayloadIdentifier: `${DOMAIN}.profile.${outer}`, PayloadScope: "System",
      PayloadType: "Configuration", PayloadUUID: outer, PayloadVersion: 1,
    })}
</plist>
`;
  }
  function jamfSchema(schema, s) {
    const out = structuredClone(schema);
    for (const [key, value] of Object.entries(s)) out.properties[key].default = value;
    return JSON.stringify(out, null, 2) + "\n";
  }

  // ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
  // --------------- //
  // | Form fields | //
  // --------------- //
  // Builds the right field for each kind of setting.                        //
  function el(tag, props = {}, ...children) {
    const e = Object.assign(document.createElement(tag), props);
    e.append(...children);
    return e;
  }

  // The field for one setting. id ties it to its label; describedBy to its description.
  function field(p, key, value, change) {
    const id = `pb-${key}`;
    if (p.enum) {
      const select = el("select", { id, onchange: () => change(select.value) });
      for (const v of p.enum) select.add(new Option(v || "(none)", v, false, v === value));
      return select;
    }
    if (p.type === "boolean") return el("input", { id, type: "checkbox", checked: value, onchange: e => change(e.target.checked) });
    if (p.type === "integer") return el("input", {
      id, type: "number", required: true, value, min: p.minimum ?? "", max: p.maximum ?? "",
      oninput: e => { if (e.target.validity.valid) change(e.target.valueAsNumber); },
    });
    if (p.type === "object" || p.items?.enum) {
      // Several small fields: one per key of a dictionary, or per allowed value of a list.
      const now = structuredClone(value), group = el("div", { id, className: "pb-row" });
      group.setAttribute("role", "group");
      for (const name of p.items?.enum || Object.keys(p.properties)) {
        const input = p.items
          ? field({ type: "boolean" }, `${key}-${name}`, now.includes(name), on => {
            on ? now.push(name) : now.splice(now.indexOf(name), 1); change([...now]);
          })
          : field(p.properties[name], `${key}-${name}`, now[name] ?? 0, n => { now[name] = n; change({ ...now }); });
        group.append(el("label", {}, input, ` ${name}`));
      }
      return group;
    }
    if (p.type === "array") return el("textarea", {
      id, value: value.join("\n"), rows: key === "EscrowCertificates" ? 10 : 3, spellcheck: false, placeholder: "One per line",
      oninput: e => change((key === "EscrowCertificates" ? certificates : lines)(e.target.value)),
    });
    return el("input", { id, type: "text", value, autocomplete: "off", spellcheck: false, oninput: e => change(e.target.value) });
  }

  // ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
  // ------------ //
  // | The page | //
  // ------------ //
  // Connects the form to the functions above and redraws it after a change. //
  function start(form, schema) {
    const $ = name => form.querySelector(`[data-pb="${name}"]`);
    const props = schema.properties;
    const read = () => {
      const f = new FormData(form);
      return Object.fromEntries(["mdm", "mode", "account", "admins", "certs", "enforce"].map(k => [k, f.get(k)]));
    };
    const state = newState(read());

    async function open(file) {
      const list = $("notes");
      try {
        const doc = new DOMParser().parseFromString(plistText(await file.text()), "text/xml");
        const root = doc.querySelector("plist > *");
        if (!root || doc.querySelector("parsererror")) throw new Error("The file's XML can't be read. If the profile is signed, export it unsigned.");
        const { state: next, notes } = convert(schema, fromPlist(root), read());
        Object.assign(state, next);
        for (const name of ["mode", "account", "admins", "certs"]) form.elements[name].value = state.answers[name];
        form.elements.enforce.checked = state.answers.enforce;
        showAll();
        list.replaceChildren(...[`Opened ${file.name}. Your settings are filled in below.`, ...notes].map(n => el("li", {}, n)));
      } catch (e) { list.replaceChildren(el("li", {}, e.message)); }
    }

    // Everything but the list, so typing in a field doesn't rebuild it.
    function showRest() {
      const a = state.answers, m = MDMS[a.mdm], what = { cms: "encrypted password", device: "reveal code" }[a.mode] || "password";
      $("certs").hidden = a.mode !== "cms";
      $("notify").hidden = settings(state).RetrievalMode !== "device";
      $("jamf").hidden = a.mdm !== "jamf";
      $("error").textContent = "";
      const link = path => el("a", { href: REPO + path }, path.split("/")[1]);
      $("scripts").replaceChildren(
        ...(a.mode === "ad" ? [] : [el("li", {}, link(m.escrow), `: collects the ${what}`)]),
        el("li", {}, link(m.status), ": reports whether each Mac is healthy"));
      $("scripts-as").textContent = `Add ${a.mode === "ad" ? "it" : "them"} to ${m.name} as ${m.as}.`
        + (a.mode === "ad" ? " The password itself is in Active Directory." : "");
    }

    function showAll() {
      const now = settings(state), answered = fromAnswers(state.answers);
      const keys = Object.keys(props).sort((a, b) => props[a].property_order - props[b].property_order);
      $("settings").replaceChildren(...keys.filter(k => k in now).map(key => {
        const p = props[key];
        const input = field(p, key, now[key], v => { set(state, key, v); showRest(); });
        const about = el("p", { id: `pb-${key}-about`, className: "pb-hint" }, p.description);
        input.setAttribute("aria-describedby", about.id);
        const title = el(input.tagName === "DIV" ? "span" : "label", { id: `pb-${key}-title` }, p.title);
        if (title.tagName === "LABEL") title.htmlFor = input.id; else input.setAttribute("aria-labelledby", title.id);
        const button = el("button", {
          type: "button", className: "md-button", ariaLabel: `Remove ${p.title}`,
          onclick: () => { remove(state, key); showAll(); $("add").focus(); },
        }, "Remove");
        return el("div", { className: "pb-setting" },
          el("div", { className: "pb-name" }, title, " ", el("code", {}, key), " ", el("span", { className: "pb-hint" }, key in answered && !(key in state.changes) ? "from your answers" : "")),
          button, input, about);
      }));
      $("add").replaceChildren(new Option("Choose a setting…", ""),
        ...keys.filter(k => !(k in now) && !NOT_OFFERED.includes(k)).map(k => new Option(`${props[k].title} (${k})`, k)));
      showRest();
    }

    function save(name, type, make) {
      const now = settings(state), why = problem(state.answers, now);
      $("error").textContent = why;
      if (why || !form.reportValidity()) return;
      const a = el("a", { href: URL.createObjectURL(new Blob([make(now)], { type })), download: name });
      a.click();
      setTimeout(() => URL.revokeObjectURL(a.href), 1000);
    }

    $("file").onchange = e => { if (e.target.files[0]) open(e.target.files[0]); };
    $("questions").oninput = () => { answer(state, read()); showAll(); };
    $("add").onchange = e => {
      const key = e.target.value;
      if (!key) return;
      set(state, key, structuredClone(props[key].default));
      showAll();
      document.getElementById(`pb-${key}`).scrollIntoView({ block: "center" });
      form.querySelector(`#pb-${key}:not([role]), #pb-${key} input`).focus();
    };
    form.onsubmit = e => e.preventDefault();
    $("mobileconfig").onclick = () => save("macOSLAPS.mobileconfig", "application/x-apple-aspen-config", s => mobileconfig(s, form.elements.notify.checked));
    $("jamf").onclick = () => save("macOSLAPS-jamf-schema.json", "application/json", s => jamfSchema(schema, s));
    showAll();
    form.hidden = false;
  }

  // ::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::::: //
  // -------- //
  // | Main | //
  // -------- //
  // The tests load the functions; the site loads the settings and starts    //
  // the form.                                                               //
  if (typeof module !== "undefined") {
    module.exports = { MDMS, plistText, fromPlist, convert, fromAnswers, newState, set, remove, settings, answer, problem, mobileconfig, jamfSchema };
    return;
  }
  const form = document.getElementById("pb-form"), status = document.getElementById("pb-status");
  fetch(new URL("../javascripts/settings.json", location.href))
    .then(r => { if (!r.ok) throw new Error(`HTTP ${r.status}`); return r.json(); })
    .then(schema => { start(form, schema); status.remove(); })
    .catch(e => { status.textContent = `The profile builder couldn't load the settings (${e.message}). Reload the page to try again.`; });
})();
