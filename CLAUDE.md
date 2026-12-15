# Working on Skyfall

Skyfall is a native macOS voice widget. Maintainers use the [engineering SOP](https://github.com/owainlewis/operations/blob/main/bots/engineering/SOP.md).

Read README.md and ARCHITECTURE.md first. Product intent and references are in docs/design.md and docs/research.md.

- Keep the macOS 14 deployment target, native Swift implementation and dependency-free build. Guard newer SDK APIs at compile time and runtime.
- Run `make test`, `make build`, `make benchmark`, `plutil -lint Resources/Info.plist` and `swift format lint --recursive --strict Sources Tests`. Use `swift format format --in-place --recursive Sources Tests` to format.
## Gotchas

- Keep offline checks independent of user permissions, accounts, network and screen content. Run opt-in provider checks only with synthetic inputs. Do not change system privacy settings for tests.
- Preserve the local route before capture or network. Only finalized speech commits. Every delayed effect must check the operation ID. Bind approvals to one proposal, app, window, image and focus.
- Keep provider output on the shared allowlist. Never execute shell strings or model code. Show the exact provider before sharing. Avoid logging prompts, screenshots, credentials or speech.
- Document timing boundaries separately for dispatch, voice and model inference. Test cancellation and invalid results for any new route.
