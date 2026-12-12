# Analyzer: scopes, mutations and narrowing

The analyzer simulates execution along every path instead of solving constraints:

- A call with union or range arguments is analyzed once per combination of them, up to `max_combinations` (2000, `operators/function_call_analyzer.lua`).
- Recursion is cut after `max_recursion_unrolls` (25, `control_flow.lua`), also when the same function object is called from different sites.
- A whole analysis stops after `max_iterations` (200000) or `max_time_seconds` (20), set in the analyzer config (`nlconfig.lua` raises them for checking the whole project).

Writes to tables and upvalues are not applied to the object directly; they are recorded as mutations on the scope where they happen (`nattlua/analyzer/mutator.lua`, `mutator_helpers.lua`), and a read solves which writes are visible from the reading scope. Narrowing from conditions is kept in the analyzer's `narrowing_store`. Scope state lives in `nattlua/analyzer/base/lexical_scope.lua`.

## Scope relations

- `IsUncertainFromScope` is lexical: is there an uncertain branch between two scopes. Reachability (`control_flow.lua`) needs this.
- `IsFlowUncertainFromScope` / `FlowContains` / `GetNextFlowScope` follow the flow of a call: a write in a called function's body counts at the call site (`CallerScope`, set when a function scope is pushed). Only mutation solving uses the flow variants.
- Scopes of one run of an `if` share `IfExecution`, so branches of the same run exclude each other while the same `if` in another loop iteration does not (`IsSameIfExecution`).
- `AnyNumberOfTimes` marks loop scopes that were analyzed once for any iteration count. `while`/`repeat` get a widened extra pass when the first pass was not one; array lengths seen from outside widen to `n..inf` there.

## Type objects are also values

A table type object is at once a type (a contract, a declared or return type), the storage of a table the program has (`Data`, the `mutator` history of writes, `MetaTable`, `ReferenceId`) and the place where a read records where it came from (`Upvalue`, `ParentTable`, and on unions `parent_table`, `LeftRightSource`, `TupleSourceUnion`), which narrowing uses. A read returns the stored object, so what one read records is seen by every holder of the same object. Copies keep them apart, but `TTable:Copy` is deep and makes new storage: writes to a copy do not reach the original, and a copy of a type copies every table it refers to. `NewLens` is the exception, a second object that shares the storage and has its own contract. A value of a declared type (`NewInstance`) is not a copy either: it shares the entries of the type until it is written to, and a nested table of it is made, as a new value of the field's type, when the field is first read.

## Pitfalls

- Storing remapped scopes for call site writes breaks reads across modules; the remapping happens only while filtering mutations.
- Treating "same statement and iteration" as siblings breaks recursion (some tests then time out). Siblings are linked conditional scopes.
- Storing `value | nil` for writes with a range key breaks assignability to `List` and makes every element read maybe-nil.
- A function analyzed with its declared signature is analyzed once; called copies inherit `Called`. Warnings about constant conditions inside it come from that single pass.
- Early-return narrowing persists for variables in the scope of the `if`, but for fields only inside it, which is deliberately conservative.
- `x == y` of two variables, or of a field of each (`a.Type ~= b.Type`), is only remembered when it is the whole condition of an `if`: in the branch where it holds, the branches after a `~=`, and after the `if` when the `~=` branch returns. Each narrowing of one is then recorded for the other too (`NarrowingStore:AddEquality`); an assignment to either forgets it.
- A function body analyzed for a call inherits the truthy/falsy context it is called in (`x and check_x()`), but only for narrowing recorded before the call. What the body records itself (an index of a union records which members have the key) is read with the body's own contexts; reading it with the caller's falsy context gives empty unions.

## Is it an analyzer bug?

Bugs, in order of priority:

- Crashes: a Lua error with a traceback from inside `nattlua/`.
- Faults: wrong inference (a definition returning `number | nil` where it always returns `number`), wrong narrowing, a branch reported as always true or false when it is not, warnings caused by wrong definitions.

Not bugs: type errors in the analyzed code, warnings from missing type information, runtime errors in the emitted code.

Hitting the iteration or time limit is a bug when the same code analyzed fine before, or when the recursion cut clearly missed a pattern. It is not one when untyped code simply has too many paths; then typing the code (see `types.md`) is the fix.

Errors that only appear in the self-check come from what the callers pass, which a snippet does not have. `luajit nattlua.lua probe path:line[:column] --locals` shows what each expression on the line is every time it is analyzed and the calls it is analyzed for; when a value is wrong there, hook the analyzer around the step that makes it (the narrowing store, `SolveMutations`, an operator) and print where it changes.

Reproduce with a snippet on stdin: `echo 'local x = 1' | luajit nattlua.lua check -`. Tail calls hide frames in tracebacks, so follow the real call chain rather than only the top frame.

## Refinements (replacing the narrowing, in progress)

`refinement.lua` is the model that is meant to replace the narrowing store, the equality and relational parts of the constraint store and the provenance kept on values. A variable or a constant field of one is a path (`a`, `a.Type`), found from the code and the variable it names. A condition gives two refinements, what each path is when it is true and when it is false, over an environment; `not` swaps them, `and` and `or` combine them, a part it does not model says nothing.

`refinement_shadow.lua` works out the refinements of the conditions of every if next to the existing narrowing and compares them where the analyzer has applied its narrowing: at the start of each branch, and after the if when a branch returned. `luajit nattlua.lua refinements [path ...]` (the self-check without paths) prints how many comparisons are the same, narrower in one or the other, different or unknown, and lists the differences (`--filter=text`, `--max=n`). "new narrower" and "old narrower" are where one model knows more; read the code before deciding which is right, the old narrowing is unsound in places (what one part of an `or` says leaks into the branch).

What the refinements say is applied by default (`apply_refinements`, off with `apply_refinements = false` or `NATTLUA_REFINEMENTS=0`): for the paths where it differs from what the narrowing gave, in each branch, and for variables after an if whose branch returned. Fields are not written after the if, to type objects, or when a refinement says a path is empty in a branch the analyzer analyzes. The narrowing still runs for what the refinements do not model (calls, relational operators, cdata, the correlations of implications and tuples). `refinements` compares with applying turned off; `--applied` compares with it on, which shows where writing did not take. `NATTLUA_REFINEMENT_SHADOW=1` turns the comparison on for any command.

The left side of an `and` or an `or` is refined too, and written for the right side of it (kinds `and` and `or` in the comparison). What is written there is read over what the narrowing store tracks of the path (`NarrowingStore.refined`), and read without being tracked again. Only what is narrower than what is tracked is written. An `or` inside a condition has no scope of its own for the right side, and is left to the narrowing store.

The condition of a `while` is refined too: what it says when true is written in the loop scope for the body (kind `while`), and when false after the loop when the body has no `break` (kind `after while`). The paths of a condition are read when it starts, before the narrowing after it is applied.

A local that is given a condition (`local ok = x ~= nil`) keeps what the condition says (`RefinementShadow:StoreAlias`); a condition of the local adds it, narrowed to what the paths are where it is read. An assignment to the local or to a variable it is about, or to a field with a key it is about, ends it.

A join of refinements (the false side of an `and`, the true side of an `or`, the branches after an if) keeps the refinements it is of (`WORLDS`, up to 8), as a join loses what they say of variables together. After an if they are stored as a fact of their variables (`RefinementShadow:StoreFacts`), and a later refinement of one of the variables keeps only the worlds that fit and narrows the others to them (`Refinement.Correlate`). Facts end like stored conditions do.
