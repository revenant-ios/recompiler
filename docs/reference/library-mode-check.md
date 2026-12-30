# Library mode: the check

What `tests/library/check.lua` builds and runs, on the Mac and on the phone.
Part of [library mode](library-mode.md).

## The check

`xmake l -P . tests/library/check.lua <out> [objc|swift] [--host-only]` builds a fixture library (`RCFClient`, `RCFToken`, and a category
`RCFClient (RCFExtra)`; Objective-C or Swift) and a host app (`xl-library-host`). The path of the script has to be absolute. The fixture is linked with
`-no_objc_category_merging`: ld64 merges a category into its class when both are in one dylib, which leaves the category list empty.

The fixture is two guest images: `RCFixture.dylib` links a second one, `RCSecond.dylib` (a protocol with a method and a property, and a class that adopts it), and the category's value is
42 only when the class of the second image is made, conforms to its protocol and answers. Both the manifest run and the lift run get `--library`, and each writes where it put every image
(`<name>.manifest-images.txt`, `<name>.images.txt`); `translate.lua` stops when the two differ, naming the image and both ranges.

The host part of the check first runs the loader on the Mac (`loader.c`): `xl_loader.c` itself, compiled for the Mac with `vm_allocate`, `vm_deallocate`, `vm_protect`,
`vm_region_recurse_64`, `dlopen` and `dlsym` replaced by a model of a process's address space (an allocation anywhere takes the lowest hole that fits), and library files that the test writes.
Fourteen scenarios, each in a process of its own, prove the loader:

| Scenario | Proves |
|---|---|
| a reservation kept until the load | `xl_reserve` holds the guest range and the host room; `xl_load` loads into them after the app grew; `xl_release` and a second reserve and load of the loaded library change nothing |
| release and reserve again | `xl_release` leaves the address space exactly as it was before `xl_reserve`, twice; `xl_load` after it takes the range itself |
| load without a reservation | a host that never reserved holds nothing while the app grows; the range under the main stack is still free, and `xl_load` takes it and loads |
| load without a reservation, guest range held | `XL_LOAD_RANGE_BUSY`, the message names the holder, nothing is held and nothing mapped, and the next load succeeds once the range is free |
| load without a reservation, no room for the host part | refused, and the guest range it took is given back |
| load without a reservation, `dlopen` fails | `XL_LOAD_DLOPEN_FAILED` and nothing held; a library without `xl_library_init` is refused and nothing held; the next load succeeds |
| a kept reservation, `dlopen` fails | a host that reserved keeps the guest range and the host room |
| the library fails to attach | the status is final, the guest range is given back |
| the reservation is not whole when the library attaches | `XL_LOAD_RESERVATION_LOST`, not `XL_LOAD_RANGE_BUSY`; the guest range is given back, and the next `xl_load` and `xl_reserve` answer the same |
| the registry fails to load after the attach | `XL_LOAD_REGISTRY_FAILED`, not `XL_LOAD_DLOPEN_FAILED`; final |
| the library refuses its image when it attaches | `XL_LOAD_ATTACH_REFUSED`, not `XL_LOAD_BAD_IMAGE`; final |
| the registry is gone when the library attaches | `XL_LOAD_REGISTRY_FAILED`, not `XL_LOAD_BAD_IMAGE`; final |
| refusals take nothing | an unknown format version, a missing registry, a header whose images, arena, words and aliases do not end at `high`, a second library while one is reserved; `XL_LOAD_BAD_IMAGE` follows the files |
| guest range only | `XL_LOADER_HOST_RESERVE=0` |

On the phone the check copies the library and its registry into one folder, runs four launches that must be refused, then grows the host to `XL_LIBRARY_RESIDENT_MB` (85 by default)
`XL_LIBRARY_LAUNCHES` times (1 by default) and expects these names `ok`, then `done` and `exit=0` in every launch:

| Control | Host argument | Proves |
|---|---|---|
| a range another mapping holds | `@LOW-HIGH` over the guest range, `--expect=busy` | `xl_reserve` refuses, the message names the holder, the occupant's pages are untouched (`occupant.intact`), the class is not registered |
| a guest image format this loader does not read | a copy of the library whose `version` word is 3, `--expect=image` | `xl_reserve` refuses with the version found, nothing is registered |
| a library whose registry is not next to it | the library alone in a folder, `--expect=registry` | `xl_reserve` refuses and names the missing file, no crash |
| an init without a reservation, over a mapping with data | `+LOW-HIGH` (a read-write mapping with a sentinel), `--expect=direct` | `dlopen` of the library and the call of `xl_library_init` without `xl_reserve` is refused, and the occupant's data is intact |

The device part's names:

| Name | Proves |
|---|---|
| `reserve`, `load` | the guest range was taken at the guest's own addresses, the library loaded wherever dyld put it |
| `class`, `create` | the public class is found by name and made |
| `methods`, `describe` | calls with `NSInteger` arguments and results, state kept between calls; a string built in the library |
| `bundle`, `bundle.path` | the library sees the host's `NSBundle.mainBundle` (same object, same path) |
| `token` | an object result of a public method |
| `category` | a method that a category of the guest adds to a guest class is found (the category is in the registry; Objective-C variant only) |
| `completion`, `completion.thread` | a host block called from the library, on a thread that is not the main one |
| `find.unloaded` | negative control: `xl_find_class` answers `NULL` after `xl_reserve` and before `xl_load` |
| `find.exact` | `xl_find_class("RCFClient")` is the class `NSClassFromString` finds |
| `find.unknown` | negative control: a name that no class and no hook answers, and a `NULL` name, give `NULL` |
| `find.thread` | `xl_find_class` from a thread that did not load the library finds the class that needs the hook |
| `find.before`, `hook.absent` (Objective-C variant) | negative control: before the guest installs a hook, `"RCFixture.Hooked"` is not found by any of the lookups |
| `hook.old`, `hook.guest`, `hook.exact`, `hook.unknown` (Objective-C variant) | the guest installs a hook that answers `"RCFixture.Hooked"`; `*outOldValue` is a function that answers `NO`; a registered name does not call the hook; unknown names call it and stay `Nil` |
| `find.hook` (Objective-C variant) | `xl_find_class("RCFixture.Hooked")` is the class, and the host's own `NSClassFromString` of it is still `Nil` |
| `find.swift`, `find.host`, `block.generic` (Swift variant) | the guest's `libswiftCore` installed its hook; `xl_find_class("RCFixture.Client")` finds the class that `NSClassFromString(@"RCFClient")` finds; the host's `NSClassFromString(@"RCFixture.Client")` is `Nil`; a host block passed to a private `@objc` method of a Swift class is called synchronously with a signed argument |

The `swift` variant builds the host with Swift code of its own (`hostswift.swift`, armv7, iOS 6.0) and its own `libswiftCore`, and expects the names `host.bridge.before`, `host.names`,
`names.disjoint` and `host.bridge.after` as well: the host's Swift makes a struct boxed as `AnyObject`, an `[Any]` and a `String`, and `host.m` keeps the class of each and the class of every
name in the host's `libswiftCore`. After the library loads the host's names answer with the host's classes, the registry registers classes that none of them shares a name with, and the boxes
are the same classes with the same contents.

`XL_LIBRARY_HOST_RUNTIME` names the folder with the host's runtime and overlays; unset, the package's armv7 Swift runtime is used.
`XL_LIBRARY_HOST_BRIDGING` makes the host's Swift import Foundation, so that the `[Any]` and the `String` cross as `NSArray` and `NSString`. iOS 6.1.3 has no `@rpath` in dyld: a library named
`@rpath/libswiftCore.dylib` is found through `DYLD_FALLBACK_LIBRARY_PATH` by its leaf name, which is how the check starts the host.

A watchdog `alarm` ends a hung host after 180 seconds. Everything a launch on the phone printed is in `device.txt` of the output folder as soon as the launch ends.

Under `XL_STATS=1` with `--linger=6`, the host stays for six seconds after its calls, so that one window of the statistics closes while it lives. Its output must have `xlate: guest stacks: L live, M KiB mapped; …`
with a live stack of at least a thread's size, and `xlate: budget: metadata arena A of S KiB touched, opaque words N of M, aliases U of S KiB` whose arena, word count and alias size are the
header's. The host takes `--mark=ADDRESS` and writes one byte in the middle of the arena after its calls, so the meter has something to count.
