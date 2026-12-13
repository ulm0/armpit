# Agent instructions

Read [CONTRIBUTING.md](CONTRIBUTING.md) first: setup, layout, checks, code conventions, localization and commit style all apply to agents too.

On top of it:

- Generate the project with `xcodegen generate`; never edit or commit `Armpit.xcodeproj`.
- Verify with `scripts/test-all.sh` (or the narrowest `xcodebuild test -only-testing:` run that covers the change) before saying a change works.
- Do not launch a signed Mac Catalyst build: it shares the bundle id and iCloud container with real installs. Simulators are fine.
- Any new user-facing string goes into all four languages (en, es, de, fr), in `Resources/` and, for tvOS, `TV/`.
- Never commit signing secrets, server credentials or personal data. Test fixtures use the stubs in `scripts/test-stubs.py`.
- Keep diffs minimal; do not reformat or rename code you are not changing.
