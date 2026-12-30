# NattLua
NattLua is a variant of LuaJIT with optional types. It is a lexer, parser, type analyzer and emitter that analyze `.nlua`/`.lua` files and transpile them back to LuaJIT. Everything is plain LuaJIT with no dependencies.

`nattlua/*` is the compiler: `lexer/`, `parser/`, `analyzer/`, `types/`, `emitter/`, `syntax/`, `definitions/` (the `.nlua` type definitions of the Lua stdlib, ffi and globals), `other/` (utility libraries), `cli/`.

`language_server/*` is the LSP server, `vscode_extension/*` and `web_playground/*` are its TypeScript clients.

`examples/*` is for examples, benchmarks and sub projects that use NattLua as a library.

`test/*` is the test suite, `test/helpers/*` holds the runner's tools (profilers, coverage, the LSP test client).

# Running
Use the luajit installed on the system. `nattlua.lua` is the CLI entry point; project specific commands are defined in `nlconfig.lua`.

- Check a file: `luajit nattlua.lua check path/to/file.lua` (`--error-only` to only show errors, `--parse-only` to skip analysis, `--statements` to show how much of each file was analyzed)
- Run tests whose path matches a filter: `luajit nattlua.lua test analyzer/union`
- Run the whole test suite: `luajit nattlua.lua test` (about 12s). `NATTLUA_TEST_SERIAL=1` runs everything in one process.
- Profile the tests: `luajit nattlua.lua profile [filter]`
- Check the whole project with itself: `luajit nattlua.lua self-check` (`--error-only`, `--max-errors=n`, `--profile`, `--report` for the casts and where any comes from). Self-checking (bootstrapping) is a work in progress: it reports errors and takes about a minute. It reports only the first error of a function body (`first_error_per_function` in `nlconfig.lua`), as the others are mostly caused by it.
- Compare the analysis of a pinned commit with what was recorded: `luajit test/self_check_baseline.lua` (about two minutes, see [agent-docs/testing.md](agent-docs/testing.md)). Run it after refactoring the compiler.
- Build the single file bundle: `luajit nattlua.lua build fast` (writes `build_output.lua`)

- If you need to write a temporary script to run, write it in `./tmp/` (git-ignored, and ignored by the checker).

# Git and testing

- Never commit, stage, stash, reset, checkout, branch or push unless the user explicitly asks for it in their latest message, and don't ask whether to. Permission is per request and never carries over: being asked to commit earlier in the conversation, or having committed before, is not a reason to commit again after new work. Finish the work, leave it uncommitted in the working tree, and list what changed. Do not undo or rewrite commits that already exist unless told to. Read-only inspection (`git status`, `git diff`, `git log`) is fine. Never `git stash` for a baseline, use a copy or worktree.
- When developing a complex feature, do not revert code back to a working state as a means to give up. Stop and state the problem instead; the user decides whether it is reverted.
- When asked to commit: no git identity is configured, use `git -c user.name=CapsAdmin -c user.email=eliashogstvedt@gmail.com commit`. To split mixed files, stage hunks with `git diff -U0` and `git apply --cached --unidiff-zero`, and `luajit -bl` each staged file first.
- Commit as several single-purpose, independent commits, never one commit for everything. Each commit covers one concern (a fix, a feature, a test change) with the tests that go with it, and must stand on its own: no commit may rely on a hunk from a later one. Order them so dependencies come first. Afterwards check that the working tree is clean, that it equals the final state from before the split, and that the suite still passes. Write a short lowercase imperative message per commit and no attribution lines.
- Before each commit run the whole test suite. A commit must not fail tests. The self-check does not have to pass while it is a work in progress.
- By default, verify changes: run the relevant tests. Report failures with their output and say what was skipped.
- If told not to test, still make sure the changed files compile (`luajit -bl file.lua`).

# Coding rules

If you see code that does the below, consider refactoring if relevant to the task at hand.

- Fix underlying issues rather than patching symptoms. A wrong type or a false diagnostic is fixed in the analyzer or the definitions, not by special casing the code that triggers it.

- Write real types in annotations. Use `any` or `as any` only where the code is truly dynamic, with a short comment saying why.

- Do not worry about whitespace as the formatter will take care of it.

- Never use camelCase. Use snake_case for locals and private fields, PascalCase for methods and globals.

- The sources of NattLua are type checked by NattLua (`self-check`). Types are written in `--[[# ]]` comments so the files stay plain LuaJIT: `--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]`, `function(self--[[#: Analyzer]])`, `{}--[[# as List<|Block|>]]`. Keep annotations on code you write and keep them correct.

- Keep comments sparse. A comment earns its place when it says what the code cannot: why a case is handled, what a piece of analyzer state means, a workaround, an ordering constraint or an invariant that looks wrong but is required. Keep it to a line or two, right where it applies. Never write comments that restate code, narrate a change or record history or measurements. If it is generally useful to know about a system, put it in `agent-docs/` instead.

- Do not write backwards-compatible code unless asked to. If you change an internal API, update every consumer in this repository, don't preserve the old signature or add shims.

- Do not normalize arguments. If a function takes in a type object, assume the caller passes a valid type object.

- Favor errors over silent failures, but beware of complex error handling in hot functions. In hot functions it is favorable to just let luajit error naturally in case of the wrong type passed.

- Do not write defensive code like `if obj.SetFoo then obj:SetFoo() end`. Assume the function exists. If an object is missing a helper function, add it at the object's source.

- Never create functions (closures) inside hot code. This allocates a new closure per call and causes jit to abort tracing. Hoist them to module level or an outer scope that is evaluated once.

- Prefer long functions. Do not extract code into a local functions unless the same logic is used elsewhere.

- If you do need a local helper function or a cache variable that's only consumed by one function, place it as close to the caller as possible and limit its scope with a `do...end` block:

```lua
do
    local function compute(str) return #str * #str end
    local cache = {}

    function mylib.Hash(str)
        if cache[str] then return cache[str] end
        local x = compute(str) + compute(str)
        cache[str] = x
        return x
    end
end

function mylib.SomethingElse() end
```

- Avoid creating local variables that are just used in one place.

- Use `require` with dotted module paths at the top of the file (`require("nattlua.types.union").Union`), and localize globals used in hot code (`local ipairs = _G.ipairs`).

- Use the helpers in `nattlua/other/` (`tablex`, `string`, `path`, `fs`, ...) over writing local functions that duplicate them. If something generally useful is missing, add it there.

# Docs
System specific notes live in `agent-docs/`. Read the relevant file before working in that area.

- [agent-docs/language.md](agent-docs/language.md): the runtime and typesystem environments, the three kinds of functions, `§` analyzer statements, gotchas
- [agent-docs/testing.md](agent-docs/testing.md): how tests are written (`analyze`, `attest`, `.nlua` test files) and where they go
- [agent-docs/types.md](agent-docs/types.md): type syntax, the comment syntax of `.lua` files, how to type a project with few annotations
- [agent-docs/metatables.md](agent-docs/metatables.md): setmetatable, what `self` is in methods, `@SelfArgument`, inheritance
- [agent-docs/analyzer.md](agent-docs/analyzer.md): how paths are explored and cut off, mutations tracked per scope, flow versus lexical uncertainty, narrowing pitfalls, telling analyzer bugs from expected diagnostics
- [agent-docs/ffi.md](agent-docs/ffi.md): how cdata and ctypes are modelled, what is decided and what is not
- [agent-docs/language-server.md](agent-docs/language-server.md): the server process, its environment variables, e2e tests, memory, the formatter
- [agent-docs/performance.md](agent-docs/performance.md): measuring, the jit.log LuaJIT fork, known costs

Harnesses, benchmarks and repro scripts for one specific purpose go in `./tmp/` (git-ignored), never in the repo. Promote only generic, reusable parts into `test/` or `examples/`.

Docs in `agent-docs/` are for LLMs: keep them short, general and timeless (concepts, durable pitfalls as rules, how to measure). No diary entries, dated findings, session measurements or per-function summaries; the source is the source of truth.

Only rules that apply to everything belong in this file.
