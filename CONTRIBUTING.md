# Contributing

Recording and editing should be simple. A change that makes the app harder to use needs a very good reason.

1. Read [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), and the page of the feature you are changing in [docs/features](docs/features/README.md).
2. Run `swift test`. You don't need a camera. Tests with video need a generated take: `swift run Recorder --selftest synthetic /tmp/take`, then `RECORDER_TAKE=/tmp/take swift test`.
3. Add a test for what you change.
4. In the same commit, update the feature's page and its How to, its line in `docs/FEATURES.md`, `docs/CAPABILITIES.md`, `CHANGELOG.md` and, if people can see it, `Sources/App/UI/HelpCatalog.swift`.

Never: change, scale, overwrite or delete a recording.
