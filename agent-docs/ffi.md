# ffi, cdata and ctypes

The ffi model is in `nattlua/definitions/lua/ffi.nlua` (the typed `ffi` library) and `nattlua/definitions/lua/ffi/` (the C declaration parser `main.lua`, the analyzer side `analyzer.lua`). `test/tests/nattlua/analyzer/complex/ljsocket.nlua`, a typed port of a production socket library, is the stress test for it.

## Decided

- The core should match LuaJIT exactly. Extras may add diagnostics but should not change an inferred type.
- NULL is a flag on the cdata (`NullPointer`), not `| nil`. A NULL pointer is truthy; only `== nil` sees it, and that branch marks it NULL.
- cdata fields keep literals like table fields do (`1337` collapses to `number` when it meets a `number`).
- Writes to cdata are mutations tracked per scope, like table writes. Initializers are written at creation.
- Passing cdata to a C function through a non-const pointer resets it to its declared field types after the call (`SetAfterCall`), and so do `ffi.copy` / `ffi.fill` for the destination (`reset_cdata`).
- `ffi.metatype` gives the struct (the `T` of its cdata) a metatable, kept by `T` in `main.lua`. Its cdata and pointers to it read keys that are not fields through `__index` (a table or a function) and call its operator metamethods. A typedef is one struct, every anonymous `struct {...}` declaration is another, like in LuaJIT.
- The integer types that are as wide on every platform (`int8_t` .. `uint32_t`, `signed char`, `unsigned char`) are ranges. A write converts to them like LuaJIT (a literal is cut to an integer and wraps, anything else is the range), and an argument of such a type takes any number. `char`, `int`, `long`, `size_t` stay `number`.
- What C gives back (a field, an element, a return of a function or a function pointer) is a Lua number or boolean, a cdata for what is not, and nothing for `void`.
- A maybe-nil value written to a field drops the nil; only a certain nil is an error. A maybe-NULL dereference would be a diagnostic in a strict mode, which does not exist yet.

## Undecided: ask before changing

- What `cdata` means. It is `TCData<|any|>` ("an instance of an unknown ctype") but is used for pointers, boxes and structs alike; `ffi.new<|ctype|>` is the precise form.
- Ctypes and instances share the name: `type(ctype)` is `"cdata"`.
- Platform widths (`size_t`, `long`). Exact unions only make sense once `jit.arch` / `jit.os` checks narrow, which they do not yet.
- What indexing an unknown `cdata` with a number gives (now `cdata<any>`; in LuaJIT it is a number, boolean, cdata or an error depending on the element type).

Known differences from LuaJIT are listed in `tmp/BUGS.md`. Do not fix one of them in isolation when it touches the undecided points above.
