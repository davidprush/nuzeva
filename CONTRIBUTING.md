# Contributing to Nuzeva

Thank you for your interest in Nuzeva. Issues and pull requests are welcome.

## Before you start

- Search existing issues before opening a new one, and describe the macOS version, the Nuzeva version and the steps to reproduce.
- For larger changes, open an issue first so the approach can be agreed before you write code.
- Keep changes small and focused. One pull request should do one thing.

## Development

Nuzeva is a native macOS app for Apple Silicon, written as a Swift Package Manager package.

```sh
git clone https://github.com/davidprush/nuzeva.git
cd nuzeva
swift build -c release -j 2
NUZEVA_WORKER=.build/release/NuzevaMLXWorker swift test -c release -j 2
scripts/build_dmg.sh        # dist/Nuzeva.app and dist/Nuzeva-VERSION.dmg
scripts/check_install.sh    # scratch-folder install check with made-up data
```

- Every pull request must build cleanly and pass the full test suite.
- Add or update tests for behaviour you change, especially changes to pairing, detaching or rejoining in Vault & Mirrors.
- Keep the modular layout: each Swift target keeps one job, and lower modules do not depend on the window.
- Do not add code that needs `sudo` or an administrator password.

## Privacy rules

- Screenshots and fixtures must use made-up demo data (see scripts/make_fixture.py). Never include real notes, Mac names, account names, pairing codes, keys or home paths.
- Do not commit secrets, tokens, private keys, real IP addresses, private hostnames or personal data.
- Keep screenshots free of private details, and use Light and Dark views of the current interface. Add updated screenshots under new names and remove superseded images once nothing refers to them.

## Style

- Follow the existing Swift style in the file you edit.
- Update `README.md` and `CHANGELOG.md` when a change affects users.
- Keep [NOTICE.md](NOTICE.md) and the license texts accurate when dependencies change.

## License

By contributing, you agree that your contributions are licensed under the MIT License in [LICENSE](LICENSE). Inherited third-party licenses stay in force.
