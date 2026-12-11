# Performance

## Measuring

- `luajit nattlua.lua profile [filter]` runs tests under the sampling profiler (`test/helpers/jit_profiler.lua`). `test/performance/` has the lexer, parser, editor helper and hot reload benchmarks.
- The biggest real workloads are `self-check` and analyzing Goluwa (`../goluwa3`) sources; lexing and parsing are measured on a corpus of many Lua files.
- Run a measurement several times. Machine noise is a few percent, and analysis is not fully deterministic between runs, so diagnostics and times can differ slightly.
- Compare against a copy or worktree of the baseline, never a stash.

## jit.log LuaJIT fork

Goluwa ships a LuaJIT fork with an event log for traces, aborts and allocations: `../goluwa3/local_stuff/LuaJIT-Profiler/src/luajit`, read with `../goluwa3/local_stuff/LuaJIT-Profiler/tools/log_reader.lua`. How to read it and fix trace aborts: `../goluwa3/docs/debugging-and-profiling.md` and `../goluwa3/docs/jit-trace-aborts.md`.

## Known costs

- Building the base environment (parsing `nattlua/definitions`, emitting and loading analyzer functions) is paid by every process, including every LSP test server.
- Hashing large unions for mutation tracking turns them into strings; making them untracked loses precision.
- Diagnostic message text on untyped code adds up; keep messages bounded.
- A larger GC pause trades a few percent of time for hundreds of megabytes of peak memory.
