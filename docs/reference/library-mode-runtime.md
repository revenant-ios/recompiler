# Library mode: the runtime

The switches of a running library, the stacks and the address space it holds, and how it treats threads, atomics and exceptions.
Part of [library mode](library-mode.md).

## Runtime switches and the files on the phone

A translated process writes nothing under `/private/var/revenant` by default. Every switch is read by one function, `xl_diag_on` of `src/runtime/xl_diag.h`: a
switch named `xl-<thing>` is on when the environment has `XL_<THING>` (capitals, `-` as `_`) or the phone has the file `/private/var/revenant/xl-<thing>`. The answer is
read once per process, so a file or a variable that appears later does not change a running process. Every file the runtime writes under `/private/var/revenant` is
opened by `xl_diag_open`.

| Switch | Effect |
|---|---|
| `xl-log` (`XL_LOG`) | turns on the files that every process writes: `xlate-crash.log` (the crash handler and `xl_fault`), `xl-exit.log` (each exit and each terminating signal, with the guest frames), `xlate-exception.log` (an uncaught exception), `xlate-variant-miss.log`, `xlate-nobridge.log`, `xl-dlsym.log` (a `dlsym` refused by the rule of [`dlsym`](../guides/build-and-translate.md)). A file bigger than 1 MiB is emptied when the next process opens it. With the switch off the crash handler prints to stderr |
| `xl-crash` | the crash handler prints the host registers and frames and, from the translated thread's state, the guest pc, `x0` to `x7` and the chain of guest frames. Without it nothing is printed and no region is read |
| `xl-stats` | the counters described under [the budget](#the-address-space-budget-of-a-loaded-library), a line per window of 5 s, and the per-message timing lines |
| `xl-trace` | a line in `xlate-msgtrace.log` for every message the guest sends to a host object. It probes the receiver with two `write` calls to `/dev/null` for each message, so it shifts timing. The flag is read at the first message of the process. `xl-trace-rc` adds the receiver's retain count (off by default) |
| `xl-trace-errno` | `xl-errno.log`, the `errno` of the file calls that the bridge makes |
| `xl-sysctl-trace` | `xl-sysctl.log`, a line for each of the first 50 `sysctl`/`sysctlbyname` calls and for every thousandth after them |
| `xl-shadow-log` | `xlate-shadow.log`, the classes that have protocols, properties or ivars, which a shadow does not carry |
| `xl-init-trace` | `init-trace.log`, the initialization of the bridge tables |
| `xl-collect` | `xlate-missing.log`: missing bridges are recorded in it, and the run goes on |
| `xl-poolcheck` | the journal of object lifetimes ([below](#xl_poolcheck-the-journal-of-object-lifetimes)) |

A crash that appears only in a run with `xl-trace` is not a finding about the guest until it also appears without it (with `xl-crash`, which does not change the timing).

### `xl-stats`

Each message that the guest sends to a host object is timed from the entry of `xl_h_objc_msgSend` to the decision (the routing). A message sent dynamically is timed again across
the host call. The process prints, for each thread that starts or ends, `xlate: threads: created|ended (guest stack N KiB, U KiB of it used): L live, C created, E ended, S KiB of
guest stack live, D KiB the deepest use of one`, and after the 1,000th, the 5,000th and every 10,000th dynamic message `xlate: messages: N in all, D of them dynamic; routing R us in all
(A us each), host call H us in the dynamic ones (B us each)`, followed by the four dynamic messages (class and selector) that took the most time. A thread of the library, started with the
flag, wakes at a fixed interval, samples the host `pc` of each running thread, and every window prints `xlate: profile: S samples …` with the buckets that have most samples and the
pairs of receiver class and selector that were sent most often in the window. `tools/profile_symbols.lua` resolves the sampled addresses to the symbols of the guest image.

Reading a window: many samples and few messages is guest code (or code of the system that no message reaches); many messages and the samples in `objc_msgSend`,
`CFDictionaryGetValue` or in `_xl_*` symbols is the bridge.

The counters are per thread, written with no lock on the path of a message and read by the thread that prints. The totals are exact; the table of classes and selectors of a window
misses at most the one message each sending thread was counting when the window closed.

The `xlate: no bridge for -[Class selector]` lines on stderr, with the receiver and the guest frames, belong to the same switch. They say that a guest message to a host object found no
generated bridge; the message is then sent through the host method's own type encoding (`xl_dynamic_send`), whose arguments and result may be objects, classes, selectors, pointers,
`float`, `double` and integers of up to 64 bits, in at most eight integer arguments and eight vector arguments. A message whose method has a structure, a union or a vector among them,
or more arguments, stops with `xlate: message without a bridge (argument type)` (or `return type`, `stack-passed arguments`).

The lines are written in full for the first three messages of each class and selector; after that one line says `N messages so far` for every 10,000th.

### `XL_POOLCHECK`: the journal of object lifetimes

`XL_POOLCHECK` in the environment, or the file `/private/var/revenant/xl-poolcheck`, turns on a journal of the events that decide whether an object is released twice or too early:
`proxy-new`, `proxy-live`, `proxy-retain`, `proxy-release` and `proxy-autorelease` (with the retain count and the caller's address), `proxy-dealloc` and `proxy-free`, the `retain`,
`release` and `autorelease` the guest sends through the bridge, `pool-push`, `pool-pop`, the entries of the pool that a `pool-pop` drains (`pool-entry`; a token whose page has not the pool's
magic is `pool-pop-bad-token`), `alloc-object`, `create-instance` and `object-dispose`. The events go into a ring of 262,144 entries (`XL_JOURNAL_SIZE`). The ring is written to stderr and
to `/private/var/revenant/xl-journal.log` when the process gets `SIGABRT`, `SIGSEGV` or `SIGBUS`: a header line, the last 3,000 events, and every event of the objects that the last
`pool-pop` of the crashing thread drained, one line each: `xlate-journal: #SEQUENCE t=THREAD OP POINTER extra=… caller=… isa=… CLASS`, ended by `xlate-journal: end`. `xl_journal_dump(why)`
writes the same dump on request.

With the switch off the cost is a flag test. The code is `src/runtime/journal.m`; `tests/proxytable` runs it on the Mac.

### `XL_LOADER_HOST_RESERVE=0`

A diagnostic switch for comparing placements: with `XL_LOADER_HOST_RESERVE=0` in the environment `xl_reserve` takes only the guest range (at its fixed address) and leaves the room for
the host part to `dlopen` at `xl_load`, which then takes the first hole that fits. The risk of the switch is a `dlopen` that finds no hole of the host part's size when `xl_load` runs late in the
process's life (`XL_LOAD_DLOPEN_FAILED`); `before-dlopen` and its `largest_size` against `host_size` of the config line show whether one is there.

## The guest stack of a thread

A thread that enters the guest maps its own guest stack, as long as the stack the thread itself has (`pthread_get_stacksize_np`, rounded up to a page) plus one page below it that is
`PROT_NONE`. The main thread is not a case of its own: the system reports its stack as it is. The rule is `xl_stack_length` in `src/runtime/xl_tsd_guard.h`, and the guest never needs
more guest stack than the thread has stack; a larger size is address space nothing can use.

A mapping that fails is not replaced by a smaller one: the process stops (`abort`) with `xlate: cannot set up a thread for translated code: the mapping of the guest stack with its guard page, as
long as the thread's own stack, of N bytes failed, errno E`, the count of threads and the address map. The same holds for a thread whose own stack the system reports as nothing, or as so long that
the length with the guard is no size at all: the process stops with `xlate: cannot set up a thread for translated code: the thread says its own stack is N bytes long, and no guest stack can be as long as that`.
The page below the stack is always inaccessible, so a guest frame that goes below the stack faults. A `SIGSEGV` or `SIGBUS` whose address is in that page prints
`xlate: the guest stack of this thread overflowed: …` before the crash dump, so a stack overflow is told from a bad pointer.

`xl_stack_map` maps the stack and its guard, and `xl_stack_used` reads how deep a stack has been written. The stack, the thread-specific page and the state of a thread are released together when the
thread ends (`xl_state_destroy`, a `pthread_key_t` destructor), so a thread that came and went leaves nothing behind. The runtime counts the threads it set up (`created`, `ended`, the guest stack of the
live ones); `created - ended` is the number of live threads, to be compared with the thread count of the process.

## The address-space budget of a loaded library

What a process gives the library is stated in one table and nowhere else: the file (the dylib's own size, and `[low, high)` of the guest image's header) and the number of threads that enter the guest.

| Part | Size | Where the number comes from | When it is taken, and what a failure is |
|---|---|---|---|
| the host part (the dylib: lifted code, bridges, data, the bytes of the guest image, link data) | the dylib's segments | the linker | `dlopen` in `xl_load`: `XL_LOAD_RANGE_BUSY` (no hole of that size) or `XL_LOAD_DLOPEN_FAILED` |
| the guest images | `images_high - low` | `xlate`: the images' own segments, one after another at the 16 KiB granule | with `[low, high)`, at the start of `xl_load`: `XL_LOAD_RANGE_BUSY` with the holder |
| the metadata arena | `arena` | the build variable `XL_METADATA_ARENA` | the same reservation |
| the opaque 64-bit words | `word_slots` × 32 bytes | the build variable `XL_WORD_SLOTS` | the same reservation |
| the aliases | `aliases` | the build variable `XL_ALIAS_ARENA` | the same reservation |
| a guest stack for each thread in the guest | the thread's own stack and a page | `pthread_get_stacksize_np` ([the rule](#the-guest-stack-of-a-thread)) | when the thread first enters the guest: the thread stops with a message that names the size |
| the thread-specific pages of each such thread | 2 pages | the offset in `include/xl_tsd_offset.h` | the same moment |

Before `xl_load` and after `xl_load` failed with a status that is not final, the library holds nothing (a host that calls `xl_reserve` holds `[low, high)` and the host part's size from that call
on, by its own choice). A loaded library is not unloaded: its classes are registered with the Objective-C runtime and its threads run, so what it holds it holds until the process ends.

Three of the numbers are not derived from the library, because nothing in the library bounds them, and each is a limit. The end of the words and of the aliases is a message of this runtime; the end of the arena belongs to the guest's Swift runtime:

- **The arena** holds the metadata the guest's Swift runtime builds (generic types, witness tables), which have to lie where the runtime tells a class of the
  guest from a class of the host by the address. Its size is `arena` of the header. The recompiler only
  reserves it: the allocator is the guest's own `libswiftCore`, so nothing here reports a full arena, and `xl-stats` shows how much of it is touched.
- **The words** are the 64-bit values that the guest hands to the host where the host has a pointer, each a slot for as long as the process lives. Its end is
  `… needs a slot of the table of opaque 64-bit words, which holds N distinct words and is full`.
- **The aliases** are the 8-aligned copies of the host's constant strings and protocols that the guest was handed. Its end is `xlate: the arena of 8-aligned copies of host constants is full`.

Under `xl-stats` every window prints what is in use:
`xlate: guest stacks: L live, M KiB mapped; the deepest live one has used U KiB of S KiB, the deepest ever D KiB` and
`xlate: budget: metadata arena A of S KiB touched, opaque words N of M, aliases U of S KiB`. `A` is the end of the highest page of the arena that is in memory (`mincore`); when the kernel
does not answer, the line says `metadata arena of S KiB not read (mincore: errno E)` and gives no number.

The crash report of `xl-crash` has the same two lines, right after its `xlate: signal` line, so a process that dies before its first window is over says what its address space held when it
died. In the handler the lines are made without `printf` (`src/runtime/xl_budget_lines.h`, the same builders the window uses), nothing is allocated, and the list of the threads
is read under `pthread_mutex_trylock`; when another thread holds the lock the line says `not read (the lock of the list of threads is held)`.

A third line follows the two in both places, `xlate: pair stores: …` ([pair exclusives](#pair-exclusives-ldxp-and-stxp)).

The sizes of the two tables are set by the translation (`XL_WORD_SLOTS`, `XL_ALIAS_ARENA`). Their values come from the highest use that a window or crash
line printed, multiplied by a large margin.

## `sysctl` and `sysctlbyname`

`sysctl` and `sysctlbyname` are manual bridges (`src/runtime/sysctl_bridge.m`): the guest's structures are not the host's, so a value is translated by the layout of its name and not
by a size. The kind of a name comes from a table by number and, for every other name, from the format string that the kernel itself reports (`sysctl` with `{0, 4, mib…}`, the format of an
object), cached for 64 names:

| name | host value | guest value | what the bridge does |
| --- | --- | --- | --- |
| `kern.boottime` | `timeval`, 8 bytes | `timeval`, 16 bytes | `tv_sec` widened to 64 bits, `tv_usec` to 32 plus padding |
| `vm.loadavg` (`S,loadavg`) | `loadavg`, 16 bytes | 24 bytes | the three `fixpt_t` and the scale, widened |
| `kern.proc.all`, `.pid`, `.pgrp`, `.session`, `.tty`, `.uid`, `.ruid`, `.lcid` | `kinfo_proc` | 648 bytes | every field converted (`extern_proc` 296 bytes, `eproc` 352; pointers zero-extended); the whole list is fetched on the host and `ENOMEM` with length 0 is decided there |
| `S,timeval` of another name | 8 bytes | 16 bytes | as `kern.boottime` |
| a format `L` or `LU` (`long`, `unsigned long`) | 4 bytes | 8 bytes | widened, signed or unsigned |
| `S,clockinfo`, `S,xsw_usage`, the `CTL_SYSCTL` tree, `kern.procargs`, `kern.procargs2`, `CTL_NET` `PF_ROUTE` with `NET_RT_DUMP` or `NET_RT_FLAGS` | the same in both | the same | passed through |
| an `int`, a quad, a string or a node (`hw.ncpu`, `hw.memsize`, `hw.machine`, `kern.ostype`, `kern.osversion`, `kern.hostname`, `kern.argmax`, …) | the same in both | the same | passed through |
| a name that does not exist | | | the host's own error (`ENOENT`), returned as it is |
| any other structure that exists | | | stderr `xlate: sysctl NAME exists on this system but the bridge has no arm64 layout for its value …` and `ENOTSUP` |

A buffer that is too small for a translated value gives `ENOMEM` and a length of 0, as the 64-bit kernel does; a size probe (no buffer) gives the guest size. A write (`newp`) to a
translated name gives `ENOTSUP`. A guest loop that waits until two reads of `kern.boottime` agree depends on the 16-byte answer, so the bridge fills the whole buffer.

## Two threads that send at once

The tables the route reads are written while the program runs: a class of the guest gets its shadow at its first use, a method its function, a host method its variant. They are `CFDictionary` objects, which two threads may
read together and no thread may read or change while another changes them.

The tables are behind read-write locks (`src/runtime/xl_shared_table.h`): a table is a `struct xl_shared_table`, which no `CFDictionary` call accepts, so a caller cannot reach one without the lock.
`xl_shared_get` reads under the read side and `xl_shared_set` writes under the write side. A thread that did not find a key and wants to put it does not keep what it saw under the read side:
`xl_shared_claim` takes the write side, looks again, and returns the value that is in the table, its own or the one another thread put first (`xl_shared_claim_pair` does the same for two tables that lead to each
other, a host class and its twin; both must be behind one lock, and the process stops with `xlate: the two tables of a pair are behind different locks` when they are not). Several lookups that must agree are
one read section: `xl_class_from_guest` asks for the shadow, the twin and the class waiting to be built in one, because a class is moved from "waiting" to "built" in one write section. A message takes three read
sections (the class, the shadow method, the variant).

The lock that fails stops the process with `xlate: the lock of the runtime's tables could not be taken to read|taken to write|given back (error N)`: going on would break the invariant silently.

The table of dynamic messages keeps a mutex: a dynamic message is a host call, so the lock is taken once per call and held for one probe of the table.

## Pair exclusives (`LDXP` and `STXP`)

clang compiles a 16-byte atomic for arm64 to a loop of a load-pair and a store-pair: `ldxp`, change, `stxp`, again when the status is not 0. Its 128-bit atomic load is `ldxp`, `stxp` of the same two words,
again; its atomic store is an `ldxp` into the zero register and an `stxp`.

**Where the guest has them.** In the reCAPTCHA Enterprise SDK's guest images, pair exclusives occur in `libswift_Concurrency` (the status of a task and of a default actor) and in `libswiftCore` (the reference
counts of a side table, the metadata allocator's pool and two caches). The SDK itself, `libc++`, `libc++abi` and the other overlays have single-word exclusives only.

**How they are lifted** (rellume patch 0014, `src/runtime/pair.c`).

- `LDXP` loads both words atomically and records them and the address in the monitor of the thread (`EXCL_ADDR`, `EXCL_VAL`, `EXCL_VAL2` at the end of the state). The address is recorded with its lowest
  bit set, so a single-word `STXR` never matches the monitor of a load-pair, nor an `STXP` the monitor of an `LDXR`. The load takes no lock.
- `STXP` calls `rellume_aarch64_stxp(address, armed, the two recorded words, the two new words)`. An address that is not a multiple of 16 stops the process there, armed or not. Not armed (no load-pair
  before it, another address, the monitor cleared by `CLREX` or by an exclusive store) answers 1 and reads nothing. Armed, it takes the lock of the address, compares both words in memory with the
  recorded ones, stores both when they are the same and answers 0, answers 1 when they are not. The monitor is cleared either way.
- The pair forms of 32-bit registers are 64 bits wide and lift as the 64-bit `LDXR` and `STXR` do.

**The lock.** 64 locks in the library's own data (`XL_PAIR_LOCKS`), chosen by the address (`(address >> 4 ^ address >> 10) & 63`), each a word taken with `__sync_lock_test_and_set` and released with `__sync_lock_release`. A thread that finds its lock
taken spins, and after `XL_PAIR_SPINS` tries gives up the processor with `thread_switch`. It is not a `pthread_mutex`.

**Two pairs that share a word.** The lock is chosen by the 16 bytes a pair lies in. That is right only when two different pairs never share a word, and arm64 makes it so: a 64-bit load-pair or store-pair
at an address that is not a multiple of 16 is an alignment fault, with the monitor armed or not. The lifted code does not fault by itself, so the pair store refuses such an address before it looks at the
monitor, with `xlate: a store-pair at 0x... is not aligned to 16 bytes: arm64 answers it with an alignment fault, so the process stops here` and `abort`. The load-pair is not checked: it changes nothing, and the
store-pair of its loop stops the process. A pair at a multiple of 16 lies in one page and in the 16 bytes of one lock.

The 32-bit pair needs no rule of the runtime. It is one 64-bit exclusive of the host, which stores whole or faults. The translation is therefore an arm64 without `FEAT_LSE2`: an exclusive that is not aligned
to its size stops the process where newer processors would run some of them.

**The rule of the lock.** The held section is two loads, a comparison, two stores and four counters, with no call. The check reads the calls of the armv7 object: the pair store calls `thread_switch`, while it
waits and holds nothing, and its refusal, which does not return; `write` and `abort` are called by the refusal only. A fault taken with the lock held makes the crash handler report and the process end: the handler
does not take the locks, and no path goes back to guest code. The runtime installs no guest signal handler. A change that lets a fault return to guest code has to release the lock on that path first.

**The line.** In every window of `xl-stats` and in the crash report:

`xlate: pair stores: S stored and F failed in this window, S stored and F failed since the start (a failed one found the pair changed after its load); W waited for a lock and gave up the processor Y times; H of 64 locks held now`

(the crash report has no window part). `F` counts store-pairs whose pair another thread had changed since the load-pair. `W` counts stores that found their lock taken, `Y` the times such a store gave up the processor. `H` other than 0 in a
crash report says the crash is inside a pair store.

## C++ exceptions from guest code

Objective-C and C++ exceptions work in a library as they do in an executable: `@throw` in a guest frame, an `NSException` the host raises, `@catch` of a guest subclass, of `NSException` and of `id`,
`@finally`, and a C++ `throw` in guest code with `catch` by value, by reference, by a base class, by `...`, destructors on the way, `std::rethrow_exception` and a `std::exception_ptr` kept past the handler.
A guest image that carries libc++ and libc++abi throws and catches through the host's libc++abi ([how it works](../explanation/how-it-works.md#decisions-in-the-translator)); the checks are
[libcxxexceptions](corpus.md#libcxxexceptions) and [libexceptions](corpus.md#libexceptions).

What does not work:

- A host `catch` of a type that a guest image defines (`catch (const std::exception &)` in the host, for a `std::runtime_error` that guest libc++ built) does not match, because the guest's `type_info` has no
  host layout that the host's `catch` compares equal to its own; the host's `catch (...)` takes it. A guest `catch` of a class that the host throws is not tried by a test: a guest `catch (int)` takes a host `int`, and a
  guest `catch (...)` takes everything the host throws.
- `__cxa_init_primary_exception`, `__cxa_allocate_dependent_exception` and `__cxa_free_dependent_exception`, which libc++'s `std::make_exception_ptr` uses, are absent from iOS 6.1.3's libc++abi; a call is a loud fault.
- A landing pad whose catch names a `type_info` that no guest image defines is dropped, and xlate says how many; a function with an exception specification keeps plain calls.
