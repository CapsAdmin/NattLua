# ffi, cdata and ctypes

The ffi model is in `nattlua/definitions/lua/ffi.nlua` (the typed `ffi` library) and `nattlua/definitions/lua/ffi/` (`main.lua` drives it, the analyzer side is `analyzer.lua`). `test/tests/nattlua/analyzer/complex/ljsocket.nlua`, a typed port of a production socket library, is the stress test for it.

## The C declaration parser

- `parser.lua` is recursive descent along LuaJIT's grammar (`lj_cparse.c`), on the Lua lexer and base parser. It stops at the first error. Constant expressions have their own precedence climbing parser with C's operators (`^` is xor, `&` binds less than `==`), casts, `sizeof`, `.` and `->`; they are not Lua expressions.
- It reads what LuaJIT reads that C does not: references (`&`, `&&` is one), `#pragma pack`, line directives, function bodies (skipped), empty `;`, static consts in structs, attributes with what they say (`aligned`, `packed`, `vector_size`, `mode`) parsed into `attribute_values`. Any other `#` is an error, there is no preprocessor.
- Declarators nest the way C reads them: the name is the innermost node, each node around it (pointer, reference, array, function, parentheses) says what the name is made of. `ast_walker.lua` folds them from the outside in, so no parent pointers are needed; it also rejects types C can't make (a function returning an array).
- A typedef name is a type only if no type word came before it (`int foo_t` declares `foo_t`). The one ambiguity is `(` in a declarator without a name, `int (T)` is a function if `T` is a type, so the parser is given the typedef names declared so far.
- `ast_walker.lua` evaluates enum values, static consts, array sizes, bitfield widths and attribute arguments like `lj_cparse.c` does: 32 bit values whose type is int32, uint32 or other (only int32 is signed, the larger one wins), `sizeof` with LuaJIT's struct layout, and what was declared before. That is kept in a state (`NewState`) that lives as long as the declarations: `main.lua` resets it with them. `sizeof(long)` and pointers take the sizes of the LuaJIT that runs the analyzer.
- `$` is a type, an array size or a name, filled in by the arguments in the order they are written. `ast_walker.BaseTypeName` works out the base type from all the specifier words (`char unsigned` is `unsigned char`).
- `test/tests/nattlua/c_declarations/parsing.lua` checks round trips, the folded types, the evaluated constants and the errors against what LuaJIT accepts. `cdef.nlua` checks the types the analyzer makes of them.

## Decided

- The core should match LuaJIT exactly. Extras may add diagnostics but should not change an inferred type.
- NULL is a flag on the cdata (`NullPointer`), not `| nil`. A NULL pointer is truthy; only `== nil` sees it, and that branch marks it NULL.
- cdata fields keep literals like table fields do (`1337` collapses to `number` when it meets a `number`).
- Writes to cdata are mutations tracked per scope, like table writes. Initializers are written at creation.
- Passing cdata to a C function through a non-const pointer resets it to its declared field types after the call (`SetAfterCall`), and so do `ffi.copy` / `ffi.fill` for the destination (`reset_cdata`).
- `ffi.metatype` gives the struct (the `T` of its cdata) a metatable, kept by `T` in `main.lua`. Its cdata and pointers to it read keys that are not fields through `__index` (a table or a function) and call its operator metamethods. A typedef is one struct, every anonymous `struct {...}` declaration is another, like in LuaJIT.
- A cdata of a struct, or of a pointer to one, is a subset of a table with fields it has, the ones of `ffi.metatype`'s `__index` table too (`shared.FindInCData`). The fields are in its `T`, not in the cdata, so anything that compares or copies tables has to go through that and keep `TypeOverride`.
- The integer types that are as wide on every platform (`int8_t` .. `uint32_t`, `signed char`, `unsigned char`) are ranges when read. A write converts to them like LuaJIT (a literal is cut to an integer and wraps, anything else is the range). `char`, `int` and `short` stay `number`.
- `42LL`, `42ULL`, `int64_t` / `uint64_t`, and `long`, `size_t`, `ssize_t`, `intptr_t`, `ptrdiff_t` when they are 64 bit in the LuaJIT that runs the analyzer, are integers (`nattlua/types/integer.lua`, Type `"integer"`): cdata and never numbers, with exact bounds that are cdata. Literal arithmetic runs on real cdata, so it is what LuaJIT gives. A field, element or return of such a type is an integer, and what is written to it is converted (`integer.ConvertTo`).
- A box (`ffi.new`, `ffi.cast`, a ctype call) of an integer type is an integer of that CType even when it is narrower than 64 bits: `ffi.new("uint8_t", 300)` is `uint8_t(44)`. Arithmetic and comparisons of any box, a box of a double or an `int` too, are those of an int64 of the truncated value, and a narrow box is a subset of `int64_t`.
- A number argument of a C function takes a number, an integer or a box.
- An integer is a table key by identity, as in LuaJIT (`TInteger.Identity`): a literal in runtime code is the object of its node, an operation or a box is a new object each time, a variable keeps its object. Writing one as a key is a warning.
- What C gives back (a field, an element, a return of a function or a function pointer) is a Lua number or boolean, a cdata for what is not, and nothing for `void`.
- A maybe-nil value written to a field drops the nil; only a certain nil is an error. A maybe-NULL dereference would be a diagnostic in a strict mode, which does not exist yet.

## Undecided: ask before changing

- What `cdata` means. It is `TCData<|any|>` ("an instance of an unknown ctype") but is used for pointers, boxes and structs alike; `ffi.new<|ctype|>` is the precise form.
- Ctypes and instances share the name: `type(ctype)` is `"cdata"`.
- Platform widths (`size_t`, `long`). Exact unions only make sense once `jit.arch` / `jit.os` checks narrow, which they do not yet.
- What indexing an unknown `cdata` with a number gives (now `cdata<any>`; in LuaJIT it is a number, boolean, cdata or an error depending on the element type).

Known differences from LuaJIT are listed in `tmp/BUGS.md`. Do not fix one of them in isolation when it touches the undecided points above.
