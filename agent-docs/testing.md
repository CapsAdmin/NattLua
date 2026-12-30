# Tests

`luajit nattlua.lua test [filter]` (`test/run.lua`, `test/environment.lua`) runs every file in `test/tests/` whose path matches the filter. The language server end to end tests (`language_server/e2e_*`) run as processes of their own next to the others, as they mostly wait for the server; `NATTLUA_TEST_SERIAL=1` runs everything in one process. `luajit nattlua.lua profile [filter]` runs them under the profiler.

## Writing tests

Two kinds of files:

- `.lua` files run as Lua with the test helpers as globals.
- `.nlua` files are analyzed directly, with no harness. Assertions are `attest.*` calls.

Prefer the simple form:

```lua
analyze[[
    local x = 1 + 2
    attest.equal(x, 3)
]]
```

When the test needs the analyzer afterwards:

```lua
local LString = require("nattlua.types.string").LString

test("my feature works", function()
    local analyzer = analyze[[
        local x = 1 + 2
    ]]
    equal(3, variables.GetLocalOrGlobalValue(analyzer, LString("x")):GetData())
end)
```

Expecting errors:

```lua
analyze([[local x: number = "string"]], "{mismatch}")
analyze([[bad code]], function(err) return err:find("expected error") end)
analyze[[
    attest.expect_diagnostic("error", "{mismatch}")
    local x: number = "string"
]]
```

Error messages are chains of links, `subject verb object`, joined by `because`; the last link is the cause. Tests never write the wording of a link, they name it: `{mismatch}`, `{no_key}`, `{because}`, `{argument 2}`, `{any}` (any text) and the others in `error_messages.phrases`. The expected text of `analyze` and `attest.expect_diagnostic` is expanded, an unknown name is an error, and `phrased("...")` expands for a plain comparison of `d.msg`. A new shared wording is added to `phrases` and used by its builder, not written in a test.

| Helper | |
|--------|-|
| `test(name, fn)` | a named test |
| `analyze(code, expect_error?, expect_warning?)` | analyze code, optionally expecting an error or warning (string pattern or function) |
| `equal(a, b)` | Lua level equality |
| `attest.equal(a, b)` / `attest.equal<\|A, B\|>` | type equality |
| `attest.superset_of<\|A, B\|>` | type relation |
| `attest.literal<\|T\|>` | T is literal |
| `attest.expect_diagnostic<\|"error", "pattern"\|>` | the following code produces a diagnostic |
| `attest.print(a)` | prints what `a` is there while analyzing, for debugging; not left in tests |
| `attest.print_runtime<\|true\|>` | the program's `print` and `io.write` print while it is analyzed, from there on |

The `attest` definitions are in `nattlua/definitions/attest.nlua`.

`attest.expect_diagnostic` applies to the next statement in the same block, which must report it. Diagnostics of function defining statements and constant condition warnings are checked at the end of the file, and any expected diagnostic that was not reported fails the test.

Every fixed analyzer bug gets a regression test that fails before the fix. A test whose expectation encodes old wording or old inference may be updated, but in a commit of its own that says so.

## The baseline

`luajit test/self_check_baseline.lua` analyzes the sources of a pinned commit with the analyzer and the definitions of the working tree, and compares the diagnostics and the type of every expression with `test/fixtures/self_check_baseline.txt`. The sources never change, so a difference is a change of the analysis.

- A refactor must not change it. A difference that is not wanted is a bug: reproduce it in a small test of its own, then fix it.
- A fix or a feature can change it. Look at every expression it lists, then record it with `--update`, in the commit that changes it.
- The recorded type of each expression is too large for the repository and is only in `tmp/self_check_baseline/`. Without it only the files that differ are listed. To get it back, run `--update` on a commit where the baseline passes.
- It does not run the emitter, the formatter or the language server, only the analysis of their sources. The test suite is for those.

## Where tests go

- Analyzer behaviour: `test/tests/nattlua/analyzer/`, multi file scenarios in `test/tests/nattlua/analyzer/complex/`
- Narrowing: `test/tests/nattlua/analyzer/refinements.lua`. Its `applied` helper analyzes the code with the refinements applied and fails on any error; `refine` returns what the refinements say of each path where they are compared (`r["then x"].new`), for what the analysis alone does not show.
- Type objects: `test/tests/nattlua/types/`
- Lexer, parser, emitter: the files of that name in `test/tests/nattlua/`
- Language server: `test/tests/language_server/`
