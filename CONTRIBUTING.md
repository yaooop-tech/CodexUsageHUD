# Contributing to Codex Usage HUD

Thanks for helping improve Codex Usage HUD. Bug reports, feature ideas, documentation fixes, and small code changes are welcome.

## Before opening an issue

- Check existing issues first.
- Use the smallest reproducible example you can.
- Do not include tokens, cookies, passwords, email addresses, prompts, private logs, or personal screenshots.
- Include the app version, macOS version, Mac chip, and whether the problem affects a release build or a source build.

## Local development

Use Swift 6 and macOS 14 or later. Select full Xcode to run the test suite.

```bash
swift test
./script/build_and_run.sh --no-run
```

If you use the standalone Command Line Tools, [build with the project script](docs/INSTALL.md#build-locally).

Use fixed demonstration data only for documentation captures. Do not commit real account data or machine-specific configuration.

## Pull requests

Please keep each pull request focused. Summarize how the change affects users.

- Add tests for changes to parsing, quota display, or activity tracking.
- Update documentation or screenshots when the visible behavior changes.
- Verify that the change contains no credentials or personal data.

Before submitting, run `swift test` and review the complete diff with `git diff --check`.

## Security

Do not report security issues with credentials or private diagnostic material in a public issue. Read [SECURITY.md](SECURITY.md) first.
