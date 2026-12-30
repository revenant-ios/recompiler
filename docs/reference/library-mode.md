# Library mode

What `XL_LIBRARY=1` builds, and the choices of the build. The design is in
[library mode](../explanation/library-mode.md); the commands are in
[the guide](../guides/build-and-translate.md#translate-a-library).

The other pages of this reference:

- [The types of a method](library-mode-methods.md): how the translator types a method, a block and a floating-point value that cross between the host and the guest.
- [The loader](library-mode-loader.md): the guest image's format, the loader's calls, the lookup of a class by name, and what the phone's dyld and kernel do.
- [The runtime](library-mode-runtime.md): the switches of a running library, the stacks and the address space it holds, and how it treats threads, atomics and exceptions.
- [The check](library-mode-check.md): what `tests/library/check.lua` builds and runs, on the Mac and on the phone.

## Build interface

`XL_LIBRARY=1 xmake l -P . tools/translate.lua <input>.dylib includes.h out/ [guest images]` writes `out/<name>.dylib`
and `out/<name>-classes.dylib`; the two files go into one folder, and the second is found by its name.

| Variable | Meaning | Default |
|---|---|---|
| `XL_LIBRARY` | build a dylib instead of an executable | unset |
| `XL_BASE` | address of the first guest segment: where the loader maps the guest image | `0x10000000` |
| `XL_INSTALL_NAME` | install name of the output | `@rpath/<name>.dylib` |
| `XL_METADATA_ARENA` | bytes of the arena for the metadata the guest's Swift runtime builds ([the budget](library-mode-runtime.md#the-address-space-budget-of-a-loaded-library)) | the writable segments of the guest images |
| `XL_WORD_SLOTS` | how many distinct opaque 64-bit words the guest may hand to the host; a power of two, 32 bytes of address space each | 262144 |
| `XL_ALIAS_ARENA` | bytes for the 8-aligned copies of host constants | 4 MiB |
| `XL_SWIFT_HOST_ANCESTORS` | Swift classes with an Objective-C ancestor are host objects with a twin | unset |
| `XL_REPLACES` | guest images that stand for system libraries | unset |
| `XL_NAMESPACE` | prefix of the Objective-C class names of every guest image but the first; `none` leaves the names | `XLG.` |
| `BACKPORTS_DIR` | folder with the `lib*Backports.dylib` of the app's build: the imports the iOS 6.1.3 shared cache lacks bind to them | unset |
| `XL_PROXY_CLASSES` | `1` keeps every class the Backports export bound to them, also one the iOS 6 cache has | unset |

A library for an app that ships the Backports is translated with `BACKPORTS_DIR`. Without it every weak import the cache lacks
(`NSURLComponents`, `NSURLQueryItem`, `NSURLSession`, `NSISO8601DateFormatter`, `WKWebView`, `NSDateInterval`, the `NSURL*Key` constants and
the like) is left unbound and is nil or zero on the phone, even though the app carries the class; the translation lists them in
`weak-absent.txt` and, for classes, in `uncovered-classes.txt`. With it the library gets one load command for each Backports library it uses
(`-dead_strip_dylibs` drops the others), by that library's install name, `/private/var/revenant/lib/org.revenant.backports/lib<Name>Backports.dylib`;
the app has to have those files. The registry and the loader do not change.

A class reference is covered, and bound strongly, when it is bound to a Backports library, or to a system library whose copy in the iOS 6.0 cache
exports the symbol (`dyld.exported_by`, the check the import check of the translation applies), or, for a flat lookup, when the class is in
`classes_armv7.json` of that cache. The others are uncovered: the translation imports them weakly (`macho.weaken_classrefs`), so a phone that lacks
them has nil and not a failed load. The class list is a JSON object, and it is read by its keys.

### Which class binds to the proxy and which to the system library

The Backports come first in the link, so every class symbol they export binds to them, whether or not the iOS 6 cache has the class: a Backports
library exports `_OBJC_CLASS_$_X` as an alias of its proxy `RevenantX` ([how the Backports load](https://github.com/revenant-ios/revenant/blob/main/docs/explanation/backports-loading.md)). After the
link the translator moves part of those binds back, in `bind_system_classes` of `tools/translate.lua`, with `rebind` of
[`toolchain/modules/revenant/apple/macho.lua`](https://github.com/revenant-ios/revenant/blob/main/toolchain/modules/revenant/apple/macho.lua): a class symbol (`_OBJC_CLASS_$_X` and `_OBJC_METACLASS_$_X`) that the library imports from a Backports library is
rebound to the system library the SDK links it from, unless one of these holds, in this order:

| Kept on the Backports because | Why |
|---|---|
| the class is not in `classes_armv7.json` of the iOS 6.0 cache (the deployment floor, `e.dyld`) | the system has no such class; the proxy registers one (`+load`) |
| `XL_PROXY_CLASSES=1` | keeps every class on the Backports (no test checks it) |
| the class is in [`frameworks/Backports/tools/shadowed-classes.txt`](https://github.com/revenant-ios/revenant/blob/main/frameworks/Backports/tools/shadowed-classes.txt) (`XL_SHADOWED_CLASSES` names another list) | the system class lacks members the proxy has, and the proxy is the one that has them |
| a Backports library exports `___revenant_override_OBJC_CLASS_$_X` | the same marker `revenant.rebind` reads: the library says it replaces the system symbol |
| the iOS 6.0 cache does not export the symbol from the library the SDK links it from (`OS_dispatch_queue`, `OS_dispatch_source` from `libSystem.B.dylib`) | a strong bind to a library that does not export it fails when dyld loads the image |
| the SDK links no system library for the symbol | nothing to rebind to |

The system library is found by linking a probe object with a reference to each class symbol, against the frameworks of the real link and without the
Backports, and reading which library each symbol is imported from. A library that the `-dead_strip_dylibs` link dropped gets its load command from
`rebind`. The load commands of the Backports libraries stay, because [`frameworks/Backports/src/attach.c`](https://github.com/revenant-ios/revenant/blob/main/frameworks/Backports/src/attach.c) runs when such a library loads, and adds to the system class what the
proxy has and the system class lacks, and reparents a proxy that has no instance variables under the system class. A caller bound to the system class
therefore gets the same members, and a guest class whose superclass is `NSMutableDictionary` inherits from the system class, not from a proxy.

`system-classes.txt` lists the rebound symbols (`symbol`, the Backports library it left, the install name it moved to) and `proxy-classes.txt` those that
stay (`symbol`, library, reason).

The reason for the rule is that a guest class whose superclass is a system class must bind to that system class. The Objective-C categories of the guest
images are checked against the same rule: a category on a class that a Backports library exports is answered by that library's proxy.

## The output: two dylibs

| Part | Where | Holds |
|---|---|---|
| host `__TEXT`, `__DATA`, `__LINKEDIT` of `<name>.dylib` | wherever dyld puts the dylib (linked at address 0 and slid) | lifted code, runtime, the table of slots |
| `__XGUEST,__image` | a section in the file, read-only, aligned to 16 KiB; dyld maps it and nobody reads it there | the guest image: the guest's segments as bytes, to be mapped at the addresses the guest was linked at |

There are no guest segments in the link (`__X<n>TEXT` and `__X<n>DATA` do not exist), and no window under `XL_BASE`: the host part does not depend on
where the guest is. Exports are `_xl_library_class`, `_xl_library_diagnostics`, `_xl_library_init` and one `_xl_objc_category_<n>` for each Objective-C
category of the guest (the registry refers to them); the check fails on anything else.

The second, `<name>-classes.dylib`, is the registry: `__DATA,__objc_classlist` (the guest's classes, by guest address), `__objc_protolist` (its protocols),
`__objc_catlist` (the categories, which are the first dylib's `xl_objc_category_<n>` structures, bound by dyld) and `__objc_imageinfo`; no code, no exports,
and a dependency on the first dylib by its install name. The first dylib has none of these lists.

## Choosing `XL_BASE`

The guest range `[XL_BASE, XL_BASE + guest size)` is the only part of the library at a fixed address, and where it is decides when it can still be taken.

**Under the main stack**, for a library that is loaded when it is first used (a host that calls only `xl_load`):

```
XL_BASE + guest size  <=  0x2fc00000
```

`0x2fc00000` is `XL_GUEST_CEILING` (`xl_guest_image.h`). The base is as high as the
guest's size, and what it may grow by, allow. `xlate` refuses a library whose guest range ends above the ceiling. This is the range the process reaches last, so it is free at whatever moment the
library is needed, for as long as the process has the address space for the library at all: the guest range and a hole of the host part's size. When it has not, `xl_load` answers
`XL_LOAD_RANGE_BUSY` with the holder or with the size it found no hole for, holds nothing, and can be called again. The reCAPTCHA SDK is translated with `XL_BASE=0x2e000000`
(`tools/recaptcha_build.lua`).

**Between the images and the heap**, only for a host that reserves in a constructor and accepts the cost:

```
frontier + 64 MiB  <=  XL_BASE  and  XL_BASE + guest size  <=  0x1c500000 - 16 MiB
```

where `frontier` is the highest end of an image of the host app. Such a range is free only at launch, so `xl_reserve` has to run in a constructor, and from then on the guest range and the room for the host part
are held whether the library is loaded or not. `xl_release` gives them back, but a later `xl_reserve` or `xl_load` finds the range taken.

The default `0x10000000` is in the middle of the images of a large host app and is for a small host, such as the one of the check. Whatever the base, a host whose images, heap or stack hold the range gets
`XL_LOAD_RANGE_BUSY` with the name of the holder, never a crash. The check (`tests/library/host.m`) runs both ways: with `xl_reserve` before it grows its heap, and with `xl_load` alone after it.

## A host that has its own Swift runtime

A host app with a Swift runtime and Swift code of its own has classes of the same names as the guest runtime (`__SwiftValue`, the array and
string storage classes). Without a namespace the Objective-C runtime reports "Class X is implemented in both …" for every such pair and keeps one of the two classes.

`XL_NAMESPACE` (default `XLG.`) registers the guest runtime and the overlays under the prefix, so the host keeps its names and a clash is the exception:

- the translator writes `XLG.<name>` into the class of every guest image but the first, and three tables into the generated code: `xl_namespace_prefix`, `xl_namespaced_classes` (the namespaced
  Swift classes by guest address), `xl_namespace_modules` (the modules whose classes the runtime may make later);
- `xl_build_shadow` registers the shadow of a moved Swift class under the prefix when the class is in the first table or its mangled name is in a namespaced module; a class that still clashes is
  registered under `<name>@<guest address>`;
- `objc_getClass`, `objc_lookUpClass` and `class_getName` are manual bridges: a name is looked up under the prefix first, a name of a namespaced module only there, and the name the guest gets back has
  no prefix. With no prefix they pass the call through.

Not covered: protocols are not namespaced (`xl_protocol` looks them up by the guest's name); `NSClassFromString` is a manual bridge with the lookup of `objc_lookUpClass` (prefix first); `NSStringFromClass` has no bridge. The secondary
guest images of an SDK are namespaced like the runtime, so a host reaches by name only the classes of the first image.

## Dead-strip and lazy loading

Not built: a strip of the lifted code by reachability, and lazy lifting of a function at its first call.

- The lifted code of the Swift variant is almost all of the lifted `libswiftCore`: `xlate` lifts every function in `LC_FUNCTION_STARTS`.

## Not done

- Three bridged answers are fixed on purpose: `CGImageGetUTType` (iOS 9) answers NULL for every image, because iOS 6 keeps no record of an image's source (the limit is in
  `docs/explanation/backports-gaps.md`); `CGImageSourceRemoveCacheAtIndex` (iOS 7) frees nothing and logs one line; and `NSGetUncaughtExceptionHandler`
  answers NULL to the guest whatever the host has installed.
- The guest `libswiftCore` is not shared between two libraries.
- A library has not been run as a whole with the reCAPTCHA SDK's own host; the fixture stands for it.
- The host's UI and its own use of the library are not run: the fixture host is a console tool.
- The `XL_NAMESPACE=none` control, the Swift host with a Foundation overlay, and a category written in Swift are not run on the device.
