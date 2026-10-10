--[[HOTRELOAD
	run_test("test/tests/nattlua/code_pointing.lua")
]]
--ANALYZE
local math = _G.math
local table = _G.table
local type = _G.type
local tonumber = _G.tonumber
local tostring = _G.tostring
local error = _G.error
local ipairs = _G.ipairs
local stringx = require("nattlua.other.string")
local ansi = require("nattlua.other.ansi")
local formating = {}
-- set by the functions below, the code that uses them can run between the calls
local is_plain = false--[[# as boolean]]
local is_markdown = false--[[# as boolean]]
local is_color = ansi.is_supported()--[[# as boolean]]

function formating.SetPlain(b--[[#: boolean]])
	is_plain = b
end

function formating.SetMarkdown(b--[[#: boolean]])
	is_markdown = b
end

function formating.SetColor(b--[[#: boolean]])
	is_color = b
end

local function try_to_markdown_link(msg--[[#: string]])
	if msg:sub(1, 1) == "[" then return msg end

	local path, line = msg:match("^([^:]+):(%d+)")

	if path and (path:find("/") or path:find("%.lua") or path:find("%.nlua")) then
		if path:sub(1, 1) == "@" then path = path:sub(2) end

		local link = path

		if line and line ~= "" then link = link .. "#L" .. line end

		return "[" .. msg .. "](" .. link .. ")"
	end

	-- check for at stack traceback: lines and other lines that contains paths
	local out = msg:gsub("([%w%._%-%/]+):(%d+)", function(path, line)
		if path:find("/") or path:find("%.lua") or path:find("%.nlua") then
			return "[" .. path .. ":" .. line .. "](" .. path .. "#L" .. line .. ")"
		end
	end)

	if out ~= msg then return out end

	return msg
end

local assert = _G.assert
local select = _G.select

function formating.QuoteToken(str--[[#: string]])--[[#: string]]
	if is_markdown then return "`" .. str .. "`" end

	if is_plain then return "'" .. str .. "'" end

	return "❲" .. str .. "❳"
end

function formating.QuoteTokens(var--[[#: List<|string|>]])--[[#: string]]
	local str = ""

	for i, v in ipairs(var) do
		str = str .. formating.QuoteToken(v)

		if i == #var - 1 then
			str = str .. " or "
		elseif i ~= #var then
			str = str .. ", "
		end
	end

	return str
end

function formating.LineCharToSubPos(code--[[#: string]], line--[[#: number]], character--[[#: number]])--[[#: number]]
	line = math.max(line, 1)
	character = math.max(character, 1)
	local line_pos = 1--[[# as number]]

	for i = 1, #code do
		local c = code:sub(i, i)

		if line_pos == line then
			local char_pos = 1--[[# as number]]

			for i = i, i + character - 1 do
				local c = code:sub(i, i)

				if c == "\n" or c == "" then return i - 1 end

				if char_pos == character then return i end

				char_pos = char_pos + 1
			end

			return i
		end

		if c == "\n" or c == "" then line_pos = line_pos + 1 end
	end

	return #code
end

do
	local function sub_pos_to_line_char(str--[[#: string]], pos--[[#: number]])--[[#: number, number]]
		local line = 1
		local char = 1

		for i = 1, pos do
			local c = str:sub(i, i)

			if i == pos then return line, char end

			if c == "\n" then
				line = line + 1
				char = 1
			else
				char = char + 1
			end
		end

		return line, char
	end

	function formating.SubPosToLineChar(code--[[#: string]], start--[[#: number]], stop--[[#: number]])
		local line_start, char_start = sub_pos_to_line_char(code, start)
		local line_stop, char_stop = sub_pos_to_line_char(code, stop)
		return {
			character_start = char_start,
			character_stop = char_stop,
			line_start = line_start,
			line_stop = line_stop,
		}
	end
end

do
	--[[#type LineStarts = {code = string, starts = List<|number|>}]]
	-- Where the lines of a text start, for the texts that were asked about last. A text is asked about again and
	-- again by everything that points at it, and a person who types makes a new text every time, so what is kept
	-- is a few of them, and of each only where its lines start and not a place for every character of it
	local CACHE_SIZE = 8
	local recent = {}--[[# as List<|LineStarts|>]]

	local function get_line_starts(code--[[#: string]])--[[#: List<|number|>]]
		for i, entry in ipairs(recent) do
			if entry.code == code then
				-- the one that was asked about is the first
				if i > 1 then
					table.remove(recent, i)
					table.insert(recent, 1, entry)
				end

				return entry.starts
			end
		end

		-- only the lines that have a character in them, there is no line after a line break that ends the text
		local starts = {}--[[# as List<|number|>]]
		local length = #code

		if length > 0 then
			starts[1] = 1
			local init = 1

			while true do
				local newline = code:find("\n", init, true)

				if not newline or newline >= length then break end

				starts[#starts + 1] = newline + 1
				init = newline + 1
			end
		end

		table.insert(recent, 1, {code = code, starts = starts})
		recent[CACHE_SIZE + 1] = nil
		return starts
	end

	-- the number of the line that the position is in
	local function line_of(starts--[[#: List<|number|>]], position--[[#: number]])--[[#: number]]
		local low = 1
		local high = #starts

		while low < high do
			local middle = math.floor((low + high + 1) / 2)

			if (starts[middle]--[[# as number]]) <= position then low = middle else high = middle - 1 end
		end

		return low
	end

	function formating.SubPosToLineCharCached(code--[[#: string]], start--[[#: number]], stop--[[#: number]])
		-- the place in text that has nothing in it is where it would start
		if #code == 0 then
			return {character_start = 1, character_stop = 1, line_start = 1, line_stop = 1}
		end

		start = math.min(math.max(1, start), #code)
		stop = math.min(math.max(1, stop), #code)
		local starts = get_line_starts(code)
		local line_start = line_of(starts, start)
		local line_stop = line_of(starts, stop)
		return {
			character_start = start - (starts[line_start]--[[# as number]]) + 1,
			character_stop = stop - (starts[line_stop]--[[# as number]]) + 1,
			line_start = line_start,
			line_stop = line_stop,
		}
	end

	function formating.LineCharToSubPosCached(code--[[#: string]], line--[[#: number]], character--[[#: number]])--[[#: number]]
		-- there is no place in text that has nothing in it, other than where it would start
		if #code == 0 then return 1 end

		local starts = get_line_starts(code)
		line = math.min(math.max(1, line), #starts)
		-- the line break is a character of the line it ends
		local line_start = starts[line]--[[# as number]]
		local length = (starts[line + 1] or (#code + 1)) - line_start
		character = math.min(math.max(1, character), length)
		return line_start + character - 1
	end
end

do
	function formating.FormatMessage(msg--[[#: string]], ...--[[#: ...(string | List<|string|>)]])
		for i = 1, select("#", ...) do
			local arg = select(i, ...)--[[# as string | List<|string|> or "?"]]

			if type(arg) == "table" then
				arg = formating.QuoteTokens(arg)
			elseif type(arg--[[# as any]]) == "string" then
				if not arg:find("\n", nil, true) then
					arg = formating.QuoteToken(tostring(arg))
				else
					arg = tostring(arg)
				end
			else
				arg = tostring(arg)
			end

			msg = stringx.replace(msg, "$" .. i, arg)
		end

		return msg
	end
end

local SEPARATOR = " | "
local ARROW = "->"
local TAB_WIDTH = (" "):rep(4)
-- Maximum content width (columns).  Source spans beyond this are truncated
-- with ellipsis (preserving the highlighted region); footer message lines
-- beyond this are soft-wrapped at word boundaries.
local MAX_CONTENT_WIDTH = 120
local ELLIPSIS = "..."

-- Soft-wrap `text` into a list of strings each no wider than `max_width`.
-- Breaks at the last space at or before the limit; falls back to a hard
-- break when no space is found in the segment.
local function wrap_text(text--[[#: string]], max_width--[[#: number]])--[[#: List<|string|>]]
	if #text <= max_width then return {text} end

	local result = {}

	while #text > max_width do
		local pos = max_width

		-- Search backward for a space
		while pos > 1 and text:sub(pos, pos) ~= " " do
			pos = pos - 1
		end

		if pos <= 1 then
			-- No space found in this segment; hard-break at the limit
			pos = max_width
		end

		result[#result + 1] = text:sub(1, pos)
		-- Skip leading spaces at the start of the next segment
		local next = pos + 1

		while next <= #text and text:sub(next, next) == " " do
			next = next + 1
		end

		text = text:sub(next)
	end

	if #text > 0 then result[#result + 1] = text end

	return result
end

-- Trim the text surrounding a highlighted span so the total display width
-- stays within MAX_CONTENT_WIDTH.  `before` / `between` / `after` are the
-- three plain-text segments of the source line (gutter NOT included).
-- Returns the three segments, possibly with `...` prepended/appended.
local function truncate_span(before--[[#: string]], between--[[#: string]], after--[[#: string]])
	if #before + #between + #after <= MAX_CONTENT_WIDTH then
		return before, between, after
	end

	-- Keep `between` untouched; divide remaining space evenly for context.
	local space = math.max(0, MAX_CONTENT_WIDTH - #between - 2 * #ELLIPSIS)
	local before_keep = math.ceil(space / 2)
	local after_keep = space - before_keep
	local new_before

	if #before > before_keep + #ELLIPSIS then
		new_before = ELLIPSIS .. before:sub(#before - before_keep + 1)
	else
		new_before = before
	end

	local new_after

	if #after > after_keep + #ELLIPSIS then
		new_after = after:sub(1, after_keep) .. ELLIPSIS
	else
		new_after = after
	end

	return new_before, between, new_after
end

-- ── Syntax highlighting ──────────────────────────────────────────────────────
-- Tokenize str for syntax highlighting.  Uses the NattLua lexer lazily (via
-- pcall) to avoid the circular dependency formating → lexer → token → formating.
-- Returns a list of {start, stop, color} byte-indexed spans (relative to str).
local function get_highlight_spans(str--[[#: string]])
	local Lexer_mod = require("nattlua.lexer.lexer")
	local Code_mod = require("nattlua.code")

	local Lexer_new = Lexer_mod.New
	local Code_new = Code_mod.New

	local ok_tok, tokens = pcall(function()
		return Lexer_new(Code_new(str, "@highlight")):GetTokens()
	end)

	if not (ok_tok--[[# as boolean]]) then return {} end

	local spans = {}

	for _, tk in ipairs(tokens--[[# as any]]) do
		local color
		local t = tk.type

		if t == "letter" and tk.sub_type then
			-- recognised keyword
			color = ansi.bold_bright_cyan
		elseif t == "string" then
			color = ansi.bright_green
		elseif t == "number" then
			color = ansi.bright_yellow
		elseif t == "line_comment" or t == "multiline_comment" or t == "comment_escape" then
			color = ansi.dim
		elseif t == "symbol" then
			color = ansi.bright_blue
		elseif t == "analyzer_debug_code" or t == "parser_debug_code" then
			color = ansi.dim .. ansi.magenta
		end

		if color then
			spans[#spans + 1] = {start = tk.start, stop = tk.stop, color = color}
		end
	end

	return spans
end

-- Given local_str and its highlight spans (byte-indexed), return a list of
-- colored line strings that parallel d.lines (newlines as separators, tabs
-- already expanded to TAB_WIDTH spaces).
local function build_colored_lines(str--[[#: string]], spans--[[#: any]])
	-- Build a flat event list sorted by byte position:
	--   {pos=n, color=string}  → open color at byte n
	--   {pos=n, color=false}   → reset (close) at byte n
	local events = {}--[[# as List<|{pos = number, color = string | false}|>]]

	for _, span in ipairs(spans) do
		events[#events + 1] = {pos = span.start, color = span.color}
		-- reset fires on the byte AFTER the token ends
		events[#events + 1] = {pos = span.stop + 1, color = false}
	end

	table.sort(events, function(a, b)
		return a.pos < b.pos
	end)

	local colored_lines = {}
	local cur_line = {}
	local cur_color = "" -- currently active ANSI code
	local ei = 1 -- event index
	for i = 1, #str do
		-- Fire events at this byte position (multiple spans can start/end here)
		while ei <= #events and (events[ei]--[[# as {pos = number, color = string | false}]]).pos == i do
			local ev = events[ei]--[[# as {pos = number, color = string | false}]]

			if ev.color then
				cur_color = ev.color
				cur_line[#cur_line + 1] = ev.color
			else
				cur_color = ""
				cur_line[#cur_line + 1] = ansi.reset
			end

			ei = ei + 1
		end

		local c = str:sub(i, i)

		if c == "\n" then
			-- Close any open color before the newline so it doesn't bleed
			if cur_color ~= "" then
				cur_line[#cur_line + 1] = ansi.reset
				cur_color = ""
			end

			colored_lines[#colored_lines + 1] = table.concat(cur_line)
			cur_line = {}
		elseif c == "\t" then
			cur_line[#cur_line + 1] = TAB_WIDTH
		else
			cur_line[#cur_line + 1] = c
		end
	end

	-- Flush last line (string without trailing newline)
	if cur_color ~= "" then cur_line[#cur_line + 1] = ansi.reset end

	colored_lines[#colored_lines + 1] = table.concat(cur_line)
	return colored_lines
end

local function calculate_text_positions(
	str--[[#: string]],
	start--[[#: number]],
	stop--[[#: number]],
	context_line_count--[[#: number]]
)
	local local_start = start
	local before
	local after
	local mid = str:sub(start, stop)
	local line_offset = 0
	local line_start = 1
	local line_stop = 1
	local context_start
	local lines = {}
	local line = {}
	local char_start
	local char_stop
	local source_code_char_start
	local source_code_char_stop
	local line_pos = 1
	local source_char_pos = 0

	do
		local line_pos = -1
		before = {}

		for i = start - 1, 1, -1 do
			local c = str:sub(i, i)

			if c == "\n" then line_pos = line_pos + 1 end

			if line_pos == context_line_count then
				context_start = i
				local_start = start - context_start

				for i = 1, context_start do
					if str:byte(i) == 10 then line_offset = line_offset + 1 end
				end

				break
			end

			before[-i + start] = c
		end

		before = table.concat(before):reverse()
	end

	do
		local line_pos = -1
		after = {}

		for i = stop + 1, #str do
			local c = str:sub(i, i)

			if c == "\n" then line_pos = line_pos + 1 end

			if line_pos == context_line_count then break end

			after[i - stop] = c
		end

		after = table.concat(after)
	end

	local local_str = before .. mid .. after
	local local_stop = local_start + (stop - start)

	for i = 1, #local_str do
		local c = local_str:sub(i, i)

		if c ~= "\n" then
			if c == "\t" then
				-- Capture position BEFORE expanding the tab so char_start/stop
				-- point to the first space of the expansion, not the last.
				-- Add 1 to source_char_pos to match the increment below.
				if i == local_start then
					line_start = line_pos
					source_code_char_start = source_char_pos + 1
					char_start = #line + 1
				end

				if i == local_stop then
					line_stop = line_pos
					source_code_char_stop = source_char_pos + 1
					char_stop = #line + #TAB_WIDTH
				end

				for _ = 1, #TAB_WIDTH do
					table.insert(line, " ")
				end
			else
				table.insert(line, c)

				-- Capture position after inserting the char so #line reflects it.
				-- Add 1 to source_char_pos to match the increment below.
				if i == local_start then
					line_start = line_pos
					source_code_char_start = source_char_pos + 1
					char_start = #line
				end

				if i == local_stop then
					line_stop = line_pos
					source_code_char_stop = source_char_pos + 1
					char_stop = #line
				end
			end

			source_char_pos = source_char_pos + 1
		else
			-- Capture position for a newline BEFORE flushing the line buffer,
			-- otherwise #line would be 0 after the flush.
			if i == local_start then
				line_start = line_pos
				source_code_char_start = source_char_pos
				char_start = #line + 1
			end

			if i == local_stop then
				line_stop = line_pos
				source_code_char_stop = source_char_pos
				char_stop = #line
			end
		end

		if c == "\n" or i == #local_str then
			table.insert(lines, table.concat(line))
			line_pos = line_pos + 1
			line = {}
			source_char_pos = 0
		end
	end

	return {
		lines = lines,
		local_str = local_str,
		line_offset = assert(line_offset),
		line_start = assert(line_start),
		line_stop = assert(line_stop),
		char_start = assert(char_start),
		char_stop = assert(char_stop),
		source_code_char_start = assert(source_code_char_start),
		source_code_char_stop = assert(source_code_char_stop),
	}
end

local function clamp(num--[[#: number]], min--[[#: number]], max--[[#: number]])
	return math.min(math.max(num, min), max)
end

function formating.BuildSourceCodePointMessage2(
	code--[[#: string]],
	start--[[#: number]],
	stop--[[#: number]],
	config--[[#: nil | {
		path = nil | string,
		messages = nil | List<|string|>,
		surrounding_line_count = nil | number,
		show_line_numbers = nil | boolean,
		show_box = nil | boolean,
		severity = nil | string, -- "error" | "warning" | "hint"
		level = nil | number, -- diagnostic level, shown in box header
	}]]
)--[[#: string]]
	config = config or {}
	config.surrounding_line_count = config.surrounding_line_count or 3

	if config.show_line_numbers == nil then config.show_line_numbers = true end

	if config.show_box == nil then config.show_box = true end

	start = clamp(start or 1, 1, #code)
	stop = clamp(stop or 1, 1, #code)

	if stop < start then start, stop = stop, start end

	local d = calculate_text_positions(code, start, stop, config.surrounding_line_count)
	local number_length = #tostring(d.line_offset + #d.lines)
	local annotated = {}--[[# as List<|string|>]]
	-- Metadata for color post-processing (unused when is_color is false)
	-- source_line_map[annotated_idx] = {line_idx, gutter_len}
	-- caret_line_set[annotated_idx]  = true
	local source_line_map = {}--[[# as {[number] = any}]]
	local caret_line_set = {}
	local box_bottom_idx = nil
	local right_border_set = {}--[[# as {[number] = true}]] -- ai → true when line needs a right │ border
	local inner_sep_set = {} -- ai → true for inner horizontal separator lines
	local footer_main_set = {}--[[# as {[number] = true}]] -- ai → true for the main error message line
	local footer_trace_set = {}--[[# as {[number] = true}]] -- ai → true for traceback / path lines
	local full_visual_width = 0 -- gutter_len + inner_width; set during box building
	-- this will be replaced later
	if config.show_box then table.insert(annotated, "") end

	for i, line in ipairs(d.lines) do
		local header = config.show_line_numbers == false and
			"" or
			" " .. stringx.pad_left(tostring(i + d.line_offset), number_length, " ") .. SEPARATOR

		if i == d.line_start and i == d.line_stop then
			-- only spans one line
			local before = line:sub(1, d.char_start - 1)
			local between = line:sub(d.char_start, d.char_stop)
			local after = line:sub(d.char_stop + 1, #line)

			if d.char_start > #line then between = between .. "\\n" end

			before, between, after = truncate_span(before, between, after)
			before = header .. before
			table.insert(annotated, before .. between .. after)
			source_line_map[#annotated] = {line_idx = i, gutter_len = #header}
			table.insert(annotated, (" "):rep(#before) .. ("^"):rep(#between))
			caret_line_set[#annotated] = true
		elseif i == d.line_start then
			-- multiple line span, first line
			local before = line:sub(1, d.char_start - 1)
			local after = line:sub(d.char_start, #line)

			-- newline
			if d.char_start > #line then after = "\\n" end

			before = header .. before
			table.insert(annotated, before .. after)
			source_line_map[#annotated] = {line_idx = i, gutter_len = #header}
			table.insert(annotated, (" "):rep(#before) .. ("^"):rep(#after))
			caret_line_set[#annotated] = true
		elseif i == d.line_stop then
			-- multiple line span, last line
			local before = line:sub(1, d.char_stop)
			local after = line:sub(d.char_stop + 1, #line)
			table.insert(annotated, header .. before .. after)
			source_line_map[#annotated] = {line_idx = i, gutter_len = #header}
			table.insert(annotated, (" "):rep(#header) .. ("^"):rep(#before))
			caret_line_set[#annotated] = true
		elseif i > d.line_start and i < d.line_stop then
			-- multiple line span, in between start and stop lines
			local after = line
			table.insert(annotated, header .. after)
			source_line_map[#annotated] = {line_idx = i, gutter_len = #header}
			table.insert(annotated, (" "):rep(#header) .. ("^"):rep(#after))
			caret_line_set[#annotated] = true
		else
			table.insert(annotated, header .. line)
			source_line_map[#annotated] = {line_idx = i, gutter_len = #header}
		end
	end

	local header = config.show_line_numbers == false and
		"" or
		" " .. stringx.pad_left(ARROW, number_length, " ") .. SEPARATOR
	local plain_header = config.show_line_numbers == false and
		"" or
		"  " .. (
			" "
		):rep(number_length) .. SEPARATOR

	if is_markdown then
		local out = ""
		local main_link = nil

		if config.path then
			local path = config.path

			if path:sub(1, 1) == "@" then path = path:sub(2) end

			local line = (d.line_start + d.line_offset)
			local col = d.source_code_char_start
			main_link = "[" .. path .. ":" .. line .. ":" .. col .. "](" .. path .. "#L" .. line .. ")"
			out = out .. main_link .. "\n\n"
		end

		if config.messages then
			for _, msg in ipairs(config.messages) do
				local transformed = try_to_markdown_link(msg--[[# as string]])

				if transformed ~= msg then
					-- if the location is exactly the same as main_link, don't repeat it
					if transformed ~= main_link then
						out = out .. transformed .. "\n\n"
					end
				else
					local label = msg:gsub("^### ", "")

					if main_link then
						local link = main_link:match("%((.-)%)")

						if link then
							out = out .. "[" .. label .. "](" .. link .. ")\n\n"
						else
							out = out .. "**" .. label .. "**\n\n"
						end
					else
						out = out .. "**" .. label .. "**\n\n"
					end
				end
			end
		end

		out = out .. "\n```lua\n" .. table.concat(annotated, "\n"):gsub("\t", TAB_WIDTH):gsub(" +(\n)", "%1"):gsub(" +$", "") .. "\n```\n"
		return out
	end

	-- Collect footer items.
	-- config.path → trace entry; messages: last → main error, rest → trace.
	local footer_items = {}--[[# as List<|{text = string, kind = string}|>]]

	if config.path then
		local path = config.path

		if path:sub(1, 1) == "@" then path = path:sub(2) end

		local msg = path .. ":" .. (d.line_start + d.line_offset) .. ":" .. d.source_code_char_start
		table.insert(footer_items, {text = plain_header .. msg, kind = "trace"})
	end

	if config.messages then
		for i, msg in ipairs(config.messages) do
			local kind = (i == #config.messages) and "main" or "trace"
			local pfx = kind == "main" and header or plain_header
			-- Split multi-line messages: prefix goes on the first line only;
			-- continuation lines get a plain indent equal to the prefix width.
			local cont_pfx = (" "):rep(#pfx)
			local first = true

			for _, line in ipairs(stringx.split(msg, "\n")) do
				local p = first and pfx or cont_pfx
				table.insert(footer_items, {text = p .. line, kind = kind})
				first = false
			end
		end
	end

	if config.show_box then
		-- Compute inner_width from all content (source lines, carets, footer items).
		-- annotated[1] is the box-top placeholder (empty ""), skip it.
		local gutter_len = number_length + #SEPARATOR
		local longest_line = 0

		for i = 2, #annotated do
			if #annotated[i] > longest_line then longest_line = #annotated[i] end
		end

		for _, item in ipairs(footer_items) do
			-- Cap footer item width at MAX_CONTENT_WIDTH so very long messages
			-- don't inflate the box; they will be word-wrapped in color mode.
			local w = math.min(#item.text, gutter_len + MAX_CONTENT_WIDTH)

			if w > longest_line then longest_line = w end
		end

		-- inner_width: visual content cols between gutter and right │ border
		local inner_width = math.max(longest_line - gutter_len, 4)
		-- full_visual_width: gutter + content (right border adds 2 more visual cols)
		full_visual_width = gutter_len + inner_width

		-- Mark all current source/caret lines as needing a right border
		for i = 2, #annotated do
			right_border_set[i] = true
		end

		-- Inner separator: "=" markers replaced by "─" in post-processing
		local sep = (" "):rep(gutter_len) .. ("="):rep(inner_width + 2)
		local has_main, has_trace = false--[[# as boolean]], false--[[# as boolean]]

		for _, item in ipairs(footer_items) do
			if item.kind == "main" then has_main = true else has_trace = true end
		end

		-- Main error → inside box, between two separators
		if has_main then
			table.insert(annotated, sep)
			inner_sep_set[#annotated] = true

			for _, item in ipairs(footer_items) do
				if item.kind == "main" then
					table.insert(annotated, item.text)
					footer_main_set[#annotated] = true
					right_border_set[#annotated] = true
				end
			end
		end

		-- Trace/path items → after second separator
		if (has_trace--[[# as boolean]]) then
			table.insert(annotated, sep)
			inner_sep_set[#annotated] = true

			for _, item in ipairs(footer_items) do
				if item.kind == "trace" then
					table.insert(annotated, item.text)
					footer_trace_set[#annotated] = true
					right_border_set[#annotated] = true
				end
			end
		end

		-- Box top ("_" markers) and box bottom ("-" markers)
		annotated[1] = (" "):rep(gutter_len) .. ("_"):rep(inner_width + 2)
		table.insert(annotated, (" "):rep(gutter_len) .. ("-"):rep(inner_width + 2))
		box_bottom_idx = #annotated
	else
		-- No box: append footer lines directly without borders
		for _, item in ipairs(footer_items) do
			table.insert(annotated, item.text)

			if item.kind == "main" then
				footer_main_set[#annotated] = true
			else
				footer_trace_set[#annotated] = true
			end
		end
	end

	-- ── Color + Unicode post-processing ──────────────────────────────────────
	if is_color and not is_markdown and not is_plain then
		local sev_color = ansi.severity_color(config.severity--[[# as any]])
		local border_color = sev_color
		local spans = get_highlight_spans(d.local_str)
		local colored_lines = build_colored_lines(d.local_str, spans)

		for ai = 1, #annotated do
			local entry = annotated[ai]
			local src = source_line_map[ai]
			local has_border = right_border_set[ai]

			if src then
				-- Source line: replace content after gutter with colored version.
				local gl = src.gutter_len
				local colored = colored_lines[src.line_idx] or entry:sub(gl + 1)
				local li = src.line_idx
				local padding = has_border and math.max(0, full_visual_width - gl - (#entry - gl)) or 0
				local border = has_border and (border_color .. " │" .. ansi.reset) or ""
				-- Split gutter into line-number part + separator for per-part coloring
				local num_part = entry:sub(1, gl - #SEPARATOR)

				if li >= d.line_start and li <= d.line_stop then
					-- Highlighted line: dim line number, color the │, syntax-color content
					local gutter = ansi.dim .. num_part .. ansi.reset .. border_color .. " │ " .. ansi.reset
					annotated[ai] = gutter .. colored .. (" "):rep(padding) .. border
				else
					-- Context line: dim everything
					local gutter = entry:sub(1, gl):gsub(" | $", " │ ")
					annotated[ai] = ansi.dim .. gutter .. colored .. ansi.reset .. (" "):rep(padding) .. border
				end
			elseif caret_line_set[ai] then
				-- Caret line: color "^^^" with severity color
				local spaces, carets = entry:match("^( *)(%^+)")

				if spaces and carets then
					local padding = has_border and math.max(0, full_visual_width - #spaces - #carets) or 0
					local border = has_border and (border_color .. " │" .. ansi.reset) or ""
					annotated[ai] = spaces .. sev_color .. carets .. ansi.reset .. (" "):rep(padding) .. border
				end
			elseif inner_sep_set[ai] then
				-- Inner separator: "===..." → "───..." in border color
				local prefix = entry:match("^( *)")--[[# as string]]
				local n = #entry - #prefix
				annotated[ai] = border_color .. prefix .. ("─"):rep(n) .. ansi.reset
			elseif footer_main_set[ai] then
				-- Main error: bold + severity color, word-wrapped at MAX_CONTENT_WIDTH
				local gl = 1 + number_length + #SEPARATOR
				local gutter = entry:sub(1, gl):gsub("%->", "→ "):gsub(" | $", " │ ")
				local text = entry:sub(gl + 1)
				local cont_indent = (" "):rep(gl)
				local wrapped = wrap_text(text, MAX_CONTENT_WIDTH)
				local rendered = {}

				for j, wline in ipairs(wrapped) do
					local g = j == 1 and gutter or cont_indent
					local padding = has_border and math.max(0, full_visual_width - gl - #wline) or 0
					local border = has_border and (border_color .. " │" .. ansi.reset) or ""
					rendered[j] = sev_color .. ansi.bold .. g .. wline .. ansi.reset .. (
							" "
						):rep(padding) .. border
				end

				annotated[ai] = table.concat(rendered, "\n")
			elseif footer_trace_set[ai] then
				-- Trace/path line: dim, word-wrapped at MAX_CONTENT_WIDTH
				local gl = 2 + number_length + #SEPARATOR
				local gutter = entry:sub(1, gl):gsub("%->", "→ "):gsub(" | $", " │ ")
				local text = entry:sub(gl + 1)
				local cont_indent = (" "):rep(gl)
				local wrapped = wrap_text(text, MAX_CONTENT_WIDTH)
				local rendered = {}

				for j, wline in ipairs(wrapped) do
					local g = j == 1 and gutter or cont_indent
					local padding = has_border and math.max(0, full_visual_width - gl - #wline) or 0
					local border = has_border and (border_color .. " │" .. ansi.reset) or ""
					rendered[j] = ansi.dim .. g .. wline .. ansi.reset .. (" "):rep(padding) .. border
				end

				annotated[ai] = table.concat(rendered, "\n")
			elseif config.show_box and ai == 1 then
				-- Box top: "____..." → ╭ severity_label ────╮
				local prefix = entry:match("^( *)")--[[# as string]]
				local rest = entry:sub(#prefix + 1)
				local n = #rest

				if n >= 2 then
					local sev = config.severity
					local lv = config.level
					local label = ""

					if sev and sev ~= "" then
						label = sev

						if lv then label = label .. " (lvl." .. tostring(lv) .. ")" end

						label = " " .. label .. " "
					end

					local bar_len = math.max(0, n - 2 - #label)
					local left_border = prefix .. "╭"
					local right_border = ("─"):rep(bar_len) .. "╮"

					if label ~= "" then
						annotated[ai] = border_color .. left_border .. ansi.bold .. label .. ansi.reset .. border_color .. right_border .. ansi.reset
					else
						annotated[ai] = border_color .. left_border .. right_border .. ansi.reset
					end
				end
			elseif box_bottom_idx and ai == box_bottom_idx then
				-- Box bottom: "---..." → ╰────╯
				local prefix = entry:match("^( *)")--[[# as string]]
				local n = #entry - #prefix

				if n >= 2 then
					annotated[ai] = border_color .. prefix .. "╰" .. ("─"):rep(n - 2) .. "╯" .. ansi.reset
				end
			end
		end
	end

	return table.concat(annotated, "\n"):gsub("\t", TAB_WIDTH)
end

function formating.BuildSourceCodePointMessage(
	lua_code--[[#: string]],
	path--[[#: nil | string]],
	msg--[[#: string]],
	start--[[#: number]],
	stop--[[#: number]],
	line_context--[[#: number | nil]]
)
	line_context = line_context or 4
	return formating.BuildSourceCodePointMessage2(
		lua_code,
		start,
		stop,
		{
			path = path,
			messages = {msg},
			surrounding_line_count = line_context,
		}
	)
end

return formating
