# Vendor patch: speech_to_text 6.6.2

This is a vendored copy of `speech_to_text` 6.6.2 from pub.dev, patched to fix
an upstream compile error on current Flutter — used via a `path:`
`dependency_overrides` entry in `valerion_app/pubspec.yaml`, not the regular
`^6.6.2` version constraint (kept in `dependencies:` for documentation/pub
solver purposes).

## Why

`android/src/main/kotlin/com/csdcorp/speech_to_text/SpeechToTextPlugin.kt`
still defines a legacy `companion object { fun registerWith(registrar:
Registrar) }` — the old Android v1 plugin embedding. Flutter removed all v1
embedding classes starting with 3.29.0, so this dead code fails to compile on
any current Flutter version. Confirmed as an upstream bug, not anything in
this app's code: https://github.com/csdcorp/speech_to_text/issues/597

speech_to_text 7.x fixes this but requires `web ^1.0.0`, which conflicts with
this project's pinned `firebase_messaging 14.9.4` (requires `web ^0.5.1`).
Upgrading the Firebase package family is out of scope — too high-risk to bundle
with an unrelated fix, and it wasn't necessary here since only Android Kotlin
source is affected.

## What changed

Exactly one file, two edits, both removing dead code — nothing else. Diff the
`android/` folder against the pristine version in the pub cache
(`speech_to_text-6.6.2`) to confirm:

- Removed the unused `import io.flutter.plugin.common.PluginRegistry.Registrar`
  (the plain `import io.flutter.plugin.common.PluginRegistry` stays — it's
  still used for `PluginRegistry.RequestPermissionsResultListener`).
- Removed the `companion object { @JvmStatic fun registerWith(registrar:
  Registrar) { ... } }` block and its explanatory comment.

The real (v2 embedding) registration path — `onAttachedToEngine` — is
untouched, as is every other method in the file and every other file in the
package.

## Maintenance

If `speech_to_text` is ever upgraded past 6.6.2 (e.g. once the `web` version
conflict with `firebase_messaging` is resolved), delete this folder and the
`dependency_overrides` entry in `valerion_app/pubspec.yaml`, and go back to a
plain `dependencies:` version constraint.
