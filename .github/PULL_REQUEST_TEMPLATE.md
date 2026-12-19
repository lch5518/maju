## Summary

<!-- Briefly describe what changed and why. -->

## Verification

<!-- Check what was run and clearly note what is real vs. simulated vs. unverified. -->

- [ ] `scripts/test.sh` passes
- [ ] Subpackage tests pass if touched (`Packages/LocalKit`, `Packages/GeminiBridge`)
- [ ] `scripts/package.sh` builds and passes `--self-check` (if app/packaging touched)
- [ ] Verified in isolated UI demo (`scripts/ui-demo.sh`) if UI changed

## Privacy & Security Checklist

- [ ] Full Local mode makes no unexpected outbound network calls
- [ ] No secrets, API keys, transcripts, or audio written to disk or logs
- [ ] Any new or changed `NetworkScope` / Keychain / download behavior is covered by tests
