# Documentation

The documents of the recompiler, by kind ([Diátaxis](https://diataxis.fr)): guides do one task, references are facts to look up, and explanations say why.

| Document | About |
| --- | --- |
| [Build and translate](guides/build-and-translate.md) | the commands, the guest libraries, what a bind names, and how to translate a library |
| [Contributor guide](guides/contributing.md) | the layout, the conventions, the devices |
| [How it works](explanation/how-it-works.md) | the pipeline, the status, the Swift runtime's classes, the scope |
| [Library mode](explanation/library-mode.md) | a translated library inside an app's process: the address constraint, the loader, the runtime in a foreign process |
| [Library mode](reference/library-mode.md) | what the build takes and writes, the bases that link and run, and what is not done |
| [Library mode: the types of a method](reference/library-mode-methods.md) | integers, blocks and floating-point values that cross between the host and the guest |
| [Library mode: the loader](reference/library-mode-loader.md) | the guest image's format, the loader's calls, the lookup of a class |
| [Library mode: the runtime](reference/library-mode-runtime.md) | the switches, the stacks, the address-space budget, atomics and exceptions |
| [Library mode: the check](reference/library-mode-check.md) | what the check of the library mode builds and runs |
| [Corpus and benchmark](reference/corpus.md) | what each check proves |
| [Extra inhabitants of a pointer](reference/extra-inhabitants.md) | the 4 GB rule of arm64 Swift against 32-bit host pointers: the contract (get, store, count), the idiom the lift rewrites, an inventory of every guest image, and the limit of 4096 |
| [The reCAPTCHA helper: the app side's contract](reference/recaptcha-helper.md) | how an app starts the helper process of the translated reCAPTCHA SDK and talks to it: the spawn, the lines of the protocol with their names, what the app side must do on each end of the pipe, where the helper's output and a crash go, its state |
| [Runtime helpers of the lifted code](reference/lifted-helpers.md) | the C helpers that the AES, SHA-1, SHA-256, PMULL and half-precision FCVT instructions are lifted to: symbols, prototypes, the buffer contract, what is left unlifted and why |
