#!/bin/zsh
# Opt-in validation of the production GeminiBridge against the real Google services (billable).
# Generated speech only (macOS say: Samantha, Yuna); nothing is recorded from a microphone or played.
#
#   MAJU_GEMINI_LIVE_QA=1 Packages/GeminiBridge/scripts/live-qa.sh [--report PATH] [--skip-live|--skip-decision]
#   Packages/GeminiBridge/scripts/live-qa.sh --dry-run        # fixtures only: no key, no network
#
# Key handling: the key is read once from Maju's own login-Keychain item (service app.maju.Maju.gemini,
# account gemini-api-key) by /usr/bin/security and piped straight into the QA process's stdin. It is never
# in an argument, an environment variable, a shell variable, a file, or any output; the QA process scrubs
# every printed byte and the report. If /usr/bin/security is not yet allowed to read the item, macOS shows
# a SecurityAgent dialog for "security" asking to use "app.maju.Maju.gemini". Choose "Allow" (never
# "Always Allow") so other processes cannot silently read the item through /usr/bin/security.
set -euo pipefail
setopt no_xtrace no_verbose
cd "${0:A:h}/.."
unset CFNETWORK_DIAGNOSTICS

swift build -q --product GeminiLiveQA 2>&1 | { grep -v "ld: warning: search path" || true; }
bin="$(swift build --show-bin-path)/GeminiLiveQA"

if [[ "${1:-}" == "--dry-run" ]]; then exec "$bin" --dry-run </dev/null; fi

if [[ "${MAJU_GEMINI_LIVE_QA:-}" != "1" ]]; then
  print -u2 "live-qa: makes billable Gemini calls with the saved key; set MAJU_GEMINI_LIVE_QA=1 to opt in."
  exit 2
fi

/usr/bin/security find-generic-password -s app.maju.Maju.gemini -a gemini-api-key -w | "$bin" "$@"
