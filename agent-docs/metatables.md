# Metatables, methods and @SelfArgument

Metatables are tracked from the code alone: `setmetatable(t, META)` sets `META` as the metatable of `t` and indexing falls back to `META.__index`. `type META.@SelfArgument = {...}` is an optional helper that says what the tables given to `setmetatable(_, META)` look like, so that `self` in the methods of `META` has a type.

## What `self` is

`self` is decided twice: once when `function META:m()` is defined (the input signature, used when the method is never called and for hovers), and again for every call that analyzes the body.

At definition (`analyze_arguments` in `nattlua/analyzer/expressions/function.lua`):

| `META` | `self` |
|--------|--------|
| has a contract (`local META: T = ...`) | `META` itself |
| has `@SelfArgument` | `META.@SelfArgument` |
| neither | `any \| META` |

Only `a:b` definitions get this. `function META.m(self)` is a normal parameter, untyped unless written `self: META.@SelfArgument`.

At a call (`nattlua/analyzer/operators/function_call_body.lua`), whether the receiver is checked depends on whether the method has an explicit input signature: a typed parameter, or no parameters and a return type (`SetExplicitInputSignature` in `function.lua`).

- Not explicit (`function META:m()` or untyped parameters): the body is analyzed for each call with the receiver as it is. `@SelfArgument` is not checked and writes to `self` land on the receiver as they are.
- Explicit: the receiver is checked against the signature's `self`, so against `@SelfArgument`. The body is analyzed once for all calls, so it sees the receiver through that contract, whatever more is known of it where it is called, and when the call ends the keys it wrote are widened to the contract on the receiver (`push_receiver_contract` / `pop_receiver_contracts`). Keys it did not write keep what was known of them; this is not the after-call widening of table arguments.
- A method that is never called is analyzed once at the end with its input signature, so `self` is the definition-time type. Without `@SelfArgument` that is `any | META`: reading a key that only instances have warns that `META` has no such key.

## The typesystem `self`

Inside a called method there is also a typesystem `self`: the receiver's `@SelfArgument`, or its metatable's. It is what `--[[#type self.@SelfArgument[name] = T]]` blocks and `print<|self|>` see. `typeof self` is the runtime receiver. So that `self.@SelfArgument` works on it, a `@SelfArgument` with none of its own is made its own `@SelfArgument`.

## @SelfArgument and @MetaTable

- `SetSelfArgument` (`nattlua/types/table.lua`) sets the metatable of the self argument to the class, so `@MetaTable = META` inside it is redundant. Through that metatable `self:other_method()` and `self.class_field` resolve.
- It is the same object everywhere: `type B.@SelfArgument = A.@SelfArgument` moves its metatable to `B`, so `self` in `A`'s methods then indexes `B`. Derive with `&`, which copies: `type B.@SelfArgument = A.@SelfArgument & {extra = number}`, with `B`'s own metatable falling back to `A` (`setmetatable(B, {__index = A})`).
- Fields can be added from anywhere, which is how getter/setter generators work: `type META.@SelfArgument[name] = T`.
- `setmetatable` does not look at `@SelfArgument`: `setmetatable({}, META)` is not checked against it and the result is the table as written, with `META` as its metatable. To check a constructor, annotate the table: `local self: META.@SelfArgument = {...}`.

## Instances and inheritance

A table type with a metatable is a class: a table fits it only if looking keys up on the table reaches that metatable (`shared.HasMetaTableOf`, used by `IsSubsetOf` and `FollowsContract`). The lookup follows `__index` tables and the `__index` of a metatable's metatable, as Lua does, so the instance of `setmetatable(SUB, {__index = BASE})` is also an instance of `BASE`. Methods live on the metatable and are not compared, so an override with other parameters does not stop a subclass from fitting. A table without a metatable (a constructor's `self` before `setmetatable`) and a lookup that goes through an `__index` function are not told apart and fall back to comparing fields. Inheritance needs no annotation beyond the `setmetatable` of the code; `examples/projects/gmod` models its classes as instance types `IX` with metatable `MetaTables.X` in the same way.

## Casting to a class type

At runtime `x as T` with a table type is a new value of `T`, whatever `x` is, so writing to it (or calling a method that writes to `self`) does not change `T`. Only `{} as T` makes the table literal itself have `T` as its contract.

## How the sources use it

- `nattlua/other/class.lua` `CreateTemplate` makes a class. `META:GetSet(name, default)` and `META:IsSet` add a field to `META.@SelfArgument` and define `Set`/`Get`/`Is` functions with an explicit `self: META.@SelfArgument` parameter, so they are typed as normal parameters rather than through `a:b` rules.
- `nattlua/types/base.lua` returns a function that makes a fresh class with the base fields and methods. Each kind calls it (`require("nattlua.types.base")()`), so every kind has its own `META` and `@SelfArgument` that it then extends (`local type TTable = META.@SelfArgument`, `type TTable.Type = "table"`). The base methods are on the kind's `META` and their `self` is the kind's `@SelfArgument`, because the factory is analyzed per call.
- A value of some kind is `TypeObject`, the union of the kinds (`nattlua/types/kinds.lua`, re-exported by `nattlua/types/object.lua`). Code tells them apart by `.Type`. Inside the kind files `TBaseType`/`TypeObject` are still `any`, as they can't import kinds.lua.

## Methods called on the class itself

A method like `META:GetSet(name, default)` that is called on `META` while the class is built gets `META` as its runtime receiver, while its definition-time `self` is `@SelfArgument`. This works because its parameters are untyped, so it is not explicit and the receiver is not checked against `@SelfArgument`. Typing its parameters makes `META` itself be checked against `@SelfArgument`, which fails once that has a field `META` does not.
