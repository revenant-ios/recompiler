# The recompiler

**A static binary recompiler: a compiled 64-bit (arm64) iOS application in, a 32-bit (armv7) binary that runs on iOS 6 out, without source and without rewriting the app.**

It lifts each arm64 function to LLVM IR (via [Rellume](https://github.com/aengelke/rellume)), rewrites the Objective-C metadata and data segments for the 32-bit runtime, re-emits the code as armv7, and links it against a small support runtime plus generated ABI bridges. The result is an ordinary armv7 Mach-O that a real iOS 6 device, or an emulator, loads and runs as a normal app.

The status of the port, and how the pipeline works, is in [how it works](docs/explanation/how-it-works.md).

## Build

From the top of this repository, with the packages of [revenant](https://github.com/revenant-ios/revenant) that `xmake.lua` pins:

```sh
xmake f -P . -y
xmake build -P . xlate xlgen
```

Then translate an arm64 executable, as [build and translate](docs/guides/build-and-translate.md) describes. Every document is in [the index](docs/README.md).

## Part of revenant

The recompiler is a component of [revenant](https://github.com/revenant-ios/revenant), which builds modern apps for old iOS devices. Revenant's package [`packages/r/recompiler`](https://github.com/revenant-ios/revenant/tree/main/packages/r/recompiler) builds the `xlate` and `xlgen` tools from this repository at a pinned commit.

## License

MIT. `LICENSE` and `REUSE.toml` cover this repository.
