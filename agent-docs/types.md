# Type syntax

Types are written natively in `.nlua` files and in `--[[# ]]` comments in `.lua` files.

## Declarations

- `local type X = ...` is scoped to the block, `type X = ...` is global from that point on.
- `type X.field = ...` adds or changes a field of an existing type.
- `type X.@Name = "Name"` sets the name shown by tooling.

## Types

- Primitives: `number`, `string`, `boolean`, `nil`, `any`; literals: `"hello"`, `42`, `true`
- Unions `number | string | nil`, ranges `1 .. 100`, `1 .. inf`, `-inf .. inf`, Lua pattern strings `$"FOO_.-"`
- Functions: `function=(a: number, ...any)>(boolean, string)`; a union of function types is a set of overloads: a call takes the first one whose parameters the arguments fit (analyzer functions included), an argument that is a union is split into its members when no overload takes it whole, and the set fits a function type when one of its overloads does
- Tables: `{foo = number}`, `{[string] = number}`, lists `{[1 .. inf] = string | nil}`; `self` inside a table type is the table itself (`{value = number, children = self}`)
- Generic types are type functions: `local function List<|T: any|> return {[1 .. inf] = T | nil} end`, used as `List<|number|>`. One that calls itself with the same arguments (`Tree<|T|>` inside `Tree`) gets what that call returns
- `local type T = deferred` declares `T` before what it is (also `type a.T`); `type T = ...` later says what it is, also to what was made with it before
- `T ~ nil` removes from a union, `x as T` asserts, `keysof<|T|>` is the union of a table type's keys
- `ref` on a parameter keeps the argument's exact type instead of widening it
- A parameter without a type is `ref any`: each call gives it what it is called with, and the calls do not change the signature. A contract the function is given to (a typed callback parameter or field) types it instead. It is warned about, as typing parameters is where typing code starts, except `_`; the analyzer config `warn_untyped_arguments = false` turns that off

## Methods and self

```lua
local meta = {}
meta.__index = meta
type meta.@SelfArgument = {
    fd = number,
    @MetaTable = meta,
}
-- self in function meta:close() is @SelfArgument
```

When `self` is checked against it and what it is otherwise: [metatables.md](metatables.md).

## Comment syntax in .lua files

```lua
--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]
local function foo(x--[[#: number]], y--[[#: string | nil]])--[[#: boolean]]
local list = {}--[[# as List<|Node|>]]
```

## Typing a project

When the analyzer cannot converge or reports noise on untyped code, add the fewest annotations that let it infer the rest:

- Annotate function arguments; the body and return types are inferred from them. Annotating locals with a literal initializer is useless.
- `luajit nattlua.lua infer <files> [--write] [--reasons]` suggests types for untyped parameters from how the body uses them (operators, indexing, what they are given to, `type()` checks, nil checks and defaults), and from what the calls give them where the body says nothing (`nattlua/analyzer/parameter_inference.lua`). It is a guess: run `check` after `--write`, the errors it gives are where the guess or the code is wrong.
- Annotate variables only when the analyzer cannot narrow them from use.
- Types shared between files go in `.nlua` files loaded with `--[[#local type X = import("./x.nlua")]]`.
- ffi types are built from `ffi.cdef`, `ffi.typeof` and friends; they need no extra annotations.
- A function or method whose body is a single `return` of a condition narrows what it is given as that condition does (`if x:IsLiteral() then x:GetData()` sees the field narrowed when `IsLiteral` is `return self.Data ~= false`), and a call that gives back what it is given (`attest.equal(x, T)`) is that argument. Any other function narrows nothing, and a second `obj:GetMetaTable()` is not the first one. Check the value itself (`local data = x:GetData() if data then`), keep the result in a local, or write a helper that returns the narrowed value or `false` (`local num = as_numeric(x)`).
- `x is T` is a boolean that says `x` is a `T` when it is true (a type guard). As a return type, `function(x: A | B): x is A`, a call narrows its argument; as a cast of a condition, `(s.kind == "circle") as s is Circle`, the condition narrows `s` to a type with more than it was declared with. When it is false a union drops its members that are a `T`. A value whose literal fields say that it can never be a `T` stays what it is. A guard can be a method, `function META:IsA(): self is A`.
- A function that returns a value or `false` and why is typed `(T, nil) | (false, Reason)`, so that `if not ok then use(err)` knows `err` is there. Two separate types (`T | false, Reason | nil`) say nothing of each other.

## Semantics that are easy to get wrong

- `{[number] = T}` says every key has a `T`: indexing it gives `T`, and an empty table is not one. A list that can be empty is `List<|T|>` (`{[1 .. inf] = T | nil}`).
- A table returned from a function that declares its return type has that type as its contract, like `local x: T = ...`: writes to it are checked against it.
- An assignment to a variable is checked against what the variable is declared as (`local x: T`, a typed parameter), not against the class of the value it held before; a variable without a type can be given anything.

## Parser nodes

Each kind of node is typed by its constructor in `all_nodes` in `nattlua/parser/node.lua`: every field is in the constructor's table with the type of what the parser sets it to (`left = false--[[# as Node]]`, `["then"] = false--[[# as false | Token]]` for a token that is not always there). `Nodes[kind]` is derived from them, `StartNode(kind)` returns it, so a write the kind does not declare is an error; a new field or token is added to the constructor. `Node` is the union of the kinds, `Nodes[NodeKind]`: code that handles a node of any kind narrows it by `node.Type` to read the fields of one kind.
