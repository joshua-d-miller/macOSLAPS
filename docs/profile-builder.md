# Profile builder

Answer a few questions for a working setup, or start from the profile you use with 3.x. Then add or remove any setting. Everything happens in your browser: nothing you type is sent anywhere.

<p id="pb-status" role="status">Loading the settings… (this page needs JavaScript)</p>

<form id="pb-form" hidden>
<fieldset>
<legend>Already have a macOSLAPS profile? (optional)</legend>
<label for="pb-file">Choose your .mobileconfig or .plist, from 3.x or 4.0, or drop it on the button</label>
<input id="pb-file" data-pb="file" type="file" accept=".mobileconfig,.plist,.xml">
<div role="status"><ul data-pb="notes"></ul></div>
</fieldset>
<div data-pb="questions">
<fieldset>
<legend>Which MDM do you use?</legend>
<label><input type="radio" name="mdm" value="jamf" checked> Jamf Pro</label>
<label><input type="radio" name="mdm" value="intune"> Microsoft Intune</label>
<label><input type="radio" name="mdm" value="simplemdm"> SimpleMDM</label>
<label><input type="radio" name="mdm" value="other"> Another MDM (Workspace ONE, Iru, Mosyle, Addigy, …)</label>
</fieldset>
<fieldset>
<legend>How should IT get the password?</legend>
<label><input type="radio" name="mode" value="plain" checked> <span><strong>From the MDM, in plain text.</strong> The simplest, like 3.x.</span></label>
<label><input type="radio" name="mode" value="cms"> <span><strong>From the MDM, encrypted</strong> to your admins' certificates. The MDM never holds the plain password.</span></label>
<label><input type="radio" name="mode" value="device"> <span><strong>On the Mac (device mode).</strong> The MDM holds a reveal code. A technician types it on the Mac to see the password, which changes a few hours later.</span></label>
<label><input type="radio" name="mode" value="ad"> <span><strong>From Active Directory.</strong> The Mac must be bound to it.</span></label>
<div data-pb="certs" hidden>
<label for="pb-q-certs">Certificates (PEM, one or more)</label>
<textarea id="pb-q-certs" name="certs" rows="8" spellcheck="false" placeholder="-----BEGIN CERTIFICATE-----" aria-describedby="pb-q-certs-about"></textarea>
<p id="pb-q-certs-about" class="pb-hint">RSA certificates only, without their private keys. Your admins keep the keys to decrypt the password.</p>
</div>
<div data-pb="notify" hidden>
<label><input type="checkbox" name="notify" checked> <span><strong>Show notifications</strong> when the password is revealed, 15 minutes before it changes, and when it has changed. The menu bar countdown shows either way.</span></label>
</div>
</fieldset>
<fieldset>
<legend>Which accounts are admins?</legend>
<label for="pb-q-account">Local admin account for macOSLAPS to manage (short name)</label>
<input id="pb-q-account" name="account" type="text" value="admin" autocomplete="off" autocapitalize="off" spellcheck="false">
<label for="pb-q-admins">Other accounts that should stay admins, one per line</label>
<textarea id="pb-q-admins" name="admins" rows="3" spellcheck="false" placeholder="group:helpdesk" aria-describedby="pb-q-admins-about"></textarea>
<p id="pb-q-admins-about" class="pb-hint">Use short names, or <code>group:name</code> for a group's members. macOSLAPS lists any other admin in <code>-status</code> and its log.</p>
<label><input type="checkbox" name="enforce"> <span><strong>Remove every other admin,</strong> except <code>root</code> and the admin your MDM created at enrollment. Leave this off until <code>-status</code> lists only accounts you want removed. On Macs with SAP Privileges or another elevation tool, nobody is removed unless you change <code>AdminGroupPolicy</code> to <code>enforce</code> below.</span></label>
</fieldset>
</div>
<h2 id="settings">Settings in your profile</h2>
<div data-pb="settings"></div>
<p><label for="pb-add">Add a setting</label> <select id="pb-add" data-pb="add"></select></p>
<p class="pb-hint">A setting you leave out uses its built-in default.</p>
<h2 id="download">Download</h2>
<p class="pb-row"><button type="button" class="md-button md-button--primary" data-pb="mobileconfig">Download .mobileconfig</button>
<button type="button" class="md-button md-button--primary" data-pb="jamf">Download Jamf Pro schema</button></p>
<p data-pb="error" class="pb-error" role="alert"></p>
<h2 id="scripts">Scripts to add to your MDM</h2>
<ul data-pb="scripts"></ul>
<p data-pb="scripts-as"></p>
</form>

## Using the files

Use **one** of them, not both:

- **`macOSLAPS.mobileconfig`** works with any MDM that takes a custom configuration profile. It isn't signed. Besides your settings it has:
    - **Managed Login Items**: no "Background Items Added" notice, and users can't turn macOSLAPS off. macOS accepts it only from an MDM, not when you open the file on a Mac.
    - **Notifications**, in device mode only: macOSLAPS's notifications are on or off as you chose, without asking the user. In the other modes macOSLAPS never sends any.
- **`macOSLAPS-jamf-schema.json`** is for Jamf Pro: Configuration Profiles → Application & Custom Settings → External Applications → Add, source **Custom Schema**, preference domain `com.joshua-d-miller.macoslaps`, then paste the file as the schema. The form should open with your choices as its defaults. Check them before you save. A schema can hold only macOSLAPS's own settings, so add the payloads above in Jamf Pro yourself (see [MDM setup](mdm.md#settings-profile)), or upload the `.mobileconfig` instead.

Deploy the profile **before** you install macOSLAPS, and try it on a test Mac first: `sudo macOSLAPS -showConfig` lists the settings in effect.

!!! warning "Replacing a 3.x profile"
    Keep the old profile until every Mac runs 4.0: 3.x reads only the old domain, `edu.psu.macoslaps`. Both can be installed at once, and 4.0 prefers the new one, setting by setting. So a setting you remove here still applies while the old profile has it: change its value instead. See [Upgrading from 3.x](upgrading.md).

!!! info "The account's current password isn't in the profile"
    An account with a secureToken needs its current password once, for the first rotation. This page leaves out `FirstPass`, so a shared password never sits in a downloaded file. Run the first rotation from your MDM instead:

    ```bash
    printf '%s\n' "$current_password" | macOSLAPS -firstPass - -rotate
    ```

    See [secureToken and FileVault](secure-token.md).

<script src="javascripts/profile-builder.js"></script>
