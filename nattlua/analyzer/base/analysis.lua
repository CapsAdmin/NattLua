--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]

--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]

--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]

--[[#local type { TFunction } = import("~/nattlua/types/function.lua")]]
local assert = _G.assert
local ipairs = ipairs
local debug = debug
local io = io
local control_flow = require("nattlua.analyzer.control_flow")
local error_handling = require("nattlua.analyzer.base.error_handling")
local scopes = require("nattlua.analyzer.base.scopes")
local variables = require("nattlua.analyzer.base.variables")
local environment = require("nattlua.analyzer.base.environment")
local LString = require("nattlua.types.string").LString
local Tuple = require("nattlua.types.tuple").Tuple
local Nil = require("nattlua.types.symbol").Nil
local Union = require("nattlua.types.union").Union
local Any = require("nattlua.types.any").Any
local context = require("nattlua.analyzer.context")
local path_util = require("nattlua.other.path")
local table = _G.table
local table_insert = table.insert
local math = _G.math
local current_environment = require("nattlua.analyzer.base.current_environment")
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local outside_assignments = require("nattlua.analyzer.outside_assignments")
local type_values = require("nattlua.analyzer.type_values")
local analysis = {}

function analysis.AnalyzeRootStatement(
	self--[[#: Analyzer]],
	statement--[[#: Nodes["statement_root"] ]],
	a--[[#: TypeObject | nil]],
	b--[[#: TypeObject | nil]],
	c--[[#: TypeObject | nil]],
	d--[[#: TypeObject | nil]],
	e--[[#: TypeObject | nil]],
	f--[[#: TypeObject | nil]]
)
	--if not a and self.analyzed_root_statements[statement] then
	--return self.analyzed_root_statements[statement]:Copy({}, true)
	--end
	analyzer_state.PushCurrentStatement(self, statement)
	context:PushCurrentAnalyzer(self)
	local argument_tuple = a and
		Tuple{a, b, c, d, e, f} or
		Tuple{a, b, c, d, e, f}:AddRemainder(Tuple({Any()}):SetRepeat(math.huge))
	scopes.CreateAndPushModuleScope(self)
	environment.PushGlobalEnvironment(self, statement, environment.GetDefaultEnvironment(self, "runtime"), "runtime")
	environment.PushGlobalEnvironment(
		self,
		statement,
		environment.GetDefaultEnvironment(self, "typesystem"),
		"typesystem"
	)
	local g = environment.GetGlobalEnvironment(self, "typesystem")
	g:Set(LString("_G"), g)
	current_environment.PushAnalyzerEnvironment(self, "runtime")
	variables.CreateLocalValue(self, "...", argument_tuple)

	if not self.analyzed_root_statements[statement] then
		outside_assignments.Find(statement, self.outside_assignments)
	end

	local ret = control_flow.AnalyzeStatementsAndCollectOutputSignatures(self, statement)
	local union = Union()

	for _, ret in ipairs(ret) do
		if #ret.types == 1 then
			union:AddType(assert(ret.types[1]))
		elseif #ret.types == 0 then
			local tup = Tuple({Nil()})
			union:AddType(tup)
		else
			local tup = Tuple(ret.types)
			union:AddType(tup)
		end
	end

	local analyzed_return = union:Simplify()
	current_environment.PopAnalyzerEnvironment(self)
	environment.PopGlobalEnvironment(self, "runtime")
	environment.PopGlobalEnvironment(self, "typesystem")
	scopes.PopScope(self)
	context:PopCurrentAnalyzer()
	self.analyzed_root_statements[statement] = analyzed_return
	analyzer_state.PopCurrentStatement(self)
	return analyzed_return
end

function analysis.AnalyzeExpressions(
	self--[[#: Analyzer]],
	expressions--[[#: List<|Node|> | nil]],
	out--[[#: List<|TypeObject|> | nil]]
)--[[#: List<|TypeObject|>]]
	if not expressions then return out or {} end

	out = out or {}
	local i = #out + 1

	for _, expression in ipairs(expressions) do
		local obj = self:AnalyzeExpression(expression)

		if obj.Type == "tuple" and obj:HasOneValue() then
			obj = assert(obj:GetWithNumber(1))
		end

		out[i] = obj
		i = i + 1
	end

	return out
end

-- the values of a list of expressions in the runtime, like what is returned: an expression before the last gives one
-- value, the first of a call, the last gives all of its own
function analysis.AnalyzeValues(self--[[#: Analyzer]], expressions--[[#: List<|Node|>]])--[[#: List<|TypeObject|>]]
	local out = analysis.AnalyzeExpressions(self, expressions)

	for i = 1, #out - 1 do
		local obj = out[i]--[[# as TypeObject]]
		local node = assert(expressions[i])

		-- a call and ... are what give more than one value, a tuple of the typesystem is a value of its own
		if
			obj.Type == "tuple" and
			(
				node.Type == "expression_postfix_call" or
				node.Type == "expression_value" and
				node.value.sub_type == "..."
			)
		then
			out[i] = obj:GetWithNumber(1) or Nil()
		end
	end

	return out
end

do
	function analysis.CrawlFunctionWithoutOrigin(self--[[#: Analyzer]], obj--[[#: TFunction]])
		-- use function's arguments in case they have been maniupulated (ie string.gsub)
		local arguments = obj:GetInputSignature():Copy()

		-- a copy of a union has the tables of it, which are copied as a table argument is, what the function
		-- writes to them is not written to the types
		for i, arg in ipairs(arguments:GetData()) do
			if arg.Type == "union" and arg:HasType("table") then
				local union = Union()

				for _, member in ipairs(arg:GetData()) do
					union:AddType(member.Type == "table" and member:Copy() or member)
				end

				arguments:Set(i, union)
			end
		end

		-- it is not called from anywhere, what it does is not done where it is analyzed
		local scope = scopes.CreateAndPushFunctionScope(self, obj)
		scope.CallerScope = false
		scope.UncalledFunctionScope = true
		local node = assert(obj:GetFunctionBodyNode())
		analyzer_state.PushCurrentStatement(self, node)
		table_insert(self.uncalled_functions, node)
		error_handling.ErrorIfFalse(self, self:Call(obj, arguments, node))
		table.remove(self.uncalled_functions)
		analyzer_state.PopCurrentStatement(self)
		scopes.PopScope(self)
	end

	function analysis.AddToUnreachableCodeAnalysis(self--[[#: Analyzer]], obj--[[#: TFunction]])
		self.deferred_calls = self.deferred_calls or {}
		table_insert(self.deferred_calls, obj)
	end

	-- the function that is analyzed next can run after any of the functions that assign to these variables, also the
	-- ones that were analyzed before it, which say more of what is assigned than the code does
	local function widen_outside_assigned(self--[[#: Analyzer]])
		for _, info in ipairs(self.outside_assigned_upvalues) do
			local upvalue = info.upvalue

			if upvalue.write_count ~= info.write_count then
				local contract = upvalue:GetDeclaredContract()
				local val = contract and
					type_values.NewValueOfType(self, contract) or
					outside_assignments.GetType(info)
				outside_assignments.Widen(info, val)
				self.narrowing:ForgetAlias(upvalue)
			end
		end
	end

	function analysis.AnalyzeUnreachableCode(self--[[#: Analyzer]])
		if not self.deferred_calls then
			error_handling.ReportConstantIfExpressions(self)
			return
		end

		context:PushCurrentAnalyzer(self)
		self.processing_deferred_calls = true
		local called_count = 0
		local done = {}
		-- the code that is analyzed when the config says the functions of what it imports are only analyzed when called
		local only_code = self.config.crawl_imported_functions == false and assert(self.compiler).Code

		while true do
			-- the functions that are found while these are analyzed are added to a list of their own, as
			-- taking away the ones that are done from a list that is still added to makes a list with holes
			local batch = self.deferred_calls

			if not batch or #batch == 0 then break end

			self.deferred_calls = {}

			for i = #batch, 1, -1 do
				local func = assert(batch[i])

				if
					func:IsExplicitInputSignature() and
					(
						not func:IsCalled() or
						func:IsCalledQuietly()
					)
					and
					not done[func] and
					(
						not only_code or
						assert(func:GetFunctionBodyNode()):GetCode() == only_code
					)
				then
					func:SetCalled(false)
					widen_outside_assigned(self)
					analysis.CrawlFunctionWithoutOrigin(self, func)
					called_count = called_count + 1
					done[func] = true
					func:SetCalled(false)
				end
			end

			for i = #batch, 1, -1 do
				local func = assert(batch[i])

				if
					not func:IsExplicitInputSignature() and
					(
						not func:IsCalled() or
						func:IsCalledQuietly()
					)
					and
					not done[func] and
					(
						not only_code or
						assert(func:GetFunctionBodyNode()):GetCode() == only_code
					)
				then
					func:SetCalled(false)
					widen_outside_assigned(self)
					analysis.CrawlFunctionWithoutOrigin(self, func)
					called_count = called_count + 1
					done[func] = true
					func:SetCalled(false)
				end
			end
		end

		self.processing_deferred_calls = false
		self.deferred_calls = false
		self.outside_assigned_upvalues = {}
		error_handling.ReportConstantIfExpressions(self)
		context:PopCurrentAnalyzer()
	end
end

local function read_file(self--[[#: Analyzer]], path--[[#: string]])
	path = path_util.Resolve(
		path,
		self.config.root_directory,
		self.config.working_directory,
		self.config.file_path
	)

	if self.config.pre_read_file then
		local code = self.config.pre_read_file(self, path)

		if code then return code end
	end

	local f = assert(io.open(path, "rb"))
	-- a directory can be opened and not read
	local code, err = f:read("*a")
	f:close()

	if not code then error(path .. ": " .. tostring(err), 0) end

	if self.config.on_read_file then self.config.on_read_file(self, path, code) end

	return code
end

function analysis.ParseFile(self--[[#: Analyzer]], path--[[#: string]])
	self.parsed_paths[path] = true
	local imported = self.compiler and self.compiler.SyntaxTree and self.compiler.SyntaxTree.imported

	if imported then
		local path = path

		if path:sub(1, 2) == "./" then path = path:sub(3) end

		if imported[path] then return imported[path] end
	end

	-- a file that is run again is the same code, so what is found of it in one run is found of it in the other, like
	-- an if that is true in one and false in another is not constant
	if self.parsed_files[path] then return self.parsed_files[path] end

	local code = read_file(self, path)
	local compiler = require("nattlua.compiler").New(
		code,
		"@" .. path,
		{
			parser = {root_statement_override = self.compiler and self.compiler.SyntaxTree or nil},
			file_path = path,
			file_name = "@" .. path,
		}
	)
	assert(compiler:Lex())
	assert(compiler:Parse())
	self.parsed_files[path] = compiler.SyntaxTree
	return compiler.SyntaxTree
end

return analysis
