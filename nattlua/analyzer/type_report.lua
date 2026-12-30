--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { TypeReport } = import("~/nattlua/analyzer/forward.lua")]]
--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
-- What the analysis of a program says of how well it is typed, when the config asks for it (type_report): the casts
-- in it and what they do, and the expressions that are any and where that any comes from
local variables = require("nattlua.analyzer.base.variables")
local shared = require("nattlua.types.shared")
local LString = require("nattlua.types.string").LString
local ipairs = _G.ipairs
local pairs = _G.pairs
local assert = _G.assert
local tostring = _G.tostring
local table = _G.table
local math = _G.math
local string = _G.string
--[[#local type CastKind = "any" | "from any" | "narrowing" | "widening" | "unrelated" | "nothing"]]
--[[#type TypeReport = {
	-- what each cast did each time it was analyzed
	casts = Map<|Node, Map<|CastKind, number|>|>,
	-- how many times an expression was analyzed and how many of them it was any
	expressions = Map<|Node, {seen = number, any = number}|>,
	-- what an expression was the last time it was analyzed, which is what its parent is made of when it is analyzed
	last = Map<|Node, TypeObject|>,
	-- the expressions an any is made at, with what it comes from
	sources = Map<|Node, {kind = string, source = string}|>,
}]]
local M = {}

function M.New()--[[#: TypeReport]]
	return {
		casts = {},
		expressions = {},
		last = {},
		sources = {},
	}
end

local function location(node--[[#: Node]])--[[#: string]]
	local name = node:GetCode():GetName():gsub("^@", ""):gsub("^%./", "")
	local data = node:GetCode():SubPosToLineChar(node:GetStartStop())
	return name .. ":" .. data.line_start
end

local function cast_kind(before--[[#: TypeObject]], after--[[#: TypeObject]])--[[#: CastKind]]
	if after.Type == "any" then return "any" end

	if before.Type == "tuple" then before = before:GetFirstValue() or before end

	local to = shared.IsSubsetOf(before, after)
	local from = shared.IsSubsetOf(after, before)

	-- a value that has any in it is a subset of what it is cast to and the other way around, without being it
	if before.Type == "any" or to and from and not shared.Equal(before, after) then return "from any" end

	if to and from then return "nothing" end

	if to then return "widening" end

	if from then return "narrowing" end

	return "unrelated"
end

-- the expressions an expression is made of where an any in them would be its any too
local function made_of(node--[[#: Node]])--[[#: Node | false, Node | false]]
	if
		node.Type == "expression_binary_operator" or
		node.Type == "expression_postfix_call" or
		node.Type == "expression_postfix_expression_index"
	then
		return node.left or false, node.Type == "expression_binary_operator" and node.right or false
	end

	if node.Type == "expression_prefix_operator" then return node.right or false, false end

	return false, false
end

local function type_name(obj--[[#: TypeObject]])--[[#: string]]
	if obj.Type == "table" then
		local name = obj:GetName()

		if name and name.Type == "string" and name:IsLiteral() then return tostring(name:GetData()) end
	end

	return obj.Type
end

local function where_any_comes_from(analyzer--[[#: Analyzer]], report--[[#: TypeReport]], node--[[#: Node]])--[[#: {kind = string, source = string} | false]]
	if node:IsExpression() and node:GetToken("as") then
		return {kind = "cast to any", source = location(node)}
	end

	if node.Type == "expression_value" then
		local name = node.value:GetValueString()

		if name == "..." then return {kind = "varargs", source = location(node)} end

		local upvalue = variables.FindLocalUpvalue(analyzer, LString(name))

		if not upvalue then return {kind = "global", source = name} end

		local parameter = upvalue:GetParameterNode()

		-- a local is what it was given, which is where its any comes from
		if not parameter then return false end

		return {kind = "parameter", source = name .. " @ " .. location(parameter)}
	end

	if node.Type == "expression_postfix_call" then
		local callee = node.left and report.last[node.left]

		if callee and callee.Type == "function" then
			local body = callee:GetFunctionBodyNode()
			return {kind = "call", source = body and location(body) or tostring(callee)}
		end

		return {kind = "call", source = location(node)}
	end

	if
		node.Type == "expression_binary_operator" and
		node.right.Type == "expression_value" and
		(
			node.value.sub_type == "." or
			node.value.sub_type == ":"
		)
	then
		local left = report.last[node.left]
		return {
			kind = "field",
			source = (left and type_name(left) or "?") .. node.value.sub_type .. node.right.value:GetValueString(),
		}
	end

	if node.Type == "expression_postfix_expression_index" then
		local left = report.last[node.left]
		return {kind = "field", source = (left and type_name(left) or "?") .. "[]"}
	end

	if node.Type == "expression_binary_operator" or node.Type == "expression_prefix_operator" then
		return {kind = "operator " .. assert(node.value.sub_type), source = location(node)}
	end

	return {kind = node.Type, source = location(node)}
end

-- called with what an expression was before a cast of it and what it is
function M.Record(analyzer--[[#: Analyzer]], node--[[#: Node]], before--[[#: TypeObject]], obj--[[#: TypeObject]])
	local report = assert(analyzer.type_report)

	if node:IsExpression() and node:GetToken("as") and node.type_expression then
		local counts = report.casts[node] or {}
		report.casts[node] = counts
		-- {} as List<|T|> says what the table will have, the table that was made is given the type
		local kind = node.Type == "expression_table" and not node.children[1] and "widening" or cast_kind(before, obj)
		counts[kind] = (counts[kind] or 0) + 1
	end

	local seen = report.expressions[node] or {seen = 0, any = 0}
	report.expressions[node] = seen
	seen.seen = seen.seen + 1

	if obj.Type == "any" then
		seen.any = seen.any + 1

		if not report.sources[node] then
			local a, b = made_of(node)
			local from_a = a and report.last[a]
			local from_b = b and report.last[b]

			if not (from_a and from_a.Type == "any") and not (from_b and from_b.Type == "any") then
				report.sources[node] = where_any_comes_from(analyzer, report, node) or nil
			end
		end
	end

	report.last[node] = obj
end

do
	-- a cast that was analyzed several times is said to be the most telling of what it did
	local function cast_summary(counts--[[#: Map<|CastKind, number|>]])--[[#: CastKind]]
		if counts["any"] then return "any" end

		if counts["unrelated"] then return "unrelated" end

		if counts["from any"] then return "from any" end

		if counts["narrowing"] then return "narrowing" end

		if counts["widening"] then return "widening" end

		return "nothing"
	end

	local function sorted_counts(map--[[#: Map<|string, number|>]])--[[#: List<|{key = string, count = number}|>]]
		local list = {}

		for key, count in pairs(map) do
			table.insert(list, {key = key, count = count})
		end

		table.sort(list, function(a, b)
			if a.count == b.count then return a.key < b.key end

			return a.count > b.count
		end)

		return list
	end

	function M.Print(report--[[#: TypeReport]], write--[[#: function=(string)>()]], limit--[[#: number]])
		local casts_by_kind = {}--[[# as Map<|CastKind, number|>]]
		local casts_by_file = {}--[[# as Map<|string, number|>]]
		local listed = {}--[[# as Map<|CastKind, List<|string|>|>]]
		local cast_count = 0

		for node, counts in pairs(report.casts) do
			local kind = cast_summary(counts)
			cast_count = cast_count + 1
			casts_by_kind[kind] = (casts_by_kind[kind] or 0) + 1

			if kind ~= "widening" and kind ~= "from any" then
				local file = location(node):match("^(.-):%d+$") or "?"
				casts_by_file[file] = (casts_by_file[file] or 0) + 1
				local list = listed[kind] or {}
				listed[kind] = list
				table.insert(list, location(node))
			end
		end

		write("Casts analyzed: " .. cast_count .. "\n")
		write("  to any:     " .. (casts_by_kind["any"] or 0) .. "\n")
		write("  narrowing:  " .. (casts_by_kind["narrowing"] or 0) .. " (says the value is less than it was found to be)\n")
		write("  unrelated:  " .. (casts_by_kind["unrelated"] or 0) .. " (the value was found to be something else)\n")
		write("  from any:   " .. (casts_by_kind["from any"] or 0) .. " (gives a type to a value that was any or had any in it)\n")
		write("  nothing:    " .. (casts_by_kind["nothing"] or 0) .. " (the value already was what it is cast to)\n")
		write("  widening:   " .. (casts_by_kind["widening"] or 0) .. " (says what a value can be later, like {} as List<|T|>)\n")
		write("Files with the most casts that are not widening or from any:\n")

		for i, entry in ipairs(sorted_counts(casts_by_file)) do
			if i > limit then break end

			write(string.format("  %4d %s\n", entry.count, entry.key))
		end

		for _, kind in ipairs{"unrelated", "nothing"} do
			if listed[kind] then
				table.sort(listed[kind])
				write("Casts that are " .. kind .. ":\n")

				for i, loc in ipairs(listed[kind]) do
					if i > limit then
						write("  ... " .. (#listed[kind] - limit) .. " more\n")

						break
					end

					write("  " .. loc .. "\n")
				end
			end
		end

		local total, sometimes, always = 0, 0, 0

		for _, seen in pairs(report.expressions) do
			total = total + 1

			if seen.any == seen.seen then
				always = always + 1
			elseif seen.any > 0 then
				sometimes = sometimes + 1
			end
		end

		write("\nExpressions analyzed: " .. total .. "\n")
		write(
			string.format(
				"  always any:    %d (%.1f%%)\n  sometimes any: %d (%.1f%%)\n",
				always,
				always / math.max(total, 1) * 100,
				sometimes,
				sometimes / math.max(total, 1) * 100
			)
		)
		local by_kind = {}
		local by_source = {}

		for _, source in pairs(report.sources) do
			by_kind[source.kind] = (by_kind[source.kind] or 0) + 1
			local key = source.kind .. ": " .. source.source
			by_source[key] = (by_source[key] or 0) + 1
		end

		write("Where any comes from (expressions that are any but what they are made of is not):\n")

		for _, entry in ipairs(sorted_counts(by_kind)) do
			write(string.format("  %5d %s\n", entry.count, entry.key))
		end

		write("The sources of the most of them:\n")

		for i, entry in ipairs(sorted_counts(by_source)) do
			if i > limit then break end

			write(string.format("  %5d %s\n", entry.count, entry.key))
		end
	end
end

return M
