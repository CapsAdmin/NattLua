# Language and environments

- Values are literal by default: `local x = 1` is exactly `1`, not `number`. Uncertain control flow produces unions (`1 | 2`), and the analyzer explores every path.
- `.nlua` files may use the full syntax. `.lua` files are plain Lua, with types in `--[[# ]]` comments.

## Runtime and typesystem

Every statement and expression is analyzed in one of two environments, `runtime` or `typesystem` (`current_environment.IsRuntime(analyzer)` / `IsTypesystem`, switched with `PushAnalyzerEnvironment` / `PopAnalyzerEnvironment`).

| Construct | Environment |
|-----------|-------------|
| Normal code | runtime |
| `type X = ...` | typesystem, global type |
| `local type X = ...` | typesystem, scoped like `local` |
| Type function bodies (`<\| ... \|>`) | typesystem, analyzed |
| `analyzer function` bodies | raw Lua with access to the analyzer, not analyzed |
| Type expressions on nodes (`x: T`, `as T`) | typesystem |

- Runtime lookups fall back to the typesystem when a name is not found at runtime (`nattlua/analyzer/base/variables.lua`). The typesystem reads runtime values with `typeof x`.
- The operator sets differ, see `nattlua/syntax/runtime.lua` and `nattlua/syntax/typesystem.lua`. Typesystem only: `|` union, `~` exclusion, `&` intersection, `..` ranges, `typeof`, `$"pattern"`, `extends`, `subsetof`, `supersetof`, `unique`, `ref`, `literal`. Runtime only: `||`, `&&`, `??`, `!=`, compound assignment, short function syntax.
- Type function arguments keep their exact identity (passed by reference). Use `ref` for that in runtime functions.

## Contracts and arguments

- A declared type is a contract. A value assigned to a local or a field with a contract is checked against it and widened to it: after `local x: number = 10; x = 5` (or `t.a = 5` on `t: {a = number}`), the value is `number`, not `5`. It stays literal only where the contract is literal (`"a" | "b"`). Narrowing from conditions still applies.
- `local b: T = a` (and `b = a` for a `b` declared with a contract) is a lens: `b` is the table that `a` is, seen through `T`. Reads through `b` are widened to `T`, writes through `b` are checked against `T` and land on the table as they are, so `a` sees them. A new table (`local b: T = {...}`) gets `T` as its own contract.
- Table arguments are copies: inside `function f(t: T)`, `t` is a new value of `T` with `T` as its contract. Reads give what `T` says (`string`, not the caller's `"x"`), keys `T` does not have are errors even when the caller's table has them, and what `f` writes to it does not reach the caller. A return type `: t` names that copy, so it is `T`; only `ref` gives the caller back what it passed.
- A call made in the typesystem, like `print<|f(x)|>` or `attest.equal<|f(x), ...|>`, passes its arguments as they are, without the copy. To see what a body makes of its parameters, call it in runtime code. `print<|t|>` of a table shows what is stored in it, which reads (the widening after a call) can differ from: check with `attest.equal(t.a, ...)`.
- A function does not promise to leave what it is given alone, so after any call `f(t)` to a parameter with a table type that is not `ref`, every field of `t` that `T` covers is what the caller's contract (or else `T`) allows: `t.a = 1; f(t)` makes `t.a` `nil | number` for `T = {a = nil | number}`, whether `f` writes or not. Fields `T` does not have keep what was known of them.
- `t: ref T` passes the table itself: the function is analyzed for each call, its writes reach the caller and nothing is widened. `ref` works in function types too (`function=(ref T)>()`).
- Not widened: the table a method is called on (`a:b()`, except for the keys a typed method writes, see [metatables.md](metatables.md)), the arguments of analyzer functions (they say what they do), and calls the analyzer makes itself (metamethods).
- `{readonly Type = string}` marks a field that is set when the table is made and not written to after: a call never widens it and writing it is an error. Use it for tags that say what kind an object is, or every call that takes the object loses which kind it is.

## Three kinds of functions

| Kind | Syntax | Analyzed | Emitted |
|------|--------|----------|---------|
| Normal | `function foo()` | yes | yes |
| Analyzer | `analyzer function foo()` | no, the body is raw Lua operating on type objects | no |
| Type | `function foo<\|T: any\|>` | yes, in the typesystem | no |

`local function f<|T: Shape|>(x: T): T` (type parameters followed by arguments) is a generic function: a normal function whose body is analyzed for each call. `T` is what the call gives (`f<|Circle|>(c)`), or else what the arguments say where the parameter types have `T` (literals widened unless `T: ref Shape`), and it is checked against `Shape`. One with no body, `function<|T: any|>(x: T): T end`, is the type of a generic function.

## Debugging the analyzer

- `print<|x|>` prints a type during analysis and is stripped from the output. `attest.print(x)` prints what a runtime value is where it is called, narrowing included. A runtime `print(x)` or `io.write` is the program's own and prints nothing while analyzing, unless `attest.print_runtime<|true|>` (in a `.lua` file `--[[#attest.print_runtime<|true|>]]`) turns that on for the rest of the analysis.
- `luajit nattlua.lua probe path:line[:column]` runs the self-check analysis and prints, each time an expression starting there is analyzed, its type, the calls it is analyzed for (`--locals` adds the variables named in it, `--diagnostics` the diagnostics on that line). Use it when a diagnostic of the self-check does not reproduce in a small file: what a function is analyzed with depends on who calls it.
- `§` runs the rest of the line as Lua during analysis, with `analyzer`, `env` and the analyzer modules in scope (see [analyzer.md](analyzer.md)): `§print(env.runtime.x:GetUpvalue())`, `§print(scopes.GetScope(analyzer))`.
- To probe the analyzer or the type objects for one piece of code only, switch a global on around it and guard the temporary output in the analyzer with it: `§_G.TEMP_GLOBAL = true` before and `§_G.TEMP_GLOBAL = nil` after the code (in a `.lua` file `--[[#§_G.TEMP_GLOBAL = true]]`), and `if _G.TEMP_GLOBAL then io.stderr:write(...) end` in the analyzer function. Nothing else prints, so the probe can stay in the source across runs and a whole-project run is not drowned. Remove the guards afterwards. A `§` line can also call the analyzer directly, `§print(analyzer:SomeMethod())`, and a hook that wraps a function from outside (a script in `tmp/`) can read the same global.

## Gotchas

- Every `PushAnalyzerEnvironment` needs a `PopAnalyzerEnvironment`, or the following nodes are analyzed in the wrong environment.
- The emitter strips type functions, analyzer functions and typesystem statements.
- `pairs`/`ipairs` in the typesystem iterate the type table data directly; at runtime they go through the index operators.
- `rawget`/`rawset` in the typesystem call `Get`/`Set` on the table directly.
- Typesystem reads (`print<|t.i|>`) see the raw table data, not the writes or the narrowing of the scope. To see what the runtime sees, use `attest.print(t.i)`.
- `typeof x` of a value that has a contract (a typed local or parameter) is the contract, not what `x` was narrowed or assigned to: after `x = x or 0` on `x: number | nil` it prints `nil | number` while the runtime knows `number`. Check what the runtime knows by using the value, `need_number(x)` or `attest.equal(x, _ as number)`.
- `if false--[[# as true]] then ... end` makes the analyzer run code that never runs (type level code next to runtime code). The one in `nattlua/other/class.lua` (`AddInitializer`) is required; do not add new ones to hide code from the checker.
- `x as T` overrides the type: for a table that exists already, the result is a new value of type `T` and `x` keeps its own type (writes to the result do not reach `x`). `{} as T` is a new table, so it gets `T` as its contract. A cast function keeps its body, analyzed with the types of the cast. To see an existing table through another type and keep it the same table, use `local b: T = a`.
- Unions compared in the typesystem are not literal: `assert<|x == "foo"|>` fails when `x` is `"foo" | "bar"`, use `"foo" subsetof x`.
