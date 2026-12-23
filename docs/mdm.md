# MDM setup

Every MDM can run a script as root and store what it prints. macOSLAPS gives you two commands for that:

| Command | Prints | Use it for |
|---|---|---|
| `macOSLAPS -escrow` | JSON with the password, a CMS block encrypted to `EscrowCertificates`, or the reveal code in device mode | Getting the password (or code) from the MDM |
| `macOSLAPS -status` | One line of JSON describing the account, secureToken, FileVault, the stored password, admins and more | Smart or dynamic groups that catch broken Macs before you need them |

Log messages go to stderr for both, so only the result is captured.

## Ready-made scripts

The [`integrations/`](https://github.com/joshua-d-miller/macOSLAPS/tree/main/integrations) folder has an escrow script and a status script for each:

| MDM | Folder | What to create |
|---|---|---|
| Jamf Pro | [`jamf/`](https://github.com/joshua-d-miller/macOSLAPS/tree/main/integrations/jamf) | Extension attributes (String, Script) |
| Microsoft Intune | [`intune/`](https://github.com/joshua-d-miller/macOSLAPS/tree/main/integrations/intune) | Custom attributes for macOS |
| SimpleMDM (not tested yet) | [`generic/`](https://github.com/joshua-d-miller/macOSLAPS/tree/main/integrations/generic) | A recurring script job with "Store script output in custom attribute" |
| Workspace ONE | [`workspace-one/`](https://github.com/joshua-d-miller/macOSLAPS/tree/main/integrations/workspace-one) | Sensors |
| Iru (Kandji), Mosyle, Addigy and others | [`generic/`](https://github.com/joshua-d-miller/macOSLAPS/tree/main/integrations/generic) | Whatever your MDM calls a custom inventory script |

`jamf/` also has James Smith's extension attributes in the 3.x format (password only, expiration only, or both), and `generic/` has Henri Kovanen's password scripts for any MDM. Henri's [`install/`](https://github.com/joshua-d-miller/macOSLAPS/tree/main/integrations/install) script installs macOSLAPS from your MDM. They used to be in the `jamf Extension Attributes/` and `MDM Scripts/` folders.

!!! warning "SimpleMDM keeps a second copy"
    SimpleMDM's job log also shows what a script printed. Set `EscrowCertificates` so that it is encrypted, in device mode too: otherwise the log shows the reveal code, and anyone signed in to that Mac can use it to see the password.

### When a Jamf Pro attribute can't get the password

Jamf Pro stores whatever an extension attribute prints over the last value, and admins report that printing nothing stores a blank. So the Jamf scripts print an error instead, and the ones that collect the password try three times first (once on a Mac still running 3.x or Build 845):

| Attribute | Error looks like | Smart group criterion |
|---|---|---|
| Escrow | `{"v":1,"status":"error",…}`, or `"status":"no-password"` before the first rotation | like `"status":"` |
| Password, Expiration, both | `\| Error: … \|` | like `Error:` |

All of them print `Not Installed` when macOSLAPS is missing, so add that as another criterion.

Apart from `no-password`, the password is still on the Mac: fix the cause (`sudo macOSLAPS -status -v`), and the next inventory stores it again. **An error does replace the last password in Jamf Pro,** so watch that smart group.

!!! tip "Replace scripts from 3.x"
    Earlier scripts read the old keychain item or the old path, and mishandled passwords containing a backslash. Use this release's.

## Settings profile

Deliver settings in a configuration profile for the preference domain `com.joshua-d-miller.macoslaps`. The [profile builder](profile-builder.md) makes one from a few questions, or use:

- **Jamf Pro:** Configuration Profiles → Application & Custom Settings → External Applications → Add, source Custom Schema, preference domain `com.joshua-d-miller.macoslaps`, and paste the [custom schema](https://github.com/joshua-d-miller/macOSLAPS/blob/main/Profile%20Manifests/com.joshua-d-miller.macoslaps.json). Every setting then appears as a form with its default and allowed values.
- **iMazing Profile Editor** and other editors that read ProfileManifests: the [manifest](https://github.com/joshua-d-miller/macOSLAPS/blob/main/Profile%20Manifests/com.joshua-d-miller.macoslaps.plist).
- **Any MDM** that uploads a plist: start from the [example](https://github.com/joshua-d-miller/macOSLAPS/blob/main/PLIST%20Example/com.joshua-d-miller.macoslaps.plist).

The [settings reference](settings.md) lists every key.

Two more payloads help (a `.mobileconfig` from the profile builder includes them):

- **Managed Login Items** (Service Management) with team identifier `9UYK4F9BSM`: no "Background Items Added" notification, and users can't turn macOSLAPS off.
- **Notifications** for `com.joshua-d-miller.macoslaps`, only for [device mode](retrieval/device-mode.md): turn them on or off without asking the user.

## Groups worth building from `-status`

| `-status` field | Value | Means |
|---|---|---|
| `passwordVerifies` | `false` | The stored password doesn't work for the account |
| `migration` | `required` | The 3.x password couldn't be migrated; see [Upgrading](upgrading.md#if-the-migration-cant-finish) |
| `externalChange` | set | Something else changed the password; rotation is stopped |
| `lastResult` | `failed` | The last run failed; `lastMessage` says why |
| `unapprovedAdmins` | not empty | Admins that aren't approved (only listed, unless `AdminGroupPolicy` is `auto` or `enforce`) |
| `passwordIsFirstPass` | `true` | The account still has the shared `FirstPass` password |
| `revealLocked` | `true` | Device mode: reveals wait after too many wrong codes (until `revealRetryAt`) |
| `escrowCertificatesExpire` | soon | An escrow certificate needs replacing |

## Refreshing inventory after a rotation

Set `InventoryHook jamf` to run `jamf recon` after each rotation, or `InventoryHook custom` with your agent's command in `InventoryHookCommand`. See [staged rotation](retrieval/escrow.md#staged-rotation) for how this keeps your MDM in step.

## One account, one owner

Running macOSLAPS and your MDM's built-in LAPS on **the same account** is a conflict, not redundancy: each changes the password the other stored. On **different** accounts they're fine together.

- **Jamf Pro:** the LAPS feature for the management account manages that account; the MDM LAPS feature manages the PreStage admin.
- **Intune:** its macOS LAPS manages only the ADE-created admin on new enrollments.
- **Platform SSO:** don't point macOSLAPS at an account that signs in with Platform SSO.

Choose macOSLAPS for an account when you want Active Directory, encrypted escrow, device-mode reveals, one tool across several MDMs, or an admin that can unlock FileVault. If two tools have fought over an account, macOSLAPS stops with `externalChange`; see [secureToken and FileVault](secure-token.md#when-something-else-changes-the-password).
