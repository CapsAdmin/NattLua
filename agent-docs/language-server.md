# Language server

`luajit nattlua.lua lsp` (`language_server/main.lua`) reads requests on stdin and writes LSP frames on **stderr**; `print` goes to stdout. `language_server/lsp.lua` maps LSP methods to `language_server/editor_helper.lua`, which owns the compiled documents. Positions are UTF-16 (`language_server/positions.lua`).

## The VS Code extension

`vscode_extension/src`: `extension.ts` starts one `FolderClient` (`folder_client.ts`) for each folder of the workspace, so a project has the server, working directory and environment of its own. Documents are sent by the client's standard sync, and the documents that are shown are given in `initializationOptions.visibleUris` and then in `nattlua/visibleEditors`, as the server only looks at what is shown. Plain `.lua` files are attached through the document selector (`nattlua.analyzeLuaFiles`) and not by claiming them for the `nattlua` language, which is `.nlua` only. A change of `executable`, `workingDirectory`, `arguments` or `analyzeLuaFiles` starts the servers again. The status bar item (`status_bar.ts`, with the text and tooltip made by `server_state.ts`) shows what the servers of the folders are doing while a document of them is the one that is edited: starting, ready, analyzing (from the `$/progress` that the call log sees), or failed when the restart limit is reached, which stays until the servers are restarted. Its click is a menu of the commands `nattlua.restartServer`, `nattlua.showOutput` and `nattlua.checkFile` (`nattlua check` of the file, with `lsp` of the arguments replaced by `check`, `deriveSubcommandArguments`). `yarn test` in `vscode_extension` builds it and runs the tests of what has no editor in it (`*.test.ts`). To try it in a window, start `code` with `--extensionDevelopmentPath=vscode_extension` and `--remote-debugging-port` and drive it over the DevTools protocol; use the built `build_output.lua` as the executable, as a checkout needs its own directory as the working directory.

## Rename and references of a field

A field is the field of the table that has it (`GetFieldNames` in `editor_helper.lua`), not of a value that happens to be the same: the table of the token is found from the types the analysis gave the nodes of the tokens (the left side of `.` and `:`, the constructor or type table of a key). Tables that are the same table are joined: a copy (`Origin`), the type it was given (`Contract`, `GivenAs`), what it is a view or a lens of, and the class of a value with a metatable. A field a table gets from its metatable is the field of the table that has it, and a union of tables makes their fields one. A table is known by the node that made it (`MapTypeToNode`), so the analyses of the same file for different documents agree. A string that is all of a key (`t["name"]`, `{["name"] = 1}`) is the same field as `.name`.

A name that is built from literals (`META:GetSet("Name")` makes `Name`, `SetName` and `GetName`) is followed by the provenance of the string: a literal string type has `Provenance`, the token it is written by, and a name made by `..` has the list of the tokens and text it is made of (`LStringConcat`); it is kept by copies and not by anything that makes a new string (`name:upper()`, `string.format`). `GetGeneratedNames` reads it off the key of the field in the tables of the field: the literal that is given (not one that is a direct operand of `..`, which is the code that makes the name's) is renamed, and so are the other names made with it, also when it is a `GetName` that is renamed (the part of the name that changes is looked for in the strings it is made of). When the change is not in a string that is given, only the written names are renamed and the rename says so. These edits are in the group `generated` of `GetRenameInstructions`: the handler gives them as edits with `needsConfirmation` when the client says `changeAnnotationSupport` (VS Code shows them unchecked in the refactor preview), and leaves them out with a `window/showMessage` warning when it does not. Not followed: values that are `any`, and names made by string functions.

`textDocument/prepareRename` and `rename` ask `GetRenameTarget` what is under the caret: the name (the caret is in it or at the end of it; there is no nearest-token fallback), or why there is none, which is answered as a request that can not be done (`-32600`) with the reason for the person. Not renamed: keywords, `self`, what is not a name, what is not declared, and what `nattlua/definitions/` declares (`print`, `table.insert`), as a rename of the uses of these breaks the code. `GetInvalidRenameName` (`-32602`): a name must be an identifier and not a keyword, except for a field that is only written as a string key. `rename` does the same, for an editor that does not ask first.

`textDocument/foldingRange` (`GetFoldingRanges`) is made from the tokens of the syntax tree: a block folds from the line that opens it (`then`, `do`, the `)` of the arguments, `{`) to the line before the one that closes it, so that `end` stays seen. Comments of more than one line, and `--[[# ]]` blocks, fold too. Only nodes of the code of the file are walked, as the tree reaches the roots of what it imports.

`workspace/symbol` (`GetWorkspaceSymbols`) looks in the files of the workspace folder, the open ones with the text of the editor: it walks the folder (not `.`-directories, `node_modules` or what the config `ignorefiles` say), parses each file that is not what it was last time (the text of an open one, the modified time and size of the others, which `ChangedOnDisk` also forgets) and keeps only the symbols of it. A file is not looked at when it is over 1 MB or when it can not be read, which keeps what it had. What it gives is what is not inside a function, without the locals that are for the file (`local fs = require()`, unless they are tables, functions or types). The best match first: the name or the part after the last `.` or `:`, what it starts with, what it has, then the letters in order; at most 500. The files are looked at in the background from when the server is initialized (`StartSymbolIndex`, `IndexWorkspaceStep`, from the idle job of `lsp.OnIdle`): after `NATTLUA_LSP_INDEX_DELAY` seconds (0.5) of quiet, 50 ms at a time, so that a query finds them done and only scans the folder; a step is at least one file, so a big file blocks that long. `NATTLUA_LSP_NO_INDEX` leaves it to the first query, which parses all of the files (seconds for a big project). A created or deleted file starts it again. It is told as a trace message when all have been looked at.

## Inferring parameter types

`textDocument/codeAction` gives the source action `source.inferParameterTypes`, which writes the types `parameter_inference.lua` finds for the untyped parameters of the document (`InferParameterTypes`, as `nattlua infer` does), and a quick fix for each `argument is untyped` warning that writes the type of that parameter. The source action is only made when it is asked for (`triggerKind` is not automatic), as it walks the analysis of the whole document. The extension's `nattlua.inferParameterTypes` applies it.

## Environment variables

- `NATTLUA_LSP_NO_SESSION_LOG`: do not write `lsp_session_in.rpc` / `lsp_session_out.rpc` in the working directory (they grow without bound; the tests set it).
- `NATTLUA_LSP_REFRESH_DELAY`: seconds after a change before the document is compiled again.
- `NATTLUA_LSP_DIAGNOSTIC_TRACE` (or the `nattlua.diagnosticTraces` setting): append the compiler stack trace of where it was reported to each diagnostic message. Off by default.
- `NATTLUA_LSP_DEBUG_HOVER` (or the `nattlua.debugHover` setting): add upvalue mutations, scopes and parent nodes to hovers. Off by default.
- `NATTLUA_LSP_PROGRESS_DELAY`: seconds a compile goes on before the editor is told of it as work done progress (0.5). Only a client that says `window.workDoneProgress` is told, and the progress is ended when the compile is, or when the job is cancelled or fails (`finish_job` in `main.lua`).
- `$/setTrace` (or `trace` in `initialize`, which VS Code sends from `nattlua.trace.server`): `messages` has the server send `$/logTrace` for each request, notification and compile with how long it took, `verbose` adds the text of the request. This is the protocol's trace, where the variables below print to stdout.
- `NATTLUA_LSP_TRACE_JOBS`: print each job the server runs.
- `NATTLUA_LSP_TRACE_MEMORY`: print the Lua heap after each job.

## What is analyzed

A visible `.lua` or `.nlua` file is analyzed as its own entry point, and what it imports or requires is analyzed with it, so a change to a file costs the size of its import graph and not of the project. `lsp.entry_point` in the project config (from `get-compiler-config`) analyzes from that file instead, `lsp.analyze = false` only parses, and `ignorefiles` skips files. `analyzer.max_time_seconds` is 10 in the editor unless the config sets it, so a big graph gives what was found so far. The functions of imported files that are not called are not analyzed (`analyzer.crawl_imported_functions`, which `lsp.entry_point` turns back on), as that was most of the time of an edit; an imported file gets its diagnostics from the analysis of itself, and what is said of it by the analysis of another file is not published. `require` resolves against the server's working directory, which the extension sets to the workspace folder.

## A project that is analyzed once

With `lsp.project` in the config (a list of entry points) all of the project is analyzed once in the background, like the self-check, and an edit only analyzes the edited file with the modules of the rest (`language_server/project.lua`, `AnalyzeProject` and `UseProject` in `editor_helper.lua`). `entry_point_config.analyzer` is what the analysis of all of it is limited by, `analyzer` of `get-compiler-config` is for one file, and `max_memory_mb` has to have room for all of it.

- `main.lua` goes on with it (`step_project`) when there is no job, message or due document. What the compiler keeps in globals is put aside each time (`TakeCompilerState`), so new global state of the compiler belongs in there. It never yields in the middle of comparing types or making the text of one.
- Until it is ready a document is compiled on its own for hovers, and only its syntax errors are told, as what depends on the order of imports is wrong then.
- A file that is analyzed again makes new tables for its classes. `nattlua/analyzer/redefinition.lua` gives the tables from before what the new ones are, by the names of the variables of the file, and `Redefines` makes them the same class. A variable that is renamed is another one. Copies and values of the versions stay around, so what compares types has to take the versions of a class as one (`is_same_class` in `shared.lua`), or unions grow with each edit.
- `ProjectFiles` has the last analysis of each file and what was said of it, which is what a file that is opened without being changed is told. The importers of a file are marked after it was analyzed again, never before, or they would be analyzed with what it was.
- `ProjectQueue` has the files that nobody sees and that are to be analyzed again: the ones that were changed on the disk, and the ones that import what was changed, nearest first (`RefreshProjectFile`, when there is no visible document to look at). Many changed on the disk at once, or a change of `nlconfig.lua`, analyze the project again.
- An analysis that is replaced is only freed if nothing that stays refers to it. It leaves call scopes and writes in what other files made, which `redefinition.Release` takes away through `analyzer.left_behind`. State kept outside of an analyzer, like a module level map from its nodes or scopes, keeps all of it alive, also when the map has weak keys and a value refers to its key. Some of it still stays with old types, so the project is analyzed anew when the heap is over two thirds of `lsp.max_memory_mb` and well over what it first was.
- The importers are only queued when they can see the edit (`get_interface`): not for comments or for what is in a function whose parameters and returns are typed. They are marked `outdated` either way, so opening one analyzes it.
- Of a file that is not open only the errors are told, not warnings (`TellUnopenedFile`). It is looked at once more after the rest of the queue before that, as a file that is analyzed before what it imports can have errors that are gone after it.
- An inferred return of a big object is compared field by field, which is slow and can fail between the versions of a class. Constructors in the compiler declare what they return and set all of the fields.
- A function that only other files call is analyzed as one that nobody calls when its file is analyzed again, so a few files get a diagnostic that the analysis of the project does not have.
- A file is one module only if it has one path: what is required is made absolute like what is imported when the root directory is absolute.

## Answering while a document is analyzed

A compile runs in a coroutine that yields (`check_timeout`), and `main.lua` reads what the editor sends in between. Rules:

- What a document was compiled to stays until the next compile of it is done (`CompileFile` stages the files in `loaded`), so requests are answered from the last finished analysis (`EnsureAnswerable`, `EnsureReadable`). Only a document that was never analyzed shows its syntax first.
- The text can be newer than that analysis. `FileData.edits` has what was written since, and every position goes through `ToCompiledPlace` (what is asked) and `ToCurrentRange` (what is answered). Both say whether the place is exact, one in rewritten text is not.
- `lsp.CanAnswerNow` says which requests can be answered in the middle of a compile. These must not compile anything, and answers can come in another order than the requests.
- Notifications of the text and of what is shown are taken in at once (`immediate_notifications`), others in order. A change makes the compile outdated: it is abandoned (`AbandonCompile`), but not twice in a row for idle work, or somebody who keeps typing would get no diagnostics.
- A request that was made for a text that has changed is answered with `ContentModified` (-32801), after which the editor asks again.
- Anything slow has to yield. A full `collectgarbage()` of a big heap takes seconds, so it is done in steps when idle (`HasGarbage`, `CollectGarbage`).
- Showing types runs the analyzer again after its analysis, which can have ended at a limit. `timeout.Restart` gives it limits of its own.

## Limits

A project without types can require most of itself from any file. The editor bounds what a compile can cost, and what is over the bounds is `any` or not analyzed instead of a server that does not answer. Set under `lsp` in the project config:

- `max_import_bytes` (4 MB) and `max_imported_file_bytes` (1 MB): the parser stops following `require`/`import` (`parser.import_budget`). The document gets a warning.
- `max_memory_mb` (3072): a ceiling on the Lua heap. No more imports are followed and the analysis stops with a diagnostic. When the heap is over half of it at the start of a compile, the compiled data of the other documents is dropped and the base environment is built again (`ResetBaseEnvironment`).

The analyzer writes to shared state (values, scopes and syntax nodes of the base environment, module level caches), which keeps documents alive. To find what does, walk the heap from `_G`, the registry and the editor helper and print the path to an analyzer or a syntax tree of the document. A weak-keyed table whose values refer to their key is never collected, as LuaJIT has no ephemerons.

## Files that change outside the editor

When the client can register capabilities dynamically, the server asks it to watch `**/*.{lua,nlua}` and handles `workspace/didChangeWatchedFiles` (`ChangedOnDisk`): the text read of a file that is not open is dropped, the modules analyzed from it are forgotten and the open files that import it are analyzed again. A created or deleted file, or a change of `nlconfig.lua`, analyzes every open file again. An open document is not changed by this, as the editor tells when its text changes.

## Tests

- `test/tests/language_server/e2e_*` start a real server process through `test/helpers/lsp_process.lua` (spawning and pipes in `test/helpers/process.lua`, shape checks and UTF-16 helpers in `test/helpers/lsp_assert.lua`). They run as processes of their own next to the in-process tests.
- Use `client:Settle()` to wait for a refresh, not fixed sleeps.
- `e2e_session.lua` is a seeded random editor session. Seeds that found bugs are kept in the file. `SESSION_SEEDS`, `SESSION_STEPS`, `SESSION_TRACE`, `SESSION_WAIT`, `SESSION_HISTORY` and `SESSION_DEBUG` run more seeds or show what happens. The kept seeds depend on the session's refresh delay.
- The other files in `test/tests/language_server/` call `editor_helper` in process.

## Memory

A document with a big import graph costs hundreds of megabytes to a gigabyte (parse trees and tokens of every imported file; graphs are not shared between documents). What keeps it alive:

- LuaJIT traces keep the objects they were compiled with, so a replaced compiler is not freed until `jit.flush()`. `Recompile` flushes after a slow compile and has the garbage collected when idle.
- Imported files are released with `ReleaseUnusedFiles` when nothing imports them anymore. Documents that stop being visible are evicted (`EvictFile`) and compiled again when seen, so rename and references do not see hidden documents.
- Caches keyed by document version (positions, semantic token results) must be bounded.
- RSS stays at its high-water mark after memory is freed; compare the Lua heap (`NATTLUA_LSP_TRACE_MEMORY`) instead.
- What a document `require`s is analyzed once and kept in `package.loaded` of the shared base environment, so the next document does not analyze it again. A change to a file that was analyzed as a module takes all of those modules away (`forget_modules_of`), as a module that required it is stale too. Files that are read through imports are keyed by their absolute path (`absolute_path`), as a relative key keeps the first text of a file and shadows the text of the editor.
- Each compile gets its own copy of the base environment's entries (`NewEnvironment`), so a global or a type that a document declares is gone from the analysis when its declaration is taken away, and is not seen by other documents. The entries themselves are shared, so what is added to a library table (`string.x = ...`) and the required modules in `package.loaded` are shared between documents.

## Formatter

The formatter runs with the NattLua checkout as the working directory, also for files of other projects. Settings meant for checking the whole project live in `config.entry_point_config` in `nlconfig.lua` and are merged only by `check` without arguments and `self-check`, not by `fmt`.
