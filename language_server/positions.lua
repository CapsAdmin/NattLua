--ANALYZE
-- An editor counts the characters of a line in utf-16 code units, as the protocol says if nothing else was
-- agreed on, and the code is counted in bytes. A character that is more than a byte, like an å or an
-- emoji, is one unit or two (above 0xFFFF) and 2 to 4 bytes
local positions = {}
local string_byte = string.byte
local string_find = string.find
local string_sub = string.sub
local table_insert = table.insert
--[[#type Cache = {text = string, starts = List<|number|>, ascii = boolean}]]
-- the last texts that were looked at, as a text is asked about again and again by what is in it
local cache = {}--[[# as List<|Cache|>]]
local CACHE_SIZE = 4

local function get(text--[[#: string]])--[[#: Cache]]
	for i, entry in ipairs(cache) do
		if entry.text == text then
			-- the one that was used is the first
			if i > 1 then
				table.remove(cache, i)
				table_insert(cache, 1, entry)
			end

			return entry
		end
	end

	local starts = {1}--[[# as List<|number|>]]
	local init = 1

	while true do
		local newline = string_find(text, "\n", init, true)

		if not newline then break end

		table_insert(starts, newline + 1)
		init = newline + 1
	end

	local entry = {text = text, starts = starts, ascii = not string_find(text, "[\128-\255]")}
	table_insert(cache, 1, entry)
	cache[CACHE_SIZE + 1] = nil
	return entry
end

-- how many units a string is in utf-16
local function units_of(text--[[#: string]], from--[[#: number]], to--[[#: number]])--[[#: number]]
	local units = 0
	local i = from

	while i <= to do
		local byte = string_byte(text, i)

		if byte < 0x80 then
			i = i + 1
			units = units + 1
		elseif byte < 0xE0 then
			i = i + 2
			units = units + 1
		elseif byte < 0xF0 then
			i = i + 3
			units = units + 1
		else
			-- above 0xFFFF it is a pair of units
			i = i + 4
			units = units + 2
		end
	end

	return units
end

-- the line is from 0, the column in bytes is from 0: gives the column in units
function positions.ByteToUnit(text--[[#: string]], line--[[#: number]], column--[[#: number]])--[[#: number]]
	local entry = get(text)

	if entry.ascii then return column end

	local start = entry.starts[line + 1]

	if not start then return column end

	return units_of(text, start, math.min(start + column - 1, #text))
end

-- the line is from 0, the column in units is from 0: gives the column in bytes
function positions.UnitToByte(text--[[#: string]], line--[[#: number]], column--[[#: number]])--[[#: number]]
	local entry = get(text)

	if entry.ascii then return column end

	local start = entry.starts[line + 1]

	if not start then return column end

	local units = 0
	local i = start

	-- up to the end of the line, a column after it is the end of it
	while units < column and i <= #text do
		local byte = string_byte(text, i)

		if byte == 10 then break end

		if byte < 0x80 then
			i = i + 1
			units = units + 1
		elseif byte < 0xE0 then
			i = i + 2
			units = units + 1
		elseif byte < 0xF0 then
			i = i + 3
			units = units + 1
		else
			i = i + 4
			units = units + 2
		end
	end

	return i - start
end

-- the text of a line, which is from 0, without the line break
function positions.Line(text--[[#: string]], line--[[#: number]])--[[#: string]]
	local entry = get(text)
	local start = entry.starts[line + 1]

	if not start then return "" end

	local next_start = entry.starts[line + 2]

	if not next_start then return string_sub(text, start) end

	return string_sub(text, start, next_start - 2)
end

-- a position {line, character} with the character in bytes, to one with it in units
function positions.PositionToUnits(text--[[#: string]], position--[[#: {line = number, character = number}]])
	return {
		line = position.line,
		character = positions.ByteToUnit(text, position.line, position.character),
	}
end

function positions.PositionToBytes(text--[[#: string]], position--[[#: {line = number, character = number}]])
	return {
		line = position.line,
		character = positions.UnitToByte(text, position.line, position.character),
	}
end

function positions.RangeToUnits(
	text--[[#: string]],
	range--[[#: {start = {line = number, character = number}, ["end"] = {line = number, character = number}}]]
)
	return {
		start = positions.PositionToUnits(text, range.start),
		["end"] = positions.PositionToUnits(text, range["end"]),
	}
end

-- how many units a string is
function positions.Units(text--[[#: string]])--[[#: number]]
	if not string_find(text, "[\128-\255]") then return #text end

	return units_of(text, 1, #text)
end

return positions
