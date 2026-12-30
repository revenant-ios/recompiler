# Library mode: the loader

The guest image's format, the loader's calls, the lookup of a class by name, and what the phone's dyld and kernel do.
Part of [library mode](library-mode.md).

## The guest image (`include/xl_guest_image.h`)

The loader, the runtime and `xlate` include one header, which is the format. All numbers are little-endian 32-bit words, every address, size and offset is a multiple of
the 16 KiB granule (`XL_GUEST_GRANULE`; `xlate` refuses a segment that is not).

| Part | Layout |
|---|---|
| header (at the start of the section) | `magic` `XLGI` (`0x49474c58`), `version` (2), `low`, `high` (the range the loader reserves), `segment_count`, `images_high` (the end of the last segment), `arena` (bytes), `word_slots` (a count), `aliases` (bytes) |
| `segment_count` records, right after the header | `address`, `size` (in the guest), `offset` (of its bytes from the start of the section), `length` (bytes in the file: the segment without its zero tail, up to the granule), `protection` (`1` read, `2` write; what the segment has when the library is ready) |
| bytes | each segment's `length` bytes at its `offset`; a segment that is all zeros has `length` 0 |

`[low, high)` is everything of a fixed size that the loaded library holds beside its own dylib, in this order: the guest images up to `images_high`; the arena of
`arena` bytes that the guest's Swift runtime builds its metadata in; the table of opaque 64-bit words (`word_slots` slots of 32 bytes: 16 of an inaccessible address that
stands for the word on the host's side, 8 of the word, 8 of the index); and the `aliases` bytes of 8-aligned copies of host constants. `high` is exactly where the last
one ends (`xl_guest_budget_fits`). In a library the guest images lie one after another at the granule. A program that is not a library keeps its images at megabytes, and
has no header.

The slots are not in the section. `xl_guest_slots` (`{address, value}` words, sorted by address) and `xl_guest_slot_count` are host data of the dylib, because the `value` of
a slot is the address of a symbol (a class, an `xl_objc_ro_*` structure, `__CFConstantStringClassReference`, a system symbol) that dyld relocates when it loads the dylib.
A guest word that holds such an address is zero in the bytes.

### Load order

1. The reservation reads the header of the file (not the section in memory): refuses a wrong `magic` or `version`, takes `[low, high)` with `vm_allocate` at the fixed address and
   `VM_PROT_NONE`, and takes the size of the host part anywhere with `VM_PROT_NONE`. If the guest range is held it fails with the region that holds it, its range, what it is
   and its size. It also refuses a library whose registry file (`<name>-classes.dylib` in the same folder) is not there. `xl_load` makes the reservation itself when it runs, so a
   host that only calls `xl_load` holds no address space of the library until it uses it.
2. `xl_load` gives the host reservation back and `dlopen`s the dylib: dyld takes the first hole that fits, which is the one just given back. It calls `xl_library_init`.
3. `xl_library_init` checks the header again (`magic`, `version`, that every segment and every slot is inside `[low, images_high)`, that the arena, the words and the aliases end at
   `high`), checks that `[low, high)` is one untouched `VM_PROT_NONE` range (it writes nothing if it is not), then for each segment: `mmap(address, length, READ|WRITE, MAP_FIXED|MAP_PRIVATE)`
   of the file at the segment's `offset`, and `vm_protect` read-write for the zero tail. It writes every slot, makes the arena, the words and the aliases read-write where they lie
   (the 16 bytes of address of each word stay inaccessible), applies the segment's `protection`, `dlopen`s the registry, runs the guest's initializers (once, behind a lock) and returns.

Pages of the guest that nothing touches stay clean file pages and are not in the resident set.

## Loader API (`include/xl_loader.h`)

| Function | Does |
|---|---|
| `xl_load(path)` | takes the guest range and room for the host part if the host did not reserve them, gives the host room back, `dlopen`s, calls `xl_library_init`; the library owns the guest range from then on. A load that fails before the library's initialization gives back what it took itself |
| `xl_reserve(path)` | optional: reads the guest image's header from the file and takes the guest range and room for the host part, `VM_PROT_NONE`, and keeps them until `xl_load` or `xl_release`. After a failed `dlopen` a host that reserved still holds both |
| `xl_release()` | gives back the guest range and the host room that `xl_reserve` holds; `xl_reserve` or `xl_load` can take the ranges again later, if they are still free. Nothing happens when nothing is reserved or the library is loaded |
| `xl_load_error()` | text of the last failure |
| `void *xl_find_class(const char *name)` | the Objective-C class (a `Class`, as a pointer) that the loaded library answers to for `name`, or `NULL`: before `xl_load` succeeded, for a `NULL` name, or for a name the library has no class of. Calls the library's export `xl_library_class` (found with `dlsym` on the handle of `xl_load`) |

Statuses: `XL_LOAD_OK`, `XL_LOAD_BAD_IMAGE` (not an armv7 dylib, no guest image, a `magic` or `version` that is not read, no registry next to the library), `XL_LOAD_RANGE_BUSY`
(the guest range is held, naming the holder; or no hole of the host's size), `XL_LOAD_DLOPEN_FAILED` (the library; the message has dyld's text), `XL_LOAD_MAP_FAILED` (`mmap` or
`vm_protect` of the guest's segments, the arena, the words or the aliases failed), `XL_LOAD_RESERVATION_LOST` (the reservation was not an untouched inaccessible range when the
library attached), `XL_LOAD_REGISTRY_FAILED` (when the library attached, its registry was not next to the image dyld had loaded, or dyld refused it), and `XL_LOAD_ATTACH_REFUSED`
(the library itself refused the guest image when it attached).

A status says by itself whether another call can help:

| Status | Another `xl_load` | Why |
|---|---|---|
| `XL_LOAD_RANGE_BUSY`, `XL_LOAD_DLOPEN_FAILED` | can succeed | they come before the library's initialization has run: the loader gave back what it took itself, and the next call starts again |
| `XL_LOAD_BAD_IMAGE` | answers the same while the files are the same | the loader found it in the files, before the library's initialization ran. Nothing is remembered: with the files put right the next call loads. (A second library while another is reserved is refused with this status too, until `xl_release`) |
| `XL_LOAD_MAP_FAILED`, `XL_LOAD_RESERVATION_LOST`, `XL_LOAD_REGISTRY_FAILED`, `XL_LOAD_ATTACH_REFUSED` | answers the same until the process ends | they come after the library's initialization has run, which happens once in a process: the loader remembers the status, gives the guest range back and loads nothing again |

The library reports `XL_LIBRARY_OK`, `XL_LIBRARY_BAD_FORMAT`, `XL_LIBRARY_NOT_RESERVED`, `XL_LIBRARY_MAP_FAILED`, `XL_LIBRARY_NO_REGISTRY` or `XL_LIBRARY_REGISTRY_FAILED` from `xl_library_init` (`xl_guest_image.h`); the loader turns
them into the statuses above. Called before `xl_load` by a host that never reserved, `xl_library_init` answers `XL_LIBRARY_NOT_RESERVED` and maps nothing, and any entry of the
library aborts with "the guest image of the translated library is not attached".

## The class of a name (`xl_find_class`, `xl_library_class`, `objc_setHook_getClass`)

`NSClassFromString(@"RCFClient")` finds a class the library registered under that Objective-C name. It does not find a Swift class by the name Swift gives it, `"Module.Class"` or the
mangled name: iOS 6 has no `objc_setHook_getClass`, the call that lets the Swift runtime answer those names. The library provides the call itself, as a bridge
(`_objc_setHook_getClass` in `src/runtime/bridge-provides.txt`; the translation report says `manual bridge xl_manual_objc_setHook_getClass`), so a guest `libswiftCore`
installs its `getObjCClassByMangledName` there. The runtime keeps the hook and asks it as Apple's libobjc does, after its own table and only for a name the table does not have:

| Who asks | Order |
|---|---|
| the guest's `objc_getClass`, `objc_lookUpClass` and `NSClassFromString` | the registered name (with the `XLG.` prefix rule of the namespaced images), then the installed hook; the answer is the class's shadow |
| the host's `xl_find_class(name)`, through the library's `void *xl_library_class(const char *name)` | the same lookup (`objc_lookUpClass` semantics: the class is not initialized, no class handler) |
| the host's own `NSClassFromString` | the host's libobjc alone: it has no hook, so it does not find a Swift class by `"Module.Class"`; this is the reason for `xl_find_class` |

The first hook a guest installs gets, in `*outOldValue`, a guest function that answers `NO`, so a hook can chain to the one before it. A hook that asks the lookup again from
inside itself is not called a second time on that thread. What the hook answers with is a guest `Class`; the runtime turns it into the host class (`xl_class_in`).

```c
void *xl_find_class(const char *name);       /* loader (xl_loader.c): Class or NULL */
void *xl_library_class(const char *name);    /* export of the library, found with dlsym; the loader calls it */
```

A host that built its own loader reads the class with `dlsym(handle, "xl_library_class")`, with the handle of its `dlopen` of the library, after `xl_load` returned
`XL_LOAD_OK`; the export answers `NULL` before the library is ready.

## The address-space map (`XL_LOADER_MAP`)

With `XL_LOADER_MAP` set in the environment to anything but `0`, the loader prints the process's virtual memory to `stderr` (or the crash log, where the runtime's
other lines go) in the phases `before-reserve`, `reserve`, `before-dlopen`, `release` and `load` (a failed call prints `reserve-failed` or `load-failed`), and, once
`xl_library_diagnostics` has installed the handlers, `crash` (a fatal signal) and `fault` (a guest fault). After `reserve` one line
`xl-map reserve config host_reserve=0|1 host_size=… host_low=… guest_low=… guest_high=…` gives the placement.

| Line | Fields |
|---|---|
| `xl-map PHASE begin`, `xl-map PHASE end` | the walk of one phase |
| `xl-map PHASE region START END SIZE PROT/MAX SHARE TAG NAME` | one mapping from `vm_region_recurse_64` (submaps are entered): `PROT` and `MAX` as `rwx` with `-` for a missing bit, `SHARE` the share mode, `TAG` the `user_tag` in decimal, `NAME` the path of the image whose segment overlaps it, else `malloc`, `malloc small`, `malloc large`, `malloc tiny` or `stack`, else `-` |
| `xl-map PHASE hole START END SIZE` | a free range of 1 MB or more between two mappings, counted up to `XL_VM_MAP_USER_END` (`0x40000000`) |
| `xl-map PHASE summary mapped=… free=… largest_start=… largest_size=… free_below_0x30000000=…` | totals over the walk |

The code is one header, `include/xl_vm_map.h`, that the loader and the runtime both include.

## What the phone's dyld and kernel do

The design relies on these behaviours of iOS 6.1.3, armv7, which the device part of the check exercises:

- `dlopen` of a dylib linked at address 0 slides it into the first hole that fits (`vm_allocate` anywhere): the range that `xl_reserve` took and `xl_load` gave back, in the same call.
- `MAP_FIXED|MAP_PRIVATE` of the pages of a file over a `VM_PROT_NONE` `vm_allocate` reservation replaces the reservation exactly; a write copies the page and does not change the file; `vm_protect`
  to read-only makes a write fault.
- A dylib that is larger than a few tens of megabytes loads; dyld reports `F_ADDFILESIGS` failures for its signature, which do not stop the load.
- Mapped code that is never run costs no resident memory.
- A library whose install name is `@executable_path/<leaf>` is found by dyld with no environment. A name `@rpath/<leaf>` is found only through `DYLD_FALLBACK_LIBRARY_PATH`.
