# Performance

## Measuring

- `luajit nattlua.lua profile [filter]` runs tests under the sampling profiler (`test/helpers/jit_profiler.lua`). `test/performance/` has the lexer, parser, editor helper and hot reload benchmarks.
- The biggest real workloads are `self-check` and analyzing Goluwa (`../goluwa3`) sources; lexing and parsing are measured on a corpus of many Lua files.
- Run a measurement several times. Machine noise is a few percent, and analysis is not fully deterministic between runs, so diagnostics and times can differ slightly.
- Compare against a copy or worktree of the baseline, never a stash.

## jit.log LuaJIT fork

Goluwa ships a LuaJIT fork with an event log for traces, aborts and allocations: `../goluwa3/local_stuff/LuaJIT-Profiler/src/luajit`, read with `../goluwa3/local_stuff/LuaJIT-Profiler/tools/log_reader.lua`. How to read it and fix trace aborts: `../goluwa3/docs/debugging-and-profiling.md` and `../goluwa3/docs/jit-trace-aborts.md`.

To profile the self-check, start `jit.log` with `profile = true` in a script that runs the same analysis as `nlconfig.lua`'s self-check, and stop it after a fixed time from a wrapper of `Analyzer:CheckTimeout`, as a run that is too slow does not end on its own. Aggregate the samples by function and by direct caller with the log reader. Copying types shows up as `Copy`/`CopyForReturn` of tables and unions together with a large share of GC.

- A harness must call `require("nattlua.other.jit_options").SetOptimized()` first, as `nattlua.lua` does. Without it the default `maxtrace` of 1000 flushes the trace cache hundreds of times in a self-check and the profile shows the trace compiler instead of the analyzer.
- Every sample aborts the trace being recorded. Use `interval = 10` or more; with a short interval the `R` state (samples in the trace compiler) and the interpreter share are mostly the profiler's own.
- `traces = true, profile = false` gives the aborts, side traces and exits without that distortion. Small loops in hot functions (walking `ParentList`) give "root trace hit compiled inner loop" aborts in their callers, which then run interpreted.
- To find what a change costs, profile with and without it and compare samples per function, not percentages.
- `profile = true, interval = 1000, alloc_count = 2000` samples allocations with their stacks; the reader lists them by line. Scratch tables made at the start of a hot function (a visited set, a list of reasons) for the rare case that needs them were most of what the collector did; make them when they are first needed.
- `log.heap(limit)` of `jit.log` is a census of what is alive: bytes by object kind and by the `Type` of tables, and which field of what refers to them. Compare it with the sampled allocations to tell what is retained from what is garbage. Reading a stack of a deep copy needs the outermost caller, which the depth of the log can cut off; count the outermost calls by wrapping the method instead.
- The side trace options in `jit_options.SetOptimized` trade compile time in short runs (tests, the language server) against interpreted exits in long ones (the self-check); measure both when changing them.

## Known costs

- Building the base environment (parsing `nattlua/definitions`, emitting and loading analyzer functions) is paid by every process, including every LSP test server.
- The mutation tracking key of a union of plain values is its text. One with tables, functions or tuples, or a large one, is tracked as its variable or itself, as their text expands exponentially with nesting (`tostring` of a type renders every member before the limit cuts it).
- An operator on two unions is applied to every pair; past `MAX_COMBINATIONS` (binary.lua) the literal strings and numbers are widened first.
- Diagnostic message text on untyped code adds up; keep messages bounded.
- Code that is analyzed again reports the same diagnostics again. The text of a type in a message can be large, and a table whose metatable has a `__tostring` (like the nodes) is rendered by analyzing it, so `ReportDiagnostic` recognizes a report it made before by the strings and the type objects of the message, before making its text.
- A function analyzed per call (untyped parameters are `ref any`) that calls itself is analyzed again for each recursive call until `max_recursion_unrolls`, times the recursive calls in its body at every level. A recursive call whose arguments are no more precise than those of a call of it on the stack is cut (`call_stack.PushCallFrame`), as it can only repeat that call.
- `Copy` of a table is deep. Values of declared types and what `and`/`or` give are not copies (see analyzer.md), but other copies of a type that refers to a big union of tables still copy all of them. A class (`IsClassType`) that what is copied refers to is not copied, only one that is copied itself: classes refer to each other, so copying one would copy all of them, and the copies are then compared field by field. When a new type makes the self-check slow, look for what copies it before making the comparison faster.
- A union dedups its members with `shared.Equal`, so adding n tables one by one costs n²/2 structural comparisons. An operator on a union of 62 node kinds builds several result unions per use; `BinaryWithUnion` relies on the members of an operand union already being distinct. Every value of a declared type is its own instance, so the field of each kind of a union of node kinds is its own union of instances: comparing a table with the instances of its own type (`GetContract`) first, in union dedup and in narrowing, keeps that linear in the number of kinds instead of cubic.
- A larger GC pause trades a few percent of time for hundreds of megabytes of peak memory.
- Most of the self-check is subset checks of a table against a union of tables (an argument of a node kind against `Node`). Per member every key the target table must have is looked up in the other table, and every failed member builds a reason. Cheap rejections (a different literal string field, like `Type`) and not looking up keys that can be nil are what keep it down.
- Reasons of failed subset checks were most of the garbage of the self-check: a check runs quietly (`error_messages.quiet`, the builders it uses give a constant) and again only when it fails, for the reason. A caller that only needs the answer uses `shared.IsSubsetOfWithoutReason`, which never runs the second time; most checks that fail are of that kind (narrowing, union membership).
- A literal key that misses the literal cache of a table can only match a key that is not a literal; scanning the other literal keys of the table is wasted work.
- The self-check follows every `require` of the files it checks. A language server file that requires a module of the analyzer's definitions (like `nattlua.definitions.lua.ffi.main`) makes it analyze the c declaration parser and the compiler from there, minutes more. Share state through a small module of its own (`ffi/metatypes.lua`).
