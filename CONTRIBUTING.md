# Contributing to Overture

Bug reports, ideas and pull requests are all welcome.

## Reporting a bug

Open an issue with the **Bug report** template. Exact steps, your macOS version and the
Overture version (Settings > About) make the difference. The Logs page can export what
Overture saw; remove anything private before attaching it.

## Building

```sh
make run      # build and launch
make test     # unit tests, plus live tests against lsof, ps and kill
```

Requires macOS 14 or later and Xcode 16. There are no third party dependencies and no
project generator; the Xcode project uses synchronized folders, so a new file only needs to
be created in the right folder.

## How the code is laid out

[PLAN.md](PLAN.md) covers the architecture, the data models, every system integration and
the decisions behind them. In short: views read view models, view models call protocol based
services, and only `Services/` talks to the system. `AppEnvironment.live()` is the one place
concrete integrations are chosen, so anything can be driven by a fake in tests.

## Pull requests

- **Open an issue first** for anything bigger than a small fix, so we can agree on the shape
  before you spend the time.
- **Keep to the principles in PLAN.md:** local only, never root, no shell interpolation, real
  data only, never fail silently.
- **Add tests** for parsing, safety and anything that writes data. Anything that signals a
  process must go through `CriticalProcessGuard`.
- **Keep sizes and colours in `DesignSystem/Theme.swift`**, not in the view.
- **Check both appearances**, light and dark, for anything visible.
- `make test` should pass, with no new warnings.

## Security

If you find a way to make Overture signal a process it should not, run something as root, or
send anything off the machine, please report it privately through GitHub's
**Report a vulnerability** on the Security tab rather than in a public issue.
