# Performance

## Measuring

- `luajit nattlua.lua profile [filter]` runs tests under the sampling profiler (`test/helpers/jit_profiler.lua`). `test/performance/` has the lexer, parser, editor helper and hot reload benchmarks.
- The biggest real workloads are `self-check` and analyzing Goluwa (`../goluwa3`) sources; lexing and parsing are measured on a corpus of many Lua files.
- Run a measurement several times. Machine noise is a few percent, and analysis is not fully deterministic between runs, so diagnostics and times can differ slightly.
- Compare against a copy or worktree of the baseline, never a stash.

## jit.log LuaJIT fork

Goluwa ships a LuaJIT fork with an event log for traces, aborts and allocations: `../goluwa3/local_stuff/LuaJIT-Profiler/src/luajit`, read with `../goluwa3/local_stuff/LuaJIT-Profiler/tools/log_reader.lua`. How to read it and fix trace aborts: `../goluwa3/docs/debugging-and-profiling.md` and `../goluwa3/docs/jit-trace-aborts.md`.

To profile the self-check, start `jit.log` with `profile = true` in a script that runs the same analysis as `nlconfig.lua`'s self-check, and stop it after a fixed time from a wrapper of `Analyzer:CheckTimeout`, as a run that is too slow does not end on its own. Aggregate the samples by function and by direct caller with the log reader. Copying types shows up as `Copy`/`CopyForReturn` of tables and unions together with a large share of GC.

## Known costs

- Building the base environment (parsing `nattlua/definitions`, emitting and loading analyzer functions) is paid by every process, including every LSP test server.
- Hashing large unions for mutation tracking turns them into strings; making them untracked loses precision.
- Diagnostic message text on untyped code adds up; keep messages bounded.
- A value of a declared table type, and what `and`/`or` give, are deep copies of the type (see analyzer.md); a type that refers to a big union of tables makes every such copy copy all of them.
- A larger GC pause trades a few percent of time for hundreds of megabytes of peak memory.
