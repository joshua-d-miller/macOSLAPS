/* ==========================================================================
   macOSLAPS docs: the profile builder (docs/profile-builder.md)
   Turns a few answers into settings, lets the admin add, change or remove
   any of them, and saves a .mobileconfig or a Jamf Pro custom schema. All
   of it runs in the browser. The settings come from settings.json, a link to
   the Jamf Pro schema in "Profile Manifests/".
   Tests: node --test Tests/ProfileBuilderTests/test.js
   ========================================================================== */
// In a function: the site's instant navigation can run this file twice.
(() => {
  const DOMAIN = "com.joshua-d-miller.macoslaps";
  const REPO = "https://github.com/joshua-d-miller/macOSLAPS/blob/main/integrations/";
  // A shared password must not sit in a downloaded file.
  const NOT_OFFERED = ["FirstPass"];

  const MDMS = {
    jamf: { name: "Jamf Pro", as: "extension attributes", escrow: "jamf/macOSLAPS-Escrow-EA.zsh", status: "jamf/macOSLAPS-Status-EA.zsh" },
    intune: { name: "Microsoft Intune", as: "custom attributes for macOS", escrow: "intune/macOSLAPS-Escrow-CustomAttribute.zsh", status: "intune/macOSLAPS-Status-CustomAttribute.zsh" },
    simplemdm: { name: "SimpleMDM", as: "recurring script jobs that store their output in a custom attribute. macOSLAPS hasn't been tested with SimpleMDM yet, so try one Mac first", escrow: "generic/macOSLAPS-Escrow.zsh", status: "generic/macOSLAPS-Status.zsh" },
    other: { name: "your MDM", as: "custom inventory scripts that run as root. Workspace ONE has its own in integrations/workspace-one", escrow: "generic/macOSLAPS-Escrow.zsh", status: "generic/macOSLAPS-Status.zsh" },
  };

  // ---------- Answers and settings ----------
  const lines = text => text.split("\n").map(s => s.trim()).filter(Boolean);
  const certificates = text => text.match(/-----BEGIN CERTIFICATE-----[\s\S]*?-----END CERTIFICATE-----/g) || [];

  function fromAnswers(a) {
    const s = { LocalAdminAccount: a.account.trim(), Method: a.mode === "ad" ? "AD" : "Local" };
    if (a.mode === "ad") s.ADSchema = "legacy";
    if (a.mode === "cms") s.EscrowCertificates = certificates(a.certs);
    if (a.mode === "device") { s.RetrievalMode = "device"; s.RevealGracePeriod = 4; }
    if (a.mdm === "jamf" && a.mode !== "ad") s.InventoryHook = "jamf";
    if (lines(a.admins).length) s.ApprovedAdmins = lines(a.admins);
    return s;
  }

  // changes: what the admin did in the list, over the answers (undefined: removed).
  const newState = answers => ({ answers, changes: {} });
  const set = (state, key, value) => { state.changes[key] = value; };
  const remove = (state, key) => { state.changes[key] = undefined; };
  const settings = state => Object.fromEntries(
    Object.entries({ ...fromAnswers(state.answers), ...state.changes }).filter(([, v]) => v !== undefined));
  function answer(state, more) {
    const before = fromAnswers(state.answers);
    Object.assign(state.answers, more);
    const after = fromAnswers(state.answers);
    // A new answer replaces a change to the same setting, and only that one.
    for (const key of Object.keys({ ...before, ...after }))
      if (JSON.stringify(before[key]) !== JSON.stringify(after[key])) delete state.changes[key];
  }

  // Why this profile wouldn't do what the answers say, or "".
  function problem(a, s) {
    if (!(s.LocalAdminAccount || "").trim()) return "Enter the local admin account's short name.";
    if (a.mode === "cms" && !(s.EscrowCertificates || []).length)
      return "Paste at least one certificate (PEM). Without one, the password would be collected in plain text.";
    if (a.mode === "device" && s.RetrievalMode !== "device")
      return "Device mode needs RetrievalMode set to device. Without it, the MDM would collect the password itself.";
    if ((a.mode === "ad") !== (s.Method === "AD") && (s.Method ?? "auto") !== "auto")
      return `You chose ${a.mode === "ad" ? "Active Directory" : "your MDM"} for the password, but Method is ${s.Method}.`;
    return "";
  }

  // ---------- Downloads ----------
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
  function mobileconfig(s) {
    const outer = crypto.randomUUID().toUpperCase(), inner = crypto.randomUUID().toUpperCase();
    return `<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
${plist({
      PayloadContent: [{
        PayloadType: DOMAIN, PayloadIdentifier: `${DOMAIN}.${inner}`, PayloadUUID: inner, PayloadVersion: 1,
        PayloadDisplayName: "macOSLAPS settings", ...s,
      }],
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

  // ---------- The page ----------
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

  function start(form, schema) {
    const $ = name => form.querySelector(`[data-pb="${name}"]`);
    const props = schema.properties;
    const read = () => {
      const f = new FormData(form);
      return Object.fromEntries(["mdm", "mode", "account", "admins", "certs"].map(k => [k, f.get(k)]));
    };
    const state = newState(read());

    // Everything but the list, so typing in a field doesn't rebuild it.
    function showRest() {
      const a = state.answers, m = MDMS[a.mdm], what = { cms: "encrypted password", device: "reveal code" }[a.mode] || "password";
      $("certs").hidden = a.mode !== "cms";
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
    $("mobileconfig").onclick = () => save("macOSLAPS.mobileconfig", "application/x-apple-aspen-config", mobileconfig);
    $("jamf").onclick = () => save("macOSLAPS-jamf-schema.json", "application/json", s => jamfSchema(schema, s));
    showAll();
    form.hidden = false;
  }

  if (typeof module !== "undefined") {
    module.exports = { MDMS, fromAnswers, newState, set, remove, settings, answer, problem, mobileconfig, jamfSchema };
    return;
  }
  const form = document.getElementById("pb-form"), status = document.getElementById("pb-status");
  fetch(new URL("../javascripts/settings.json", location.href))
    .then(r => { if (!r.ok) throw new Error(`HTTP ${r.status}`); return r.json(); })
    .then(schema => { start(form, schema); status.remove(); })
    .catch(e => { status.textContent = `The profile builder couldn't load the settings (${e.message}). Reload the page to try again.`; });
})();
