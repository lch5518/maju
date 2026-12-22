# Security Policy

## Reporting a Vulnerability

If you discover a security or privacy vulnerability in Maju, please **do not open a public GitHub issue**.

Instead, report it privately via **GitHub Security Advisories** ("Security" → "Advisories" → "Report a vulnerability" in this repository). Include:

- A description of the issue and its potential impact
- Affected commit hash or release version
- Minimal steps to reproduce

We will acknowledge receipt and follow up as soon as possible.

## Security & Privacy Design

Maju is designed around strict user control over when audio or text leaves the Mac:

- **Gemini API Key Handling**
  - Stored in the macOS Login Keychain (`app.maju.Maju.gemini` / `gemini-api-key`). Saving deletes any existing entry before adding a fresh item (`SecItemDelete` then `SecItemAdd`) so macOS assigns the default per-app access control list rather than updating a pre-existing item.
  - Never displayed back in the UI, written to UserDefaults, or logged. Production sources contain no logging of speech, translations, or secrets.
  - Sent exclusively in the `x-goog-api-key` HTTP header over `wss://` and `https://` to official Google Gemini endpoints—never in URL query parameters. Release builds cannot redirect requests to non-Google hosts, and server close/error messages are redacted before surfacing in the UI.
- **Synchronous Network Gate**
  - Switching from Gemini Live to Local, pressing Stop, disabling Gemini Correction, or deleting the API key synchronously closes `NetworkGate` and advances the correction generation before the first `await`, cancelling in-flight requests and dropping any late responses.
  - In **Full Local** mode (once models and Apple Translation language packs are installed), Maju makes zero outbound network requests.
- **No Persistent Transcripts or Audio**
  - Captions exist only in memory (capped at 200 rows) and are never written to disk. Microphone audio is processed in memory and discarded.
- **Pinned Models & Dependencies**
  - Local speech models are downloaded over HTTPS from pinned Hugging Face revisions with streaming SHA-256 and exact byte-size verification before atomic installation.
  - `FluidAudio` (`0.18.6`) and the `whisper.cpp` XCFramework checksum are pinned in SwiftPM manifests.
  - The `MAJU_MODELS_DIR` environment override is restricted to `#if DEBUG` builds and ignored in release builds.

## Code Signing & Distribution

- **Local builds (`scripts/package.sh` default)**: Uses ad-hoc signing (`-`) with Hardened Runtime and `scripts/Maju.adhoc.entitlements` (`com.apple.security.cs.disable-library-validation`) so developers building from source without an Apple Developer ID can load the embedded `whisper.framework`. **Ad-hoc builds are intended strictly for local build-from-source use**, not public binary distribution—an attacker already executing as the local user could replace an embedded framework without invalidating the main binary's ad-hoc hash.
- **Public binary releases**: Must be signed with a Developer ID certificate (`MAJU_SIGN_IDENTITY="Developer ID Application: …"`) and notarized by Apple (automated via `scripts/dmg.sh`). Setting `MAJU_SIGN_IDENTITY` automatically switches `scripts/package.sh` to `scripts/Maju.entitlements` (keeping Hardened Runtime library validation **enabled** with microphone entitlement only) and passes `--timestamp`.

## Local QA Tooling Notice

`Packages/GeminiBridge/scripts/live-qa.sh` optionally reads the saved API key from Keychain via `/usr/bin/security`. When macOS prompts for Keychain access, always click **Allow**—**never Always Allow**. Granting "Always Allow" to `/usr/bin/security` adds it to the item's access list and lets any process running as your user read the key without prompting.
