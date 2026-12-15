# Skyfall

Skyfall is a native macOS voice widget. Follow [AGENTS.md](AGENTS.md) for the source map, checks and safety boundaries. Maintainers also use the [engineering SOP](https://github.com/owainlewis/operations/blob/main/bots/engineering/SOP.md).

Run `make check` for local verification, `make run` to launch and `make package` to verify distribution.

## Gotchas

- Rebuilding an ad hoc signed app may invalidate macOS permissions.
- The default tests are offline. Integration checks have side effects described in [CONTRIBUTING.md](CONTRIBUTING.md).
