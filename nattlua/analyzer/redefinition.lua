-- a file that is analyzed again on its own makes new tables for its classes, and the rest of the project was made with the ones
-- from before. These are the same classes, so the ones from before are given what the new ones are
local redefinition = {}
--[[#local type { Analyzer } = import("~/nattlua/analyzer/forward.lua")]]
--[[#local type { TypeObject, TTable } = import("~/nattlua/types/type_object.lua")]]
--[[#local type { TTuple } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { LexicalScope } = import("~/nattlua/analyzer/forward.lua")]]
--[[#local type { RootNode } = import("~/nattlua/parser/node.lua")]]
local ipairs = _G.ipairs
local pairs = _G.pairs
local setmetatable = _G.setmetatable
local table_insert = _G.table.insert
local tostring = _G.tostring
local context = require("nattlua.analyzer.context")
--[[#type redefinition.Redefined = {
	-- the name of its code
	name = string,
	-- the variables of the file, by their names and in the order they are declared
	variables = {[string] = List<|TypeObject|>},
	-- what requiring it gives
	module = TypeObject | nil,
	-- what that was called with, when it is a function that is given a class for its methods
	input = TTuple | nil,
}]]
-- the tables that were made in place of a table, each time its file was analyzed again, as some are still used by what was
-- analyzed then. The ones that are not are let go of
local definitions = setmetatable({}, {__mode = "k"})--[[# as Map<|TTable, Map<|TTable, true|>|>]]
local redefine--[[#: function=(TypeObject | nil, TypeObject | nil, redefinition.Redefined, redefinition.Redefined)>(nil)]]
redefine = function(
	old--[[#: TypeObject | nil]],
	new--[[#: TypeObject | nil]],
	before--[[#: redefinition.Redefined]],
	after--[[#: redefinition.Redefined]]
)--[[#: nil]]
	if not old or not new or old == new then return end

	-- what is only declared in the file is said by another file, which it still is
	if new.Type == "deferred" and not new:IsResolved() then
		new:SetReference(old)
		return
	end

	if old.Type ~= "table" or new.Type ~= "table" or new.Redefines then return end

	-- a value of a type is not the type
	if old.is_value_of_type or new.is_value_of_type then return end

	-- what a table has is of the last time it was made, and the one that all of them are in place of is the first
	old = old.Redefines or old

	-- the types of something else that a variable of the file is, like an import
	if old == new or old.Data == new.Data then return end

	-- the methods that other files give the class
	for _, kv in ipairs(old:GetData()) do
		local val = kv.val

		if val.Type == "function" then
			local body = val:GetFunctionBodyNode()
			local name = body and body:GetCode():GetName()

			if
				name and
				name ~= before.name and
				name ~= after.name and
				not new:FindKeyValExact(kv.key)
			then
				new:Set(kv.key, val, true)
			end
		end
	end

	local fields = {}--[[# as List<|{TypeObject, TypeObject}|>]]

	for _, kv in ipairs(new:GetData()) do
		local old_kv = old:FindKeyValExact(kv.key)

		if old_kv then table_insert(fields, {old_kv.val, kv.val}) end
	end

	local made = definitions[old] or setmetatable({}, {__mode = "k"})--[[# as Map<|TTable, true|>]]

	for earlier in pairs(made) do
		earlier:TakeDefinition(new, old)
	end

	old:TakeDefinition(new, old)
	made[new] = true
	definitions[old] = made

	-- the types that it has are made again too
	for _, field in ipairs(fields) do
		redefine(field[1], field[2], before, after)
	end

	redefine(old:GetSelfArgument() or nil, new:GetSelfArgument() or nil, before, after)
end

local environments = {"runtime", "typesystem"}--[[# as List<|"runtime" | "typesystem"|>]]

-- what a file that was analyzed is, for when it is analyzed again. What it gives is what the others have of it, if they do
function redefinition.Remember(
	analyzer--[[#: Analyzer]],
	root--[[#: RootNode]],
	module--[[#: TypeObject | nil]]
)--[[#: redefinition.Redefined]]
	local scope = assert(analyzer.module_scopes[root], "the file was not analyzed")
	local variables = {}--[[# as {[string] = List<|TypeObject|>}]]

	for _, env in ipairs(environments) do
		for _, upvalue in ipairs(scope:GetUpvalues(env)) do
			local key = env .. " " .. tostring(upvalue:GetKey())
			variables[key] = variables[key] or {}
			table_insert(variables[key], upvalue:GetValue())
		end
	end

	module = module or analyzer.analyzed_root_statements[root]
	module = module and module:GetFirstValue() or nil
	return {
		name = root:GetCode():GetName(),
		variables = variables,
		module = module,
		input = module and analyzer.reference_inputs[module] or nil,
	}
end

-- the variables of the file are in place of what they were before, which is done before its functions are analyzed
function redefinition.Apply(
	analyzer--[[#: Analyzer]],
	before--[[#: redefinition.Redefined]],
	after--[[#: redefinition.Redefined]]
)--[[#: nil]]
	for key, values in pairs(after.variables) do
		for i, value in ipairs(values) do
			local earlier = before.variables[key]
			redefine(earlier and earlier[i], value, before, after)
		end
	end

	redefine(before.module, after.module, before, after)
	local module, input = after.module, before.input

	if module and input and module.Type == "function" then
		context:PushCurrentAnalyzer(analyzer)
		analyzer:Call(module, input, assert(module:GetFunctionBodyNode()))
		context:PopCurrentAnalyzer()
	end
end

-- an analysis that another one is in place of is only kept by what it left in what other files made: the scopes of the calls
-- to their functions, and what it wrote to or read of their tables and variables. What it made itself stays as it is, as
-- some of it can still be used
function redefinition.Release(analyzer--[[#: Analyzer]])--[[#: nil]]
	local left_behind = analyzer.left_behind

	if not left_behind then return end

	local scopes = {}--[[# as Map<|LexicalScope, boolean|>]]

	for _, scope in pairs(analyzer.module_scopes) do
		scopes[scope] = true
	end

	local callees = {}--[[# as Map<|LexicalScope, boolean|>]]

	for _, scope in ipairs(left_behind.calls) do
		local parent = scope:GetParent()

		if parent and not scopes[scope:GetRoot()] then
			scopes[scope] = true
			callees[parent] = true
		end
	end

	local function is_of_analysis(scope--[[#: LexicalScope]])--[[#: boolean]]
		for _, around in ipairs(scope.ParentList) do
			if scopes[around] then return true end
		end

		return false
	end

	for scope in pairs(callees) do
		local kept = {}--[[# as List<|LexicalScope|>]]

		for _, child in ipairs(scope:GetChildren()) do
			if not scopes[child] then table_insert(kept, child) end
		end

		scope:SetChildren(kept)
	end

	for obj in pairs(left_behind.written) do
		local made_in = obj.Type == "table" and obj:GetCreationScope() or obj.Type == "upvalue" and obj:GetScope()

		-- a copy of a type is not known to be made anywhere
		if not made_in or not is_of_analysis(made_in) then
			obj.mutator:RemoveScopes(is_of_analysis)
		end
	end

	analyzer.left_behind = false
end

return redefinition
