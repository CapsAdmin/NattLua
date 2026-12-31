# Analyzer: scopes, mutations and narrowing

The analyzer simulates execution along every path instead of solving constraints:

- A call with union or range arguments is analyzed once per combination of them, up to `max_combinations` (2000, `operators/function_call_analyzer.lua`).
- Recursion is cut after `max_recursion_unrolls` (25, `call_stack.lua`), also when the same function object is called from different sites.
- A whole analysis stops after `max_iterations` (200000) or `max_time_seconds` (20), set in the analyzer config (`nlconfig.lua` raises them for checking the whole project).

Writes to tables and upvalues are not applied to the object directly; they are recorded as mutations on the scope where they happen (`nattlua/analyzer/mutator.lua`, `mutator_helpers.lua`), and a read solves which writes are visible from the reading scope. Narrowing from conditions is worked out by the refinements and written as mutations too (see below). Scope state lives in `nattlua/analyzer/base/lexical_scope.lua`.

## Layout

The analyzer object is mostly state. What is done with it are module functions that take it, `function scopes.GetScope(self: Analyzer)`, imported as a module and called as `scopes.GetScope(self)`, so that each file can be checked alone. A function is added to the module it belongs to, not to the class.

- All state of the analyzer is declared and initialized in `meta.lua` (`META.New`), a module does not add fields of its own. What is pushed and popped while analyzing is a list field there too, so it has a type.
- `analyzer.lua` keeps the dispatch of statements and expressions, and `Call`, `IndexOperator` and `NewIndexOperator`, which the types and the modules they require call back through `self` to not make a require cycle.
- Type function code (`analyzer function`, `§`) gets the modules it mentions as locals, listed in `parser/statements.lua`.
- `meta.lua` only imports types from files that do not require it, directly or not, as every module of the analyzer requires it. A field of such a type is `any`.
- What the types load early (`base/upvalue.lua`, `base/current_environment.lua`) can not require the analyzer modules or import from `meta.lua`.
- A cycle of either kind does not fail at runtime, the self-check reports `cannot index nil` or `got symbol`.

## Scope relations

- `IsUncertainFromScope` is lexical: is there an uncertain branch between two scopes. Reachability (`control_flow.lua`) needs this.
- `IsFlowUncertainFromScope` / `FlowContains` / `GetNextFlowScope` follow the flow of a call: a write in a called function's body counts at the call site (`CallerScope`, set when a function scope is pushed). Only mutation solving uses the flow variants.
- Scopes of one run of an `if` share `IfExecution`, so branches of the same run exclude each other while the same `if` in another loop iteration does not (`IsSameIfExecution`).
- `AnyNumberOfTimes` marks loop scopes that were analyzed once for any iteration count. `while`/`repeat` get a widened extra pass from the first time around that might be the last one (an uncertain condition or break), so what comes later is not taken to be what the first times wrote; array lengths seen from outside widen to `n..inf` there.
- The statements that a `goto` can jump over, up to its label, are analyzed in a scope of their own (`find_jump_regions`, `control_flow.Goto`), which the goto leaves like a `break` leaves a loop. What comes after a goto, a break or a continue that might be taken is in an uncertain scope. One that goes back up makes a loop of the statements from the label to it (`analyze_goto_loop`): it is followed while it is certain, and then analyzed as run any number of times. Its scope is a loop scope that a break does not leave (`GotoLoop`, `GetNearestBreakScope`).

## Type objects are also values

A table type object is at once a type (a contract, a declared or return type), the storage of a table the program has (`Data`, the `mutator` history of writes, `MetaTable`, `ReferenceId`) and the place where a read records where it came from (`Upvalue`, and on unions `TupleSourceUnion`, which `return a, b` uses to give back the tuples `a` and `b` came from). A read returns the stored object, so what one read records is seen by every holder of the same object. Copies keep them apart, but `TTable:Copy` is deep and makes new storage: writes to a copy do not reach the original, and a copy of a type copies every table it refers to. `NewLens` is the exception, a second object that shares the storage and has its own contract. A value of a declared type (`NewInstance`) is not a copy either: it shares the entries of the type until it is written to, and a nested table of it is made, as a new value of the field's type, when the field is first read.

## Pitfalls

- Storing remapped scopes for call site writes breaks reads across modules; the remapping happens only while filtering mutations.
- Treating "same statement and iteration" as siblings breaks recursion (some tests then time out). Siblings are linked conditional scopes.
- Storing `value | nil` for writes with a range key breaks assignability to `List` and makes every element read maybe-nil. That only some of the range was written is marked on the entry (`some_of_range`), and only a read of one index adds the nil.
- A function analyzed with its declared signature is analyzed once; called copies inherit `Called`. Warnings about constant conditions inside it come from that single pass.
- A function that nothing calls is analyzed as if it runs after any of the functions that assign to the locals outside of it: `outside_assignments.lua` finds these from the code when a file is entered, and before each such function they are given their general type (`boolean`, `number`, the declared type, `any` when nothing but nil or a boolean is known of them). A write to a field is not seen by it.
- A function that is given to a function that can't be seen to call it (a signature, `any`, a body whose parameters are declared) can have run any number of times after the call: `outside_assignments.lua` finds the variables and fields that it, and the local functions it mentions, assign to, and `call.lua` widens these where the call is made. A call later on, or a function that is stored in a field, does not widen them again.
- Narrowing after an `if` whose branch returns is written in the scope of the `if` and removed when the function is done (`RemovePersistentNarrowing`). A field of a value of a declared type is not written to the type, which other values of it share: the variable is narrowed to a shallow copy of the type with the field narrowed.
- Narrowing is a mutation that is only seen inside the scope it is written in (`from_tracking`), and it is not widened in a loop that runs any number of times, unlike an assignment.
- A field that only some of the types of a union have is reported and is nil for the others, so `if o.x then` tells them apart. A list (only number keys) is nil for a name that another type of the union has without a report. A method that is missing is only reported, as is a field that none of them have. In a condition an undeclared field is unknown and not nil.
- `t[#t]` is nil when the first entry can be: a list is empty when it has no `t[1]`. `#t > 0`, `t[#t]` as a condition and a push narrow or write `t[1]`, and nil at the end of the list or `table.remove` makes it maybe nil again.
- `print<|x.f|>` evaluates in the typesystem and does not show what a field is narrowed to at runtime; `attest.print(x.f)` does.

## Is it an analyzer bug?

Bugs, in order of priority:

- Crashes: a Lua error with a traceback from inside `nattlua/`.
- Faults: wrong inference (a definition returning `number | nil` where it always returns `number`), wrong narrowing, a branch reported as always true or false when it is not, warnings caused by wrong definitions.

Not bugs: type errors in the analyzed code, warnings from missing type information, runtime errors in the emitted code.

Hitting the iteration or time limit is a bug when the same code analyzed fine before, or when the recursion cut clearly missed a pattern. It is not one when untyped code simply has too many paths; then typing the code (see `types.md`) is the fix.

Errors that only appear in the self-check come from what the callers pass, which a snippet does not have. `luajit nattlua.lua probe path:line[:column] --locals` shows what each expression on the line is every time it is analyzed and the calls it is analyzed for; when a value is wrong there, hook the analyzer around the step that makes it (the refinements, `SolveMutations`, an operator) and print where it changes.

Reproduce with a snippet on stdin: `echo 'local x = 1' | luajit nattlua.lua check -`. Run what may loop or grow under limits (`ulimit -v 4000000; timeout 120 luajit ...`): a narrowing bug can keep the analysis going without end or fill all memory. Tail calls hide frames in tracebacks, so follow the real call chain rather than only the top frame.

## Narrowing (refinements)

`refinement.lua` is the model. A variable, a constant field of one or `t[k]` of a variable `k` is a path (`a`, `a.Type`, `t[k]`), found from the code. `t[i - 1]` is one too: a variable plus or minus a constant is a key of its own (`TUpvalue:GetDerivedKey`) until the variable is given another value, and is written with it (`number --[[i - 1]]`). A condition gives two refinements, what each path is when it is true and when it is false; `not` swaps them, `and` and `or` combine them. A part it does not model says what the value the analysis gave of it says (a number is never false), or nothing. Calls of functions whose body is a single `return` of a condition are refined with that condition, and a call that gives back what it is given (`attest.equal(x, T)`) is that argument.

`narrowing.lua` applies them as mutations: in each branch of an `if` (`ApplyBranch`), while an `elseif` condition is analyzed (`ApplyElseCondition`), after an `if` whose branches end (a `return`, `break`, `continue`, an error or a call that always throws, see `LexicalScope:End`), on the right side of `and`, `or` and `??` and the sides of a ternary, in the body of a `while` and after it, after a `repeat`, and after `assert(x)`. A branch records what its condition says on its scope (`SetRefinedValues`), which the mutator uses when it joins the branches.

What is known of variables together is kept as facts (`StoreFacts`), lists of worlds (up to 16), each what the variables are together:

- the tuples of `local a, b = f()` when `f` gives one of several,
- what the branches of an `if` that do not return leave (`JoinFacts`),
- a local given arithmetic of constants (`z = x + y`), or of ranges (a derived fact, worked out of what the operands are narrowed to),
- `x == y` of constants,
- a variable or field given a variable with facts (`t.sum = z`).

A refinement of one of the variables keeps the worlds that fit and narrows the others to them (`Correlate`, which follows facts through the variables it narrows), and `x + y` of variables a fact covers combines only the values of the same world (`CorrelatedPairs`). A local given a condition (`local ok = x ~= nil`) keeps what it says (`StoreAlias`), and one given a path (`local kind = node.Type`) narrows the path when it is narrowed (`copy_of`), but not the other way around, and not when only a field of the local is narrowed. An assignment to a variable ends its facts and conditions, an assignment to a field with a key the ones about that key.
