-- what the protocol says a value is, for the values that the server gives back. A client that follows the
-- protocol is not told more than this, so it is what an answer is checked against
local M = {}

local function describe(value)
	local ok, json = pcall(require, "language_server.json")

	if ok and type(value) == "table" then
		local ok, str = pcall(json.encode, value)

		if ok then return str:sub(1, 300) end
	end

	return tostring(value)
end

local function fail(what, value, level)
	error(what .. ", got: " .. describe(value), (level or 1) + 2)
end

-- the numbers of the protocol are whole numbers of 0 or more
function M.Uinteger(value, what)
	if type(value) ~= "number" or value < 0 or value ~= math.floor(value) then
		fail(what .. " is not a whole number of 0 or more", value)
	end
end

function M.Position(position, what)
	what = what or "position"

	if type(position) ~= "table" then fail(what .. " is not a table", position) end

	M.Uinteger(position.line, what .. ".line")
	M.Uinteger(position.character, what .. ".character")
end

function M.Range(range, what)
	what = what or "range"

	if type(range) ~= "table" then fail(what .. " is not a table", range) end

	M.Position(range.start, what .. ".start")
	M.Position(range["end"], what .. ".end")
	local a, b = range.start, range["end"]

	if a.line > b.line or (a.line == b.line and a.character > b.character) then
		fail(what .. " ends before it starts", range)
	end
end

function M.Uri(uri, what)
	if type(uri) ~= "string" or not uri:find("^file://") then
		fail((what or "uri") .. " is not a file uri", uri)
	end
end

function M.Location(location, what)
	what = what or "location"

	if type(location) ~= "table" then fail(what .. " is not a table", location) end

	M.Uri(location.uri, what .. ".uri")
	M.Range(location.range, what .. ".range")
end

function M.TextEdit(edit, what)
	what = what or "text edit"

	if type(edit) ~= "table" then fail(what .. " is not a table", edit) end

	M.Range(edit.range, what .. ".range")

	if type(edit.newText) ~= "string" then fail(what .. ".newText is not a string", edit) end
end

function M.Diagnostic(diagnostic, what)
	what = what or "diagnostic"

	if type(diagnostic) ~= "table" then fail(what .. " is not a table", diagnostic) end

	M.Range(diagnostic.range, what .. ".range")

	if type(diagnostic.message) ~= "string" then
		fail(what .. ".message is not a string", diagnostic)
	end

	-- 1 error, 2 warning, 3 information, 4 hint
	if diagnostic.severity ~= nil and not (diagnostic.severity >= 1 and diagnostic.severity <= 4) then
		fail(what .. ".severity is not 1 to 4", diagnostic)
	end
end

-- the contents of a hover is a string, or a list of them, or an object with a kind and a value
function M.Hover(hover, what)
	what = what or "hover"

	if type(hover) ~= "table" then fail(what .. " is not a table", hover) end

	local contents = hover.contents

	if type(contents) == "string" then return end

	if type(contents) ~= "table" then fail(what .. ".contents is not a string or a table", hover) end

	if contents.kind ~= nil then
		if contents.kind ~= "plaintext" and contents.kind ~= "markdown" then
			fail(what .. ".contents.kind is not plaintext or markdown", hover)
		end

		if type(contents.value) ~= "string" then
			fail(what .. ".contents.value is not a string", hover)
		end
	end

	if hover.range ~= nil then M.Range(hover.range, what .. ".range") end
end

function M.DocumentSymbol(symbol, what)
	what = what or "symbol"

	if type(symbol) ~= "table" then fail(what .. " is not a table", symbol) end

	if type(symbol.name) ~= "string" or symbol.name == "" then
		fail(what .. ".name is not a string with something in it", symbol)
	end

	M.Uinteger(symbol.kind, what .. ".kind")

	if symbol.kind < 1 or symbol.kind > 26 then fail(what .. ".kind is not 1 to 26", symbol) end

	M.Range(symbol.range, what .. ".range")
	M.Range(symbol.selectionRange, what .. ".selectionRange")
	local r, s = symbol.range, symbol.selectionRange

	-- the name is in the range of the symbol
	local starts_before = r.start.line < s.start.line or
		(
			r.start.line == s.start.line and
			r.start.character <= s.start.character
		)
	local ends_after = r["end"].line > s["end"].line or
		(
			r["end"].line == s["end"].line and
			r["end"].character >= s["end"].character
		)

	if not (starts_before and ends_after) then
		fail(what .. ".selectionRange is not in .range", symbol)
	end

	for i, child in ipairs(symbol.children or {}) do
		M.DocumentSymbol(child, what .. ".children[" .. i .. "]")
	end
end

function M.CompletionItem(item, what)
	what = what or "completion item"

	if type(item) ~= "table" then fail(what .. " is not a table", item) end

	if type(item.label) ~= "string" or item.label == "" then
		fail(what .. ".label is not a string with something in it", item)
	end

	if item.kind ~= nil and not (item.kind >= 1 and item.kind <= 25) then
		fail(what .. ".kind is not 1 to 25", item)
	end
end

-- an answer that is an error, which has a code and a message
function M.ResponseError(err, what)
	what = what or "error"

	if type(err) ~= "table" then fail(what .. " is not a table", err) end

	if type(err.code) ~= "number" then fail(what .. ".code is not a number", err) end

	if type(err.message) ~= "string" then fail(what .. ".message is not a string", err) end
end

-- the lines of a text, without the line breaks
local function split_lines(text)
	local lines = {}

	for line in (text .. "\n"):gmatch("(.-)\n") do
		table.insert(lines, line)
	end

	return lines
end

-- how many bytes of the line are before a character, which counts utf-16 code units like an editor does
local function bytes_before(line, character)
	local units = 0
	local byte = 1

	while byte <= #line and units < character do
		local c = line:byte(byte)
		local length = c < 0x80 and 1 or c < 0xE0 and 2 or c < 0xF0 and 3 or 4
		-- a character above 0xFFFF is two units
		units = units + (length == 4 and 2 or 1)
		byte = byte + length
	end

	return byte - 1
end

-- the position, as an editor counts it, of the place in the text that is marked with | in the pattern. The
-- pattern is found in the text, so it is what is around the place
function M.PositionOf(text, pattern)
	local marker = pattern:find("|", 1, true)

	if not marker then error("the pattern has no |", 2) end

	local plain = pattern:gsub("|", "")
	local start = text:find(plain, 1, true)

	if not start then error("could not find '" .. plain .. "' in the text", 2) end

	local offset = start + marker - 2
	local before = text:sub(1, offset)
	local line = select(2, before:gsub("\n", ""))
	local line_start = before:match(".*\n()") or 1
	local in_line = text:sub(line_start, offset)
	local units = 0

	-- every character that starts in the line before the place is a unit, or two above 0xFFFF
	local i = 1

	while i <= #in_line do
		local c = in_line:byte(i)
		local length = c < 0x80 and 1 or c < 0xE0 and 2 or c < 0xF0 and 3 or 4
		units = units + (length == 4 and 2 or 1)
		i = i + length
	end

	return {line = line, character = units}
end

-- the text that a range is of
function M.TextOfRange(text, range)
	local lines = split_lines(text)

	local function offset(position)
		local result = 0

		for i = 1, position.line do
			result = result + #(lines[i] or "") + 1
		end

		return result + bytes_before(lines[position.line + 1] or "", position.character)
	end

	return text:sub(offset(range.start) + 1, offset(range["end"]))
end

-- applies the edits to the text, the way an editor does. The positions are lines and characters, with a
-- character that counts utf-16 code units
function M.ApplyEdits(text, edits)
	local lines = split_lines(text)

	local function offset_of(position)
		local offset = 0

		for i = 1, position.line do
			if not lines[i] then return #text end

			offset = offset + #lines[i] + 1
		end

		local line = lines[position.line + 1]

		if not line then return #text end

		return math.min(offset + bytes_before(line, position.character), #text)
	end

	local ordered = {}

	for _, edit in ipairs(edits) do
		table.insert(
			ordered,
			{
				start = offset_of(edit.range.start),
				stop = offset_of(edit.range["end"]),
				text = edit.newText,
			}
		)
	end

	-- from the end, so the places of the edits before are the same
	table.sort(ordered, function(a, b)
		return a.start > b.start
	end)

	for _, edit in ipairs(ordered) do
		text = text:sub(1, edit.start) .. edit.text .. text:sub(edit.stop + 1)
	end

	return text
end

return M
