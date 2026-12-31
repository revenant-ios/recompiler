# recompiler

A static recompiler of arm64 iOS applications into armv7 binaries for iOS 6. Docs: `docs/README.md`.

## Rules

- Build with xmake from the top: `xmake f -P . -y`, then `xmake build -P . xlate xlgen`. Host tests: `xmake test -P .`.
- The toolchain, its packages and its modules (`revenant.apple.*`, `revenant.device`, `revenant.byteorder`) come from the
  addon `add_addons` pins to one commit; moving the pin is its own commit. The other packages come from revenant's `main`,
  each required at an exact version.
- Source files carry no comments, except licence notices and lines a tool reads.
- Fix the cause where it is: no stubs, hard-coded answers, special cases for one test, loosened checks.
- Speed and memory on the A5 are correctness: a hot-path change carries a before and after measurement.
- One commit per change. No rebase, amend, reset, stash or force push. Commit messages are in English.
- Nothing personal or secret is committed, and tracked files hold no path of a machine.
