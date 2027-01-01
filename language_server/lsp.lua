--DONT_ANALYZE
--[[#local type { Code } = import("~/nattlua/code.lua")]]
-- what a client sends is json, and which fields it has depends on the method that is called
--[[#type Params = {[string] = any}]]
-- a symbol as it is made into json, the fields that are added or taken away depend on where it is from
--[[#type LspNode = {[string] = any}]]
--[[#type LspRange = {start = {line = number, character = number}, ["end"] = {line = number, character = number}}]]
--[[#type CachedTokens = {result_id = string, data = List<|number|>, path = string | nil}]]
local b64 = require("language_server.base64")
local json = require("language_server.json")
local EditorHelper = require("language_server.editor_helper")
--[[#local type Diagnostic = EditorHelper.Diagnostic]]
--[[#local type LineRange = EditorHelper.LineRange]]
local node_results = require("nattlua.analyzer.base.node_results")
local parameter_inference = require("nattlua.analyzer.parameter_inference")
--[[#local type Inference = parameter_inference.Inference]]
local formating = require("nattlua.other.formating")
local error_messages = require("nattlua.error_messages")
local path = require("nattlua.other.path")
local table_print = require("nattlua.other.table_print").print
local positions = require("language_server.positions")
local token_info = require("language_server.token_info")
local fs = require("nattlua.other.fs")
local path_normalize = path.Normalize
local coroutine_running = coroutine.running
local coroutine_yield = coroutine.yield
local lsp = {}
-- what is answered, or nil and what went wrong
lsp.methods = {}--[[# as Map<|string, function=(Params)>(any, nil | {code = number, message = string})|>]]
-- the id of a request is a number or a string
lsp.cancelled_requests = {}--[[# as Map<|number | string, boolean|>]]

function lsp.CancelRequest(id--[[#: number | string | nil]])--[[#: nil]]
	if id ~= nil then lsp.cancelled_requests[id] = true end
end

function lsp.ClearCancelledRequest(id--[[#: number | string | nil]])--[[#: nil]]
	if id ~= nil then lsp.cancelled_requests[id] = nil end
end

function lsp.IsRequestCancelled(id--[[#: number | string | nil]])--[[#: boolean]]
	return id ~= nil and lsp.cancelled_requests[id] == true or false
end

function lsp.Checkpoint()
	local thread, is_main = coroutine_running()

	if thread and not is_main then coroutine_yield() end
end

local TextDocumentSyncKind = {None = 0, Full = 1, Incremental = 2}
local editor_helper = EditorHelper.New()
lsp.editor_helper = editor_helper
editor_helper.debug = false--[[# as boolean]]

-- a range of the text that a document was compiled from, with the characters in bytes from 0, in the text that the editor
-- has. The second is whether it is still there
local function current_range(path--[[#: string]], code--[[#: Code]], range--[[#: LspRange]])--[[#: LspRange, boolean]]
	local loaded = editor_helper:IsLoaded(path) and editor_helper:GetFile(path)

	if not loaded or loaded.code ~= code or not loaded.edits[1] then
		return positions.RangeToUnits(code:GetString(), range), true
	end

	local moved, exact = editor_helper:ToCurrentRange(path, range)
	return positions.RangeToUnits(assert(editor_helper:GetCurrentContent(path)), moved), exact
end

-- the range of what SubPosToLineChar gives, where the column of the last byte is the number of bytes before the end
local function range_of_data(code--[[#: Code]], data--[[#: LineRange]])--[[#: LspRange, boolean]]
	return current_range(
		code:GetName(),
		code,
		{
			start = {line = data.line_start - 1, character = data.character_start - 1},
			["end"] = {line = data.line_stop - 1, character = data.character_stop},
		}
	)
end

local function get_range(code--[[#: Code]], start--[[#: number]], stop--[[#: number]])--[[#: LspRange, boolean]]
	return range_of_data(code, code:SubPosToLineChar(start, stop))
end

do
	-- how long after the last change a document is looked at, which the tests of the server make short
	local refresh_delay = tonumber(os.getenv("NATTLUA_LSP_REFRESH_DELAY") or "")

	if refresh_delay then editor_helper.InteractiveRefreshDelay = refresh_delay end
end
editor_helper.OnYield = function()
	lsp.Checkpoint()
end
local MAX_KEPT_SEMANTIC_RESULTS = 3
local semantic_token_cache = {
	next_id = 0--[[# as number]],
	by_path = {}--[[# as Map<|string, CachedTokens|>]],
	-- the result ids that are kept of a document, the oldest first
	ids_by_path = {}--[[# as Map<|string, List<|string|>|>]],
	by_result_id = {}--[[# as Map<|string, CachedTokens|>]],
}

local function copy_integer_array(data--[[#: List<|number|>]])--[[#: List<|number|>]]
	local copy = {}--[[# as List<|number|>]]

	for i = 1, #data do
		copy[i] = data[i]
	end

	return copy
end

local function arrays_equal(a--[[#: List<|number|>]], b--[[#: List<|number|>]])--[[#: boolean]]
	if #a ~= #b then return false end

	for i = 1, #a do
		if a[i] ~= b[i] then return false end
	end

	return true
end

local function next_semantic_result_id()--[[#: string]]
	semantic_token_cache.next_id = semantic_token_cache.next_id + 1
	return tostring(semantic_token_cache.next_id)
end

local function store_semantic_tokens(fs_path--[[#: string]], data--[[#: List<|number|>]])--[[#: string, List<|number|>]]
	fs_path = path.Normalize(fs_path)
	local existing = semantic_token_cache.by_path[fs_path]

	if existing and arrays_equal(existing.data, data) then
		return existing.result_id, existing.data
	end

	local result_id = next_semantic_result_id()
	local stored = {
		result_id = result_id,
		data = copy_integer_array(data),
	}
	semantic_token_cache.by_path[fs_path] = stored
	semantic_token_cache.by_result_id[result_id] = {
		path = fs_path,
		result_id = result_id,
		data = stored.data,
	}
	-- The editor asks what changed from the tokens that it was given last, so only the last few are kept for a
	-- document: the tokens of a document that is typed in are new tokens every time and all of them were kept
	local ids = semantic_token_cache.ids_by_path[fs_path] or {}
	semantic_token_cache.ids_by_path[fs_path] = ids
	table.insert(ids, result_id)

	while #ids > MAX_KEPT_SEMANTIC_RESULTS do
		semantic_token_cache.by_result_id[assert(table.remove(ids, 1))] = nil
	end

	return result_id, stored.data
end

local function clear_semantic_tokens(fs_path--[[#: string]])--[[#: nil]]
	fs_path = path.Normalize(fs_path)
	local existing = semantic_token_cache.by_path[fs_path]

	if existing then semantic_token_cache.by_result_id[existing.result_id] = nil end

	for _, id in ipairs(semantic_token_cache.ids_by_path[fs_path] or {}) do
		semantic_token_cache.by_result_id[id] = nil
	end

	semantic_token_cache.ids_by_path[fs_path] = nil
	semantic_token_cache.by_path[fs_path] = nil
end

local function compute_semantic_token_edit(old_data--[[#: List<|number|>]], new_data--[[#: List<|number|>]])--[[#: {start = number, deleteCount = number, data = List<|number|>}]]
	local prefix = 0
	local old_len = #old_data
	local new_len = #new_data
	local max_prefix = math.min(old_len, new_len)

	while prefix < max_prefix and old_data[prefix + 1] == new_data[prefix + 1] do
		prefix = prefix + 1
	end

	local suffix = 0
	local max_suffix = math.min(old_len - prefix, new_len - prefix)

	while suffix < max_suffix and old_data[old_len - suffix] == new_data[new_len - suffix] do
		suffix = suffix + 1
	end

	local delete_count = old_len - prefix - suffix
	local inserted = {}--[[# as List<|number|>]]

	for i = prefix + 1, new_len - suffix do
		inserted[#inserted + 1] = new_data[i]
	end

	return {
		start = prefix,
		deleteCount = delete_count,
		data = inserted,
	}
end

-- the answer to what is asked about a text that is not the one that is looked at
local CONTENT_MODIFIED = {code = -32801, message = "the document was changed"}
lsp.CONTENT_MODIFIED = CONTENT_MODIFIED

local function build_semantic_tokens_full(fs_path--[[#: string]])--[[#: (Params, nil) | (nil, {code = number, message = string})]]
	if not editor_helper:EnsureReadable(fs_path) then return {data = {}} end

	-- an editor moves the tokens it has with what is written, which is better than any that are of another text. It is
	-- told to ask again when there are new ones
	if editor_helper:GetFile(fs_path).edits[1] then return nil, CONTENT_MODIFIED end

	local result_id, data = store_semantic_tokens(fs_path, editor_helper:GetSemanticTokens(fs_path))
	return {
		data = data,
		resultId = result_id,
	}
end

local function build_semantic_tokens_delta(fs_path--[[#: string]], previous_result_id--[[#: string]])--[[#: (Params, nil) | (nil, {code = number, message = string})]]
	if not editor_helper:EnsureReadable(fs_path) then return {data = {}} end

	if editor_helper:GetFile(fs_path).edits[1] then return nil, CONTENT_MODIFIED end

	local previous = semantic_token_cache.by_result_id[previous_result_id]

	if not previous or previous.path ~= fs_path then
		return build_semantic_tokens_full(fs_path)
	end

	-- storing the new tokens changes the cache that this was found in
	local previous_data = previous.data
	local latest_data = editor_helper:GetSemanticTokens(fs_path)
	local result_id, stored_data = store_semantic_tokens(fs_path, latest_data)

	if previous_result_id == result_id or arrays_equal(previous_data, stored_data) then
		return {
			edits = {},
			resultId = result_id,
		}
	end

	return {
		edits = {compute_semantic_token_edit(previous_data, stored_data)},
		resultId = result_id,
	}
end

local function to_fs_path(url--[[#: string]])--[[#: string]]
	return path.UrlSchemeToPath(url, editor_helper:GetWorkingDirectory())
end

local function to_lsp_path(url--[[#: string]])--[[#: string]]
	return path.PathToUrlScheme(url)
end

-- the position that an editor gives is of characters in units, and the text is looked at in bytes
local function byte_position(path--[[#: string]], position--[[#: {line = number, character = number}]])--[[#: number, number]]
	local text = editor_helper:GetCurrentContent(path) or ""
	return position.line, positions.UnitToByte(text, position.line, position.character)
end

-- where that is in the text that the document was compiled from, and whether it was there
local function compiled_position(path--[[#: string]], position--[[#: {line = number, character = number}]])--[[#: number, number, boolean]]
	return editor_helper:ToCompiledPlace(path, byte_position(path, position))
end

editor_helper:SetConfigFunction(function(path--[[#: string | nil]])
	local original_path = path
	local wdir = editor_helper:GetWorkingDirectory()
	path = path or wdir

	while path ~= "" do
		local dir = path:match("(.+)/")

		if not dir then break end

		local config_path = dir .. "/nlconfig.lua"
		local f, err = loadfile(config_path)

		if f then
			local ok, err = pcall(f)

			if not ok then error(err) end

			editor_helper:DebugLog("[ " .. (original_path or wdir) .. " ] loading config " .. config_path)
			err.config_dir = dir .. "/"

			if editor_helper.debug then table_print(err) end

			return err
		end

		path = dir
	end
end)

function editor_helper:OnClearDiagnostics(path--[[#: string]], version--[[#: number | nil]])
	lsp.Call{
		method = "textDocument/publishDiagnostics",
		params = {
			uri = to_lsp_path(path),
			version = version,
			diagnostics = {},
		},
	}
end

-- the hover shows the compiler's own view of the token (mutations, scopes, nodes) under the type
local function with_debug_hover()
	return os.getenv("NATTLUA_LSP_DEBUG_HOVER") or
		(editor_helper.workspace_config and editor_helper.workspace_config.debugHover)
end

function editor_helper:OnDiagnostics(path--[[#: string]], data--[[#: List<|Diagnostic|>]], version--[[#: number | nil]])
	local DiagnosticSeverity = {
		error = 1,
		fatal = 1, -- from lexer and parser
		warning = 2,
		information = 3,
		hint = 4,
	}
	local diagnostics = {}
	-- where in the compiler a diagnostic came from is for debugging the compiler, not for the person reading it
	local with_trace = os.getenv("NATTLUA_LSP_DIAGNOSTIC_TRACE") or
		(editor_helper.workspace_config and editor_helper.workspace_config.diagnosticTraces)

	for i, v in ipairs(data) do
		-- what was reported without a place in the code is shown at the start of the file
		local range = {start = {line = 0, character = 0}, ["end"] = {line = 0, character = 0}}--[[# as LspRange]]
		local tags

		if v.code then
			local exact
			range, exact = get_range(v.code, v.start, v.stop)

			-- what was wrong with code that is written again since is looked at again soon
			if not exact then goto continue end
		end

		if v.message:find("is never used") or v.unreachable then tags = {1} end

		table.insert(
			diagnostics,
			{
				severity = DiagnosticSeverity[v.severity],
				source = "nattlua",
				range = range,
				message = with_trace and (v.message .. "\n" .. (v.trace or "no trace")) or v.message,
				tags = tags,
			}
		)

		::continue::
	end

	lsp.Call{
		method = "textDocument/publishDiagnostics",
		params = {
			uri = to_lsp_path(path),
			version = version,
			diagnostics = diagnostics,
		},
	}
end

-- what the editor can do, which is what the server may ask it to do
lsp.client_capabilities = {}--[[# as Params]]
local server_request_id = 0

-- asks the editor to ask again for what it was given when the server did not look at the text yet
function lsp.RequestRefresh()
	local workspace = lsp.client_capabilities.workspace or {}

	for _, what in ipairs{{"semanticTokens", "workspace/semanticTokens/refresh"}, {"inlayHint", "workspace/inlayHint/refresh"}} do
		local capability = workspace[what[1]]

		if type(capability) == "table" and capability.refreshSupport then
			server_request_id = server_request_id + 1
			lsp.Call{id = "nattlua-" .. server_request_id, method = what[2]}
		end
	end
end

do
	local levels = {off = true, messages = true, verbose = true}
	lsp.trace = "off"--[[# as string]]

	function lsp.SetTrace(value--[[#: any]])
		if levels[value] then lsp.trace = value end
	end

	-- what the server does, for the editor to show when it is asked to ($/setTrace). The details are only sent
	-- when it asks for all of it
	function lsp.Trace(message--[[#: string]], verbose--[[#: string | nil]])
		if lsp.trace == "off" then return end

		lsp.Call{
			method = "$/logTrace",
			params = {message = message, verbose = lsp.trace == "verbose" and verbose or nil},
		}
	end
end

do
	-- how long a compile goes on before the person is told of it, as most are over before it can be read
	local progress_delay = tonumber(os.getenv("NATTLUA_LSP_PROGRESS_DELAY") or "") or 0.5
	local progress_token = nil--[[# as string | nil]]
	local project_token = nil--[[# as string | nil]]

	-- nil when the editor does not show it
	local function begin_progress(message--[[#: string]])--[[#: string | nil]]
		local window = lsp.client_capabilities.window

		if not (window and window.workDoneProgress) then return nil end

		server_request_id = server_request_id + 1
		local token = "nattlua-progress-" .. server_request_id
		lsp.Call{
			id = "nattlua-" .. server_request_id,
			method = "window/workDoneProgress/create",
			params = {token = token},
		}
		lsp.Call{
			method = "$/progress",
			params = {
				token = token,
				value = {kind = "begin", title = "NattLua", message = message, cancellable = false},
			},
		}
		return token
	end

	local function end_progress(token--[[#: string | nil]])
		if token then
			lsp.Call{method = "$/progress", params = {token = token, value = {kind = "end"}}}
		end
	end

	function editor_helper:OnProjectState(state--[[#: string]], seconds--[[#: number]])
		end_progress(project_token)
		project_token = nil

		if state == "running" then
			project_token = begin_progress("Analyzing the project")
		else
			lsp.Trace(string.format("the project is %s after %.1fs", state, seconds))
			lsp.RequestRefresh()
		end
	end

	function lsp.EndProgress()
		end_progress(progress_token)
		progress_token = nil
	end

	function editor_helper:OnCompileProgress(path--[[#: string | nil]], elapsed--[[#: number]])
		if progress_token or elapsed < progress_delay then return end

		progress_token = begin_progress("Analyzing " .. (path and path:match("[^/]*$") or "the project"))
	end

	function editor_helper:OnCompileEnd(path--[[#: string | nil]], elapsed--[[#: number]], reason--[[#: string | nil]])
		lsp.EndProgress()

		-- a project that has nothing to start from was not compiled
		if reason ~= "no entry point" then
			lsp.Trace(string.format("compiled %s in %.0fms", path or "the project", elapsed * 1000))
		end
	end
end

do
	-- how long it is quiet before the files of the workspace are looked at for symbols, as what the person opened is looked at first
	local index_delay = tonumber(os.getenv("NATTLUA_LSP_INDEX_DELAY") or "") or 0.5
	local steps = 0
	-- how long a step is, which what is asked for waits for
	local STEP_SECONDS = 0.05

	-- the seconds until the server has something to do if it is not asked anything
	function lsp.GetIdleDelay()--[[#: number | nil]]
		if lsp.shutdown_requested then return nil end

		local delay = editor_helper:GetNextRefreshDelay()

		-- what the analysis of the project made is not garbage, looking for some in it is for when it is done
		if editor_helper.HasGarbage and editor_helper.ProjectState ~= "running" then return 0 end

		if editor_helper:HasProjectWork() then return 0 end

		if delay then return delay end

		-- the files are looked at one step after the other, once it has been quiet for the first
		if editor_helper:HasSymbolWork() then return steps == 0 and index_delay or 0 end

		return nil
	end

	-- what the server does when it is not asked anything and the person has stopped typing
	function lsp.OnIdle()
		if lsp.shutdown_requested then return end

		if editor_helper:RefreshDirtyFiles() then
			lsp.RequestRefresh()

			return
		end

		if editor_helper.HasGarbage then
			editor_helper:CollectGarbage()

			return
		end

		if editor_helper:HasProjectWork() then
			editor_helper:RefreshProjectFile()

			return
		end

		if editor_helper:HasSymbolWork() then
			steps = steps + 1
			editor_helper:IndexWorkspaceStep(STEP_SECONDS)
		end
	end

	function editor_helper:OnSymbolIndex(files--[[#: number]], seconds--[[#: number]])
		lsp.Trace(string.format("indexed %d files for symbols in %.0fms", files, seconds * 1000))
	end
end

lsp.methods["initialize"] = function(params--[[#: Params]])
	lsp.client_capabilities = params.capabilities or {}
	lsp.SetTrace(params.trace)

	-- what is seen when the server starts, which is before the documents that are open are sent, so that the ones
	-- that are not seen are not looked at
	local visible = params.initializationOptions and params.initializationOptions.visibleUris

	if visible then
		local paths = {}--[[# as List<|string|>]]

		for i, uri in ipairs(visible) do
			paths[i] = to_fs_path(uri)
		end

		editor_helper:SetVisibleFiles(paths)
	end

	if params.workspaceFolders and params.workspaceFolders[1] then
		editor_helper:SetWorkingDirectory(to_fs_path(params.workspaceFolders[1].uri))
	elseif params.rootUri then
		editor_helper:SetWorkingDirectory(to_fs_path(params.rootUri))
	end

	return {
		serverInfo = {name = "NattLua", version = "1.0"},
		capabilities = {
			textDocumentSync = {
				openClose = true,
				change = TextDocumentSyncKind.Full,
			},
			semanticTokensProvider = {
				legend = {
					tokenTypes = token_info.SemanticTokenTypes,
					tokenModifiers = token_info.SemanticTokenModifiers,
				},
				full = {delta = true},
				range = false,
			},
			hoverProvider = true,
			inlayHintProvider = true,
			definitionProvider = true,
			renameProvider = {prepareProvider = true},
			referencesProvider = true,
			completionProvider = {
				resolveProvider = false,
				triggerCharacters = {".", ":"},
			},
			--[[codeLensProvider = {
				resolveProvider = true,
			},]]
			documentSymbolProvider = true,
			foldingRangeProvider = true,
			workspaceSymbolProvider = true,
			documentHighlightProvider = true,
			signatureHelpProvider = {
				triggerCharacters = {"(", ","},
			},
			codeActionProvider = {
				codeActionKinds = {"quickfix", "source.fixAll.unusedImports", "source.inferParameterTypes"},
			},
			documentFormattingProvider = true,
		},
	}
end
lsp.methods["initialized"] = function(params--[[#: Params]])
	editor_helper:Initialize()

	-- what the files of the workspace give is looked for when it is quiet, and not when it is asked for
	if not os.getenv("NATTLUA_LSP_NO_INDEX") and editor_helper:GetWorkingDirectory() ~= "./" then
		editor_helper:StartSymbolIndex()
	end

	local watched = (lsp.client_capabilities.workspace or {}).didChangeWatchedFiles

	-- the files of the project are changed by more than the editor: git, a formatter, another editor
	if type(watched) == "table" and watched.dynamicRegistration then
		server_request_id = server_request_id + 1
		lsp.Call{
			id = "nattlua-" .. server_request_id,
			method = "client/registerCapability",
			params = {
				registrations = {
					{
						id = "nattlua-watched-files",
						method = "workspace/didChangeWatchedFiles",
						registerOptions = {watchers = {{globPattern = "**/*.{lua,nlua}"}}},
					},
				},
			},
		}
	end
end
lsp.methods["workspace/didChangeWatchedFiles"] = function(params--[[#: Params]])
	-- 1 is created, 2 is changed and 3 is deleted
	for _, change in ipairs(params.changes) do
		editor_helper:ChangedOnDisk(to_fs_path(change.uri), change.type ~= 2)
	end
end
-- the edit that writes the type of a parameter after it, a comment in a .lua file
local function parameter_annotation_edit(path--[[#: string]], inference--[[#: Inference]])--[[#: {range = LspRange, newText = string}]]
	local position = get_range(editor_helper:GetCode(path), inference.parameter:GetStartStop())["end"]
	return {
		range = {start = position, ["end"] = position},
		newText = parameter_inference.AnnotationText(inference, path:sub(-4) == ".lua"),
	}
end

lsp.methods["textDocument/codeAction"] = function(params--[[#: Params]])
	local actions = {}
	local has_unused = false
	local untyped = {}
	local path = to_fs_path(params.textDocument.uri)

	for _, diagnostic in ipairs(params.context.diagnostics) do
		if diagnostic.message == "argument is untyped" then table.insert(untyped, diagnostic) end

		if diagnostic.tags then
			for _, tag in ipairs(diagnostic.tags) do
				if tag == 1 then
					has_unused = true

					break
				end
			end
		end
	end

	-- a file that can't be read has no code to remove from
	local code = has_unused and editor_helper:GetCurrentContent(path)

	if code then
		local new_code = editor_helper:Format(code, path, {remove_unused = true})

		if new_code ~= code then
			table.insert(
				actions,
				{
					title = "Remove all unused code",
					kind = "source.fixAll.unusedImports",
					edit = {
						changes = {
							[params.textDocument.uri] = {
								{
									range = {
										start = {line = 0, character = 0},
										["end"] = {line = 100000, character = 0},
									},
									newText = new_code,
								},
							},
						},
					},
				}
			)
		end
	end

	-- the kinds that are asked for, all of them when it does not say
	local function asked(kind--[[#: string]])--[[#: boolean]]
		local only = params.context.only

		if not only then return true end

		for _, prefix in ipairs(only) do
			if kind == prefix or kind:sub(1, #prefix + 1) == prefix .. "." then return true end
		end

		return false
	end

	-- inferring is done for a request, not for each move of the cursor (triggerKind 2 is automatic)
	local infer_all = params.context.triggerKind ~= 2 and asked("source.inferParameterTypes")
	local inferences = (
			infer_all or
			untyped[1] and
			asked("quickfix")
		) and
		editor_helper:InferParameterTypes(path) or
		{}

	for _, diagnostic in ipairs(untyped) do
		for _, inference in ipairs(inferences) do
			local start = get_range(editor_helper:GetCode(path), inference.parameter:GetStartStop()).start

			if
				inference.type and
				start.line == diagnostic.range.start.line and
				start.character == diagnostic.range.start.character
			then
				table.insert(
					actions,
					{
						title = "Annotate " .. inference.name .. " as " .. parameter_inference.TypeToString(inference.type),
						kind = "quickfix",
						diagnostics = {diagnostic},
						isPreferred = true,
						edit = {changes = {[params.textDocument.uri] = {parameter_annotation_edit(path, inference)}}},
					}
				)

				break
			end
		end
	end

	if infer_all then
		local edits = {}

		for _, inference in ipairs(inferences) do
			if inference.type then table.insert(edits, parameter_annotation_edit(path, inference)) end
		end

		if edits[1] then
			table.insert(
				actions,
				{
					title = "Infer the types of untyped parameters (" .. #edits .. ")",
					kind = "source.inferParameterTypes",
					edit = {changes = {[params.textDocument.uri] = edits}},
				}
			)
		end
	end

	return actions
end
lsp.methods["nattlua/format"] = function(params--[[#: Params]])
	local path = to_fs_path(params.textDocument.uri)
	local code = editor_helper:Format(params.code, path)

	if not code then error("could not format " .. path) end

	return {
		code = b64.encode(code),
	}
end
lsp.methods["textDocument/formatting"] = function(params--[[#: Params]])
	local path = to_fs_path(params.textDocument.uri)
	local code = editor_helper:GetCurrentContent(path)

	if not code then return {} end

	local new_code = editor_helper:Format(code, path)

	if new_code and new_code ~= code then
		return {
			{
				range = {
					start = {line = 0, character = 0},
					["end"] = {line = 100000, character = 0},
				},
				newText = new_code,
			},
		}
	end

	return {}
end
-- the server is asked to shut down, after which it only waits for exit
lsp.shutdown_requested = false--[[# as boolean]]
lsp.methods["shutdown"] = function(params--[[#: Params]])
	lsp.shutdown_requested = true
	-- the answer is null
	return json.null
end

-- what ends the process is told by whatever runs the server, as a test that calls the methods is not
-- to be ended by it
function lsp.OnExit(code--[[#: number]]) end

lsp.methods["exit"] = function(params--[[#: Params]])
	-- 0 if the server was asked to shut down before, and 1 if not
	lsp.OnExit(lsp.shutdown_requested and 0 or 1)
end
lsp.methods["textDocument/semanticTokens/full"] = function(params--[[#: Params]])
	local path = to_fs_path(params.textDocument.uri)
	return build_semantic_tokens_full(path)
end
lsp.methods["textDocument/semanticTokens/full/delta"] = function(params--[[#: Params]])
	local path = to_fs_path(params.textDocument.uri)
	return build_semantic_tokens_delta(path, params.previousResultId)
end
lsp.methods["$/cancelRequest"] = function(params--[[#: Params]])
	if params and params.id ~= nil then lsp.CancelRequest(params.id) end
end
lsp.methods["workspace/didChangeConfiguration"] = function(params--[[#: Params]])
	if params.settings and params.settings.nattlua then
		editor_helper:SetWorkspaceConfig(params.settings.nattlua)
	end
end
lsp.methods["nattlua/visibleEditors"] = function(params--[[#: Params]])
	local paths = {}--[[# as List<|string|>]]

	if params and params.uris then
		for i, uri in ipairs(params.uris) do
			paths[i] = to_fs_path(uri)
		end
	end

	local newly_visible = editor_helper:SetVisibleFiles(paths)

	for _, path in ipairs(newly_visible) do
		-- the documents that are shown when the server starts are opened before the server is told what is
		-- shown, and were compiled when they were opened
		if
			editor_helper.OpenFiles[path] and
			not editor_helper:IsLightLspMode(path) and
			not editor_helper:IsCompiledAsItself(path)
		then
			editor_helper:MarkDue(path)
		end
	end
end
lsp.methods["textDocument/didOpen"] = function(params--[[#: Params]])
	local path = to_fs_path(params.textDocument.uri)
	editor_helper:SetFileVersion(path, params.textDocument.version)
	editor_helper:OpenFile(path, params.textDocument.text, false)

	if editor_helper:ShouldRecompileOnOpen(path) and not editor_helper:IsLightLspMode(path) then
		editor_helper:MarkDue(path)
	end
end
lsp.methods["textDocument/didClose"] = function(params--[[#: Params]])
	local path = to_fs_path(params.textDocument.uri)
	clear_semantic_tokens(path)
	editor_helper:CloseFile(path)
end
lsp.methods["textDocument/didChange"] = function(params--[[#: Params]])
	local path = to_fs_path(params.textDocument.uri)
	editor_helper:SetFileVersion(path, params.textDocument.version)
	-- every change is the whole text, and they are applied in order
	editor_helper:UpdateFile(path, params.contentChanges[#params.contentChanges].text)
end
lsp.methods["textDocument/didSave"] = function(params--[[#: Params]])
	editor_helper:SaveFile(to_fs_path(params.textDocument.uri))
end
lsp.methods["textDocument/references"] = function(params--[[#: Params]])
	local path = to_fs_path(params.textDocument.uri)

	if not editor_helper:EnsureAnalyzed(path) then return {} end

	local line, character = byte_position(path, params.position)
	local include_declaration = not (params.context and params.context.includeDeclaration == false)
	local items = editor_helper:GetReferences(path, line, character, include_declaration)

	local result = {}

	for k, item in pairs(items) do
		local start, stop
		local source_path

		if item.is_token then
			start, stop = item.start, item.stop
			source_path = assert(item.parent):GetCode():GetName()
		else
			start, stop = item:GetStartStop()
			source_path = item:GetSourcePath()
		end

		source_path = source_path or path
		local fs_path = to_fs_path(source_path)
		local lsp_path = to_lsp_path(source_path)

		-- what is in code that is not a file of the workspace, like the definitions of what is built in, is
		-- not somewhere to go to
		if editor_helper:IsLoaded(fs_path) then
			table.insert(
				result,
				{
					uri = lsp_path,
					range = get_range(editor_helper:GetCode(fs_path), start, stop),
				}
			)
		end
	end

	return result
end

do
	local item_kind = {
		text = 1, -- Plain text
		method = 2, -- obj:method()
		["function"] = 3, -- function()
		constructor = 4, -- new Class()
		field = 5, -- obj.field (simple field)
		variable = 6, -- local var
		class = 7, -- class definition
		interface = 8, -- interface
		module = 9, -- module/namespace
		property = 10, -- obj.property (complex property)
		unit = 11, -- measurement unit
		value = 12, -- literal value
		enum = 13, -- enum type
		keyword = 14, -- language keyword
		snippet = 15, -- code snippet
		color = 16, -- color value
		file = 17, -- file reference
		reference = 18, -- reference to something
		folder = 19, -- folder reference
		enum_member = 20, -- enum.MEMBER
		constant = 21, -- CONSTANT value
		struct = 22, -- struct type
		event = 23, -- event
		operator = 24, -- operator
		type_parameter = 25, -- generic type parameter
	}
	lsp.methods["textDocument/completion"] = function(params--[[#: Params]])
		local path = to_fs_path(params.textDocument.uri)

		-- the text that is being written is often something that can not be read, which is not a reason to give
		-- nothing: what the text said before it is what is known
		if not editor_helper:EnsureAnswerable(path) and not editor_helper:IsLoaded(path) then
			return {isIncomplete = false, items = {}}
		end

		local line, character = byte_position(path, params.position)
		local keyvalues, data = editor_helper:GetKeyValuesForCompletion(path, line, character)
		local items = {}

		if keyvalues then
			for key, data in pairs(keyvalues) do
				local kind = "property"
				local key = key
				local val = data.val
				local t = type(data.obj) == "string" and data.obj or data.obj.Type

				if t == "function" then
					kind = "function"
				elseif t == "table" then
					kind = "struct"
				elseif t == "keyword" then
					kind = "keyword"
				elseif t == "upvalue" then
					kind = "variable"
					val = "upvalue"
				end

				local item = {label = key, detail = val, kind = assert(item_kind[kind])}

				-- If key is numeric, use textEdit to replace with bracket notation
				if tonumber(key) then item.label = "[" .. key .. "]" end

				table.insert(items, item)
			end
		end

		return {isIncomplete = false, items = items}
	end
end

lsp.methods["textDocument/inlayHint"] = function(params--[[#: Params]])
	local path = to_fs_path(params.textDocument.uri)

	if not editor_helper:IsAnalyzed(path) or not editor_helper:EnsureAnswerable(path, true) then
		return {}
	end

	local result = {}
	local start_line, start_character = compiled_position(path, params.range.start)
	local stop_line, stop_character = compiled_position(path, params.range["end"])

	for _, hint in ipairs(
		editor_helper:GetInlayHints(path, start_line + 1, start_character + 1, stop_line + 1, stop_character + 1)
	) do
		local range, exact = get_range(editor_helper:GetCode(path), hint.start, hint.stop)

		if exact then
			table.insert(
				result,
				{
					type = 1, -- type
					label = ": " .. hint.label:gsub("%s+", " "),
					position = range["end"],
				}
			)
		end
	end

	return result
end

do
	local symbol_kind = {
		File = 1,
		Module = 2,
		Namespace = 3,
		Package = 4,
		Class = 5,
		Method = 6,
		Property = 7,
		Field = 8,
		Constructor = 9,
		Enum = 10,
		Interface = 11,
		Function = 12,
		Variable = 13,
		Constant = 14,
		String = 15,
		Number = 16,
		Boolean = 17,
		Array = 18,
		Object = 19,
		Key = 20,
		Null = 21,
		EnumMember = 22,
		Struct = 23,
		Event = 24,
		Operator = 25,
		TypeParameter = 26,
	}

	local function translate(node--[[#: LspNode]], path--[[#: string]])--[[#: nil]]
		if node.name == nil or tostring(node.name):match("^%s*$") then
			node.name = "<anonymous>"
		end

		node.kind = symbol_kind[node.kind] or node.kind
		local code = editor_helper:GetCode(path)

		-- the ranges are made with characters in bytes
		if node.range then node.range = current_range(path, code, node.range) end

		if node.selectionRange then node.selectionRange = current_range(path, code, node.selectionRange) end

		if node.children then
			for _, child in ipairs(node.children) do
				translate(child, path)
			end
		end
	end

	-- the symbols of all of the files of the workspace that are like what is looked for
	lsp.methods["workspace/symbol"] = function(params--[[#: Params]])
		local symbols = {}

		for _, symbol in ipairs(editor_helper:GetWorkspaceSymbols(params.query or "")) do
			table.insert(
				symbols,
				{
					name = symbol.name,
					kind = symbol_kind[symbol.kind] or symbol_kind.Variable,
					containerName = symbol.container,
					location = {uri = to_lsp_path(symbol.path), range = symbol.range},
				}
			)
		end

		return symbols
	end
	lsp.methods["textDocument/foldingRange"] = function(params--[[#: Params]])
		local path = to_fs_path(params.textDocument.uri)

		if not editor_helper:EnsureReadable(path) then return {} end

		local folds = editor_helper:GetFoldingRanges(path)

		for _, fold in ipairs(folds) do
			local range = editor_helper:ToCurrentRange(
				path,
				{
					start = {line = fold.startLine, character = 0},
					["end"] = {line = fold.endLine, character = 1},
				}
			)
			fold.startLine = range.start.line
			fold.endLine = range["end"].line
		end

		return folds
	end
	lsp.methods["textDocument/documentSymbol"] = function(params--[[#: Params]])
		local path = to_fs_path(params.textDocument.uri)

		if not editor_helper:EnsureReadable(path) then return {} end

		local nodes = editor_helper:GetSymbolTree(path)

		for _, node in ipairs(nodes) do
			translate(node, path)
		end

		return nodes
	end
end

if false--[[# as boolean]] then
	-- Also implement the resolve method if you want to defer loading the details
	lsp.methods["codeLens/resolve"] = function(params--[[#: Params]])
		-- This can be used to lazily load more detailed information when the user
		-- interacts with the code lens
		return params
	end
	lsp.methods["textDocument/codeLens"] = function(params--[[#: Params]])
		do
			return {}
		end

		local path = to_fs_path(params.textDocument.uri)

		if not editor_helper:IsLoaded(path) then return {} end

		local result = {}

		-- This would be replaced with your actual logic to find block scopes/functions
		for _, item in ipairs(editor_helper:GetScopes(path)) do
			local start, stop = item.statement:GetStartStop()
			local range = get_range(code, start, stop)
			-- Only set the start position for the lens (typically at the beginning of the block)
			range["end"] = range.start
			table.insert(
				result,
				{
					range = range,
					command = {
						title = "📊 View Block Types",
						command = "nattlua.viewBlockTypes",
						arguments = {
							uri = to_lsp_path(path),
							position = range.start,
							scopeId = scope.id, -- Some identifier for the scope
						},
					},
				}
			)
		end

		return result
	end
end

lsp.methods["textDocument/documentHighlight"] = function(params--[[#: Params]])
	local path = to_fs_path(params.textDocument.uri)

	if not editor_helper:IsAnalyzed(path) or not editor_helper:EnsureAnswerable(path, true) then
		return {}
	end

	local line, character, exact = compiled_position(path, params.position)
	local highlights = exact and editor_helper:GetUpvalueHighlightRanges(path, line, character)

	if not highlights then return {} end

	local result = {}

	for i, range_data in ipairs(highlights) do
		local range, exact = range_of_data(editor_helper:GetCode(path), range_data)

		if exact then
			table.insert(result, {
				range = range,
				kind = 1, -- Text
			})
		end
	end

	return result
end
lsp.methods["textDocument/signatureHelp"] = function(params--[[#: Params]])
	local path = to_fs_path(params.textDocument.uri)

	if not editor_helper:EnsureAnswerable(path) then return {} end

	local line, character, exact = compiled_position(path, params.position)
	local result = exact and editor_helper:GetSignatureHelp(path, line, character)
	return result or {signatures = {}, activeSignature = 0, activeParameter = 0}
end
-- what is not a name that can be renamed is told why, as a request that can not be done
local JSONRPC_INVALID_REQUEST = -32600
local JSONRPC_INVALID_PARAMS = -32602

lsp.methods["textDocument/prepareRename"] = function(params--[[#: Params]])
	local fs_path = to_fs_path(params.textDocument.uri)

	if not editor_helper:EnsureAnalyzed(fs_path) then
		return nil, {code = JSONRPC_INVALID_REQUEST, message = "the document is not analyzed"}
	end

	local line, character = byte_position(fs_path, params.position)
	local target, reason = editor_helper:GetRenameTarget(fs_path, line, character)

	if not target then return nil, {code = JSONRPC_INVALID_REQUEST, message = assert(reason)} end

	return {
		range = get_range(editor_helper:GetCode(fs_path), target.start, target.stop),
		placeholder = target.name,
	}
end
lsp.methods["textDocument/rename"] = function(params--[[#: Params]])
	local fs_path = to_fs_path(params.textDocument.uri)

	if not editor_helper:EnsureAnalyzed(fs_path) then return {} end

	local lsp_path = to_lsp_path(params.textDocument.uri)
	local line, character = byte_position(fs_path, params.position)
	-- an editor that does not ask what can be renamed is not given the changes of what can not
	local target, reason = editor_helper:GetRenameTarget(fs_path, line, character)

	if not target then return nil, {code = JSONRPC_INVALID_REQUEST, message = assert(reason)} end

	local invalid = editor_helper:GetInvalidRenameName(target, params.newName)

	if invalid then return nil, {code = JSONRPC_INVALID_PARAMS, message = invalid} end

	local instructions, notes = editor_helper:GetRenameInstructions(fs_path, line, character, params.newName)

	if not instructions then return {} end

	notes = notes or {}
	-- what is generated, the strings and the names that the name is made of, is not as certain as the places that
	-- name it. A client that can ask whether to make these changes is given them to ask about, and one that can not
	-- is not given them
	local workspace_edit = (lsp.client_capabilities.workspace or {}).workspaceEdit or {}
	local can_confirm = workspace_edit.documentChanges and workspace_edit.changeAnnotationSupport
	-- a field is in the files that use it, a variable is in the file that has it
	local files = {}
	local order = {}
	local skipped = {}

	for _, edit in ipairs(instructions) do
		local generated = edit.group == "generated"
		local source = edit.path or fs_path
		local code = editor_helper:GetCode(source)
		local range = get_range(code, edit.start, edit.stop)

		if generated and not can_confirm then
			table.insert(skipped, assert(source:match("[^/]*$")) .. ":" .. (range.start.line + 1))
		else
			local target = edit.path and to_lsp_path(edit.path) or lsp_path

			if not files[target] then
				files[target] = {path = source, edits = {}}
				table.insert(order, target)
			end

			table.insert(
				files[target].edits,
				{range = range, newText = edit.to, annotationId = generated and "generated" or nil}
			)
		end
	end

	if skipped[1] then
		table.sort(skipped)
		local shown = {}

		for i = 1, math.min(#skipped, 5) do
			shown[i] = skipped[i]
		end

		table.insert(
			notes,
			#skipped .. " places that are made of the same string as this name were not renamed: " .. table.concat(shown, ", ") .. (#skipped > #shown and (" and " .. (#skipped - #shown) .. " more") or "")
		)
	end

	for _, note in ipairs(notes) do
		lsp.ShowMessage("warning", "NattLua rename: " .. note)
	end

	if not can_confirm then
		local changes = {}

		for _, target in ipairs(order) do
			changes[target] = assert(files[target]).edits
		end

		return {changes = changes}
	end

	local document_changes = {}
	local has_generated = false

	for _, target in ipairs(order) do
		local file = assert(files[target])

		for _, edit in ipairs(file.edits) do
			if edit.annotationId then has_generated = true end
		end

		table.insert(
			document_changes,
			{
				textDocument = {
					uri = target,
					version = editor_helper.FileVersions[path_normalize(file.path)] or json.null,
				},
				edits = file.edits,
			}
		)
	end

	return {
		documentChanges = document_changes,
		changeAnnotations = has_generated and
			{
				generated = {
					label = "Names that are made of the same string",
					description = "A string and the names that are made with it, like the SetName and GetName of GetSet(\"Name\")",
					needsConfirmation = true,
				},
			} or
			nil,
	}
end
lsp.methods["textDocument/definition"] = function(params--[[#: Params]])
	local path = to_fs_path(params.textDocument.uri)

	if not editor_helper:EnsureAnswerable(path) then return {} end

	local line, character, exact = compiled_position(path, params.position)
	local node = exact and editor_helper:GetDefinition(path, line, character)

	if node and node.GetStartStop then
		local start, stop = node:GetStartStop()
		local source = node:GetSourcePath() or path
		local path = to_fs_path(source)

		-- a path that is not absolute is of the code that comes with the server, like the definitions of
		-- what is built in, which are where the server runs and not in the workspace of the editor
		if
			source:sub(1, 1) ~= "/" and
			not editor_helper.OpenFiles[path_normalize(path)] and
			not fs.is_file(path)
		then
			path = editor_helper:GetServerDirectory() .. "/" .. source
		end

		-- what is defined in code that is not a file is not somewhere to go to
		if not editor_helper.OpenFiles[path_normalize(path)] and not fs.is_file(path) then
			return {}
		end

		-- the file is not opened for this: it would be kept as one that is open, with all of the files that it
		-- imports, for every file that a person goes to the definition in
		return {
			uri = to_lsp_path(path),
			range = get_range(node:GetCode(), start, stop),
		}
	end

	return {}
end
lsp.methods["textDocument/hover"] = function(params--[[#: Params]])
	local path = to_fs_path(params.textDocument.uri)

	if not editor_helper:EnsureAnswerable(path) then return {} end

	local line, character, exact = compiled_position(path, params.position)

	-- what is hovered is written since it was last looked at
	if not exact then return {} end

	local data = editor_helper:GetHover(path, line, character)
	local analyzer = editor_helper:GetAnalyzerOf(path)

	if not data or not data.obj then return {} end

	local code = data.token.parent and data.token.parent:GetCode()

	if not code then return {} end

	-- a token near the cursor is found when the cursor is on whitespace, which should not show anything
	local range = get_range(code, data.token.start, data.token.stop)
	local position = params.position

	if
		position.line < range.start.line or
		position.line > range["end"].line or
		(position.line == range.start.line and position.character < range.start.character) or
		(position.line == range["end"].line and position.character >= range["end"].character)
	then
		return {}
	end

	local obj = data.obj
	-- the variable of the token, and not of the value, which can be the one it was given from (foo = x)
	local upvalue = token_info.FindUpvalue(analyzer, data.token)

	-- a variable has a copy of the unknown number it is declared with (local d = i - 1), which is its own
	if upvalue and obj.Type ~= "upvalue" and obj.DerivedKey then obj = obj:Copy() end

	local text = error_messages.TypeToString(obj, 1000)

	-- an unknown number that is a variable's (t.k = k), which tells it apart from another number
	if not upvalue then
		local identity = obj:GetHashForMutationTracking()

		if type(identity) == "table" and identity.Type == "upvalue" then
			text = text .. " --[[" .. tostring(identity:GetKey()) .. "]]"
		end
	end

	if data.token.type == "letter" and not token_info.IsKeyword(data.token) then
		local kind = ""

		if upvalue then
			kind = upvalue:GetParameterNode() and "(parameter) " or "local "
		end

		text = kind .. data.token.value .. ": " .. text
	end

	local markdown = "```lua\n" .. text .. "\n```"

	if with_debug_hover() then
		local function add_code(str--[[#: any]])--[[#: nil]]
			markdown = markdown .. "\n\n```lua\n" .. tostring(str) .. "\n```"
		end

		if upvalue then
			add_code("upvalue:\n\t" .. tostring(upvalue))
			local shadow = upvalue:GetShadow()

			while shadow do
				add_code("shadowed:\n\t" .. tostring(shadow))
				shadow = shadow:GetShadow()
			end

			if upvalue.mutator:HasMutations() then
				local mutations = "mutations:\n"

				for i, mutation in ipairs(upvalue.mutator:Get() or {}) do
					mutations = mutations .. "\t" .. i .. ":\n"
					mutations = mutations .. "\t\tvalue = " .. tostring(mutation.value) .. "\n"
					mutations = mutations .. "\t\tscope = " .. tostring(mutation.scope) .. "\n"
					mutations = mutations .. "\t\ttracking = " .. tostring(mutation.from_tracking) .. "\n"
				end

				add_code(mutations)
			end
		end

		local types, found_parents, scope = token_info.FindType(analyzer, data.token)
		local associated = "associated types:\n"
		local parents = "parent nodes:\n"

		for _, node in ipairs(found_parents) do
			local min, max = node:GetStartStop()
			parents = parents .. "\t" .. tostring(node) .. " len=" .. tostring(max - min) .. "\n"
			associated = associated .. "\t" .. tostring(node) .. "\n"

			for _, associated_obj in ipairs(analyzer and node_results.GetAssociatedTypes(analyzer, node) or {}) do
				if associated_obj.Type == "table" and scope then
					associated_obj = associated_obj:GetMutatedFromScope(scope)
				end

				associated = associated .. "\t\t" .. tostring(associated_obj) .. "\n"
			end
		end

		add_code(associated)
		add_code(parents)
		add_code("scope:\n\t" .. tostring(scope))
	end

	return {
		contents = {kind = "markdown", value = markdown},
		range = range,
	}
end
lsp.methods["$/setTrace"] = function(params--[[#: Params]])
	lsp.SetTrace(params.value)
end

do
	local MessageType = {error = 1, warning = 2, info = 3, log = 4}

	function lsp.ShowMessage(type--[[#: "error" | "warning" | "info" | "log"]], msg--[[#: string]])
		lsp.Call{
			method = "window/showMessage",
			params = {
				type = assert(MessageType[type]),
				message = msg,
			},
		}
	end

	function lsp.PublishDecorations(path--[[#: string]])
		local highlights = editor_helper:GetHighlightRanges(path)

		if not highlights then return end

		local decorations = {}

		for _, highlight in ipairs(highlights) do
			table.insert(
				decorations,
				{
					range = get_range(editor_helper:GetCode(path), highlight.start, highlight.stop),
					renderOptions = {
						backgroundColor = highlight.backgroundColor,
					},
				}
			)
		end

		lsp.Call{
			method = "nattlua/textDecoration",
			params = {
				uri = to_lsp_path(path),
				decorations = decorations,
			},
		}
	end
end

-- what a request of a document shows of its types is said by the analyzer of the document, which is pushed
-- around the request as the types are not shown while that analyzer analyzes
do
	local analyzer_context = require("nattlua.analyzer.context")
	local timeout = require("nattlua.analyzer.base.timeout")
	local MAX_SECONDS_TO_SHOW_TYPES = 1

	local function pop_and_return(ok--[[#: boolean]], ...--[[#: ...any]])
		analyzer_context:PopCurrentAnalyzer()

		if not ok then error((...), 0) end

		return ...
	end

	for name, method in pairs(lsp.methods) do
		lsp.methods[name] = function(params--[[#: Params]])
			local uri = type(params) == "table" and params.textDocument and params.textDocument.uri
			local analyzer = uri and editor_helper:GetAnalyzerOf(to_fs_path(uri))

			if not analyzer then return method(params) end

			timeout.Restart(analyzer, MAX_SECONDS_TO_SHOW_TYPES)
			analyzer_context:PushCurrentAnalyzer(analyzer)
			return pop_and_return(xpcall(method, debug.traceback, params))
		end
	end
end

do
	-- what is answered with what the documents are now, and what of a document it is made of
	local made_of = {
		["textDocument/hover"] = "types",
		["textDocument/completion"] = "types",
		["textDocument/signatureHelp"] = "types",
		["textDocument/definition"] = "types",
		["textDocument/documentHighlight"] = "types",
		["textDocument/inlayHint"] = "types",
		["textDocument/semanticTokens/full"] = "syntax",
		["textDocument/semanticTokens/full/delta"] = "syntax",
		["textDocument/foldingRange"] = "syntax",
		["textDocument/documentSymbol"] = "syntax",
		["textDocument/formatting"] = "text",
		["nattlua/format"] = "text",
	}--[[# as Map<|string, "types" | "syntax" | "text"|>]]

	-- whether a request can be answered while a document is compiled, without compiling anything for it
	function lsp.CanAnswerNow(method--[[#: string]], params--[[#: Params]])--[[#: boolean]]
		local what = made_of[method]

		if not what then return false end

		if what == "text" then return true end

		local path = to_fs_path(params.textDocument.uri)

		if what == "types" then return editor_helper:IsAnalyzed(path) end

		return editor_helper:IsParsed(path)
	end
end

-- this can be overriden
function lsp.Call(params--[[#: Params]])
	local method = lsp.methods[params.method]

	if method then method(params) end
end

return lsp
