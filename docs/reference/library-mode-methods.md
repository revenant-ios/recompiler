# Library mode: the types of a method

How the translator types a method, a block and a floating-point value that cross between the host and the guest.
Part of [library mode](library-mode.md).

## The integer width of a method the SDK does not declare

The guest's methods reach the armv7 host through stubs (`xl_imp_<n>`) that the host runtime registers in its Objective-C tables, so that a message sent by host
code runs guest code. A stub has the host's calling convention, so it needs the host's type of each parameter. For a method that an SDK header declares, the
types are the header's (`NSInteger` is `int` on armv7). For a method that no header declares, the translator has only the guest's type encoding, and the
arm64 encoding does not tell `Int`, `NSInteger` and `long` (all `q`, and `Q` unsigned) from `Int64` and `long long` (also `q`): the armv7 callers pass the
first group in one register and the second in two (low word in `r3`, high word at `[sp]`, no alignment to an even register on iOS).

The rule of `xlgen` (`HostScalar`) for a method with no SDK declaration takes the host type from the class that carries it:

- a category on a system class (any class the guest imports, `NSObject` included), a class that has a system class other than `NSObject` among its ancestors,
  and a Swift class (its name begins with `_Tt`) can be called by host code with the host's headers or the host's Swift. A top-level `q` is the host's `long`,
  `Q` the `unsigned long`, and `^q` and `^Q` a pointer to one. The report line says so: `host IMP from guest type encoding Q24@0:8q16 (q/Q as 32-bit long: category
  on system class NSObject) as L12@0:4l8`.
- any other class (an Objective-C class of the guest that derives from `NSObject` alone) is reached by host code only through methods that an SDK header declares,
  so the guest's own 64-bit type stays: `q24@0:8q16` becomes `q16@0:4q8`.

The limit: a method in the first group that takes a real `Int64`, `UInt64` or `long long` and that no header declares would be read as one word. The encoding cannot
tell them apart; the Swift symbol of the `@objc` thunk can. The methods of the first group in the SDK image and its overlays are read from the mangled name of the
thunk (`nm`, `xcrun swift-demangle`; the name of the `@objc` thunk ends in `To`). Those of the guest's Swift
runtime and Foundation overlay, which every Swift image brings, are:

| method | class that carries it | parameter or result | Swift type |
| --- | --- | --- | --- |
| `newTaggedNSStringWithASCIIBytes_:length_:` | category on `NSObject` (`createTaggedString(bytes:count:)`) | `count` | `Int` |
| `initWithBytes:length:` | `__NSSwiftData`, a subclass of `NSData` | `length` | `Int` |
| `insertObjects:count:atIndex:` | `_SwiftNSMutableArray` | `count`, `at` | `Int`, `Int` |
| `initWithObjects:forKeys:count:` | `__EmptyDictionarySingleton` and the generic Swift dictionary storage | `count` | `Int` |
| `getCString:maxLength:encoding:` | `__StringStorage`, `__SharedStringStorage` | `maxLength`, `encoding` | `Int`, `UInt` |
| `_fastUTF8StringContents:utf8Length:` | `__StringStorage`, `__SharedStringStorage` | `utf8Length` | `UnsafeMutablePointer<UInt>` |
| `retainCount` (class and instance), `_cfTypeID` | `_SwiftObject` | result | `NSUInteger`, `CFTypeID` |

None of them takes an `Int64` or `UInt64`. The methods of an SDK's own classes are not listed, because this repository does not hold the SDK. An image has to be
checked the same way: translate it, take the lines of `report.txt` that say
`q/Q as 32-bit long`, find the guest address of each stub's `imp` in the manifest, and read the symbol of the thunk.

A guest block that the host calls (a completion handler, `enumerateObjectsUsingBlock:`) and a guest method that the host calls through the word trampoline
of a Swift class have the same ambiguity, and the same answer: a `q` is a host `NSInteger` of one word, a `Q` an `NSUInteger`. The word the host passes is
widened to the guest's register by its sign: `-5` is `-5`, the host's `NSNotFound` (`0x7fffffff`) is the arm64 `NSNotFound` (`INT64_MAX`), `INT_MIN` is
`INT64_MIN`; a `Q` is zero-extended and the host's `UINT_MAX` is `UINT64_MAX`. A `q` result of the guest comes back as its low word, with `INT64_MAX` and
`INT64_MIN` mapped to the host's `INT_MAX` and `INT_MIN`, and `UINT64_MAX` to `UINT_MAX`. A block whose signature has an `i`, `s`, `c` or `B` is unchanged.

### A block that the host passes to a guest method that no header declares

The host reaches a guest Swift class's `@objc` method through a host IMP. For a method that an SDK header declares, `xlgen` types every parameter, a block
included. For a method that no header declares, the guest's encoding is `v32@0:8@16@?24`, which does not say what the block takes. The host block does: a
block that clang or the Swift compiler makes carries its signature in its descriptor (`BLOCK_HAS_SIGNATURE`). So the runtime makes, for such a method, a guest
block that holds the host block (a guest `Block_copy` of it works, the host block is released when the guest block is), whose invoke function is one generic
function that `xlgen` emits in every translation (`xl_hblock_generic_invoke` and `xl_hblock_generic_descriptor`, which `xlgen` emits and `src/runtime/swift_classes.m` defines). When the guest calls the block,
the runtime reads the host block's signature, converts each of up to four arguments by its kind (an object through `xl_object_in`, a pointer, an integer of one
word: a `q`/`Q` in a host block is a real 64-bit value and is refused) and widens the result. A method with a structure parameter, a block result, or more than
four words of arguments after `self` and `_cmd` stops with a message that names its selector and encoding when the host calls it. A `float` or a `double`
among the arguments or as the result is marshalled ([floating-point values](#floating-point-arguments-and-results)). A host block that the guest calls with a
`float` or a `double` is not supported: the block's signature is read with the kinds of one word and `f`/`d` stop the program with `the bridge cannot marshal`.

### Floating-point arguments and results

The arm64 guest passes a `float` or a `double` in `v0` to `v7`, counting them apart from the integer arguments in `x0` to `x7`. The armv7 iOS host passes both in
the integer registers `r0` to `r3` and then on the stack, a `float` in one 4-byte word and a `double` in two (low word first), and returns a `float` in `r0` and a
`double` in `r0` and `r1`. The armv7 iOS ABI does not align a 64-bit value to an even register: a `double` after a one-word argument starts in the very next register.
Three places turn one convention into the other:

- `xl_dynamic_send`, a guest message to a host method without a generated bridge. The send takes each argument from the next integer register or the next vector
  register by its type, so `f` and `d` read the low 32 or 64 bits of `v<n>`, the result `f` or `d` is written to `v0`, and a method that does not fit in the registers
  (more than eight integers, eight vectors or twelve host words) stops with `stack-passed arguments`.
- The wrapper of a guest block that the host calls (`xl_block_tf`). It splits the host's words by the kinds of the block's signature into `x1`.. and `v0`.. of the
  guest call, and returns `v0` for a `float` or `double` result. A block of up to eight arguments is wrapped.
- The IMPs for a guest method that the host calls (`xl_guest_method_imp`, and `xl_block_method_imp` for a method with a block): `f` and `d` arguments are split the same way.

`xl_invoke_typed` (in `objc_bridge.m`) builds the guest registers from host words and kinds, and `xl_invoke_registers` (in `runtime.c`) saves and restores `x0`..`x7`
and `v0`..`v7`, calls the guest function and reads `x0` and `v0`.

The check `tests/library` runs the shape on the device: the fixture class `RCFFloat` adds methods with `class_addMethod` and a block (encodings such as
`f@:fd`, `d@:ifd`, `v@:f`, `d@:`, `f@:ffff`, `@@:@f`), the guest sends them and the host sends them as the armv7 compiler passes them.

Not covered: a structure by value (`CGPoint`, `CGRect`, `NSRange`) as an argument or result of a message without a bridge (the encoding is refused, `argument type`),
a `long double` (the encoding `D` is refused), a vector type, a guest `q`/`Q` in a block that the host calls (taken as one host word), and a `float` or `double`
parameter of a host block that the guest calls.
