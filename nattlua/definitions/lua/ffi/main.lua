--[[HOTRELOAD

run_test("test/tests/nattlua/c_declarations/cdef.nlua")
run_test("test/tests/nattlua/c_declarations/parsing.lua")
run_test("test/tests/nattlua/c_declarations/typed_ffi.lua")

]]
--[[#local type { TypeObject, TTable, TTuple, TUnion, TFunction, TInteger, TString } = import("~/nattlua/types/kinds.lua")]]

--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]

--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
local pcall = _G.pcall
local assert = _G.assert
local ipairs = _G.ipairs
local select = _G.select
local table = _G.table
local jit = _G.jit
local cparser = {}
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local call_operator = require("nattlua.analyzer.operators.call")
local current_environment = require("nattlua.analyzer.base.current_environment")
local error_handling = require("nattlua.analyzer.base.error_handling")
local lua_functions = require("nattlua.analyzer.base.lua_functions")
local mutator_helpers = require("nattlua.analyzer.mutator_helpers")
local index_operator = require("nattlua.analyzer.operators.index")
local newindex_operator = require("nattlua.analyzer.operators.newindex")
local scopes = require("nattlua.analyzer.base.scopes")
local Function = require("nattlua.types.function").Function
local LNumber = require("nattlua.types.number").LNumber
local Number = require("nattlua.types.number").Number
local integer = require("nattlua.types.integer")
local LString = require("nattlua.types.string").LString
local String = require("nattlua.types.string").String
local Table = require("nattlua.types.table").Table
local Nil = require("nattlua.types.symbol").Nil
local Symbol = require("nattlua.types.symbol").Symbol
local Any = require("nattlua.types.any").Any
local Union = require("nattlua.types.union").Union
local Nilable = require("nattlua.types.union").Nilable
local Tuple = require("nattlua.types.tuple").Tuple
local Boolean = require("nattlua.types.union").Boolean
local True = require("nattlua.types.symbol").True
local False = require("nattlua.types.symbol").False
local shared = require("nattlua.types.shared")
local Lexer = require("nattlua.lexer.lexer").New
local Parser = require("nattlua.definitions.lua.ffi.parser").New
local Analyzer = require("nattlua.definitions.lua.ffi.analyzer").New
local Code = require("nattlua.code").New
local ast_walker = require("nattlua.definitions.lua.ffi.ast_walker")
--[[#local type { Mode } = require("nattlua.definitions.lua.ffi.analyzer")]]
--[[#local type { DollarSign } = ast_walker]]
local variables = Table()
local types = Table()
-- the C side of what was declared, the constants, typedefs and structs constant expressions can use
local c_state = ast_walker.NewState()
local analyzer_context = require("nattlua.analyzer.context")
local metatypes = require("nattlua.definitions.lua.ffi.metatypes")

local function current_analyzer()--[[#: Analyzer]]
	return assert(analyzer_context:GetCurrentAnalyzer(), "no analyzer in context")
end

-- a variable of the scope of the definitions
local function get_value(analyzer--[[#: Analyzer]], env--[[#: "runtime" | "typesystem"]], name--[[#: string]])--[[#: TypeObject]]
	return error_handling.Assert(
		analyzer,
		lua_functions.GetScopeValue(analyzer, assert(analyzer.function_scope), env, name)
	)
end

local function gen(dollar_signs--[[#: List<|DollarSign|>]], ...--[[#: ...(TypeObject | nil)]])--[[#: Map<|DollarSign, TypeObject|>]]
	local analyzer = current_analyzer()
	local new = {}--[[# as Map<|DollarSign, TypeObject|>]]

	for i, v in ipairs(dollar_signs) do
		local ct--[[#: nil | TypeObject]] = select(i, ...)

		if not ct then
			if assert(v:GetToken("$")):GetValueString() == "?" then
				-- the length of a variable length array can be given later by ffi.new(ct, n) or ct(n)
				ct = Number()
			else
				error("expected ctype or value to fill $ or ? at argument #" .. i, 2)
			end
		end

		if ct.Type == "union" then
			local u = {}--[[# as List<|TypeObject|>]]

			for i, obj in ipairs(ct:GetData()) do
				if obj.Type == "table" then
					u[i] = error_handling.Assert(analyzer, obj:Get(LString("T")))
				else
					u[i] = obj
				end
			end

			ct = Union(u)
		end

		if ct.Type == "table" then ct = error_handling.Assert(analyzer, ct:Get(LString("T"))) end

		-- keyed by the node, the analyzer does not visit them in the order they are written
		new[v] = ct
	end

	return new
end

local function TCType(obj--[[#: TypeObject]])--[[#: TypeObject]]
	local analyzer = current_analyzer()
	return error_handling.GetFirstValue(
		analyzer,
		call_operator.Call(analyzer, get_value(analyzer, "typesystem", "TCType"), Tuple({obj}))
	)
end

local function TCData(obj--[[#: TypeObject]], ...--[[#: ...TypeObject]])--[[#: TTable]]
	local analyzer = current_analyzer()
	return error_handling.GetFirstValue(
		analyzer,
		call_operator.Call(analyzer, get_value(analyzer, "typesystem", "TCData"), Tuple({obj, ...}))
	)--[[# as TTable]]
end

local function process_arg(obj--[[#: TypeObject]])--[[#: nil | TypeObject]]
	-- luajit converts any number, integer or box of one that is given to a number argument
	if obj.Type == "number" or obj.Type == "integer" then
		return Union({TCData(Number()), Number(), integer.Integer("int64"), integer.Integer("uint64")})
	elseif obj.Type == "table" then
		local typ = obj:Get(Number())

		if typ then
			if typ.Type == "number" then
				return Union{Nil(), TCData(obj), obj.is_string and String() or nil}
			end

			return Union{TCData(typ:Copy()), Nil(), TCData(obj), obj.is_string and String() or nil}
		end
	elseif obj.Type == "union" then
		local u = {}--[[# as List<|TypeObject|>]]

		for i, obj in ipairs(obj:GetData()) do
			if obj.Type == "table" then u[i] = TCData(obj) else u[i] = obj end
		end

		return Union(u)
	end

	return nil
end

local function process_type(key--[[#: TypeObject]], obj--[[#: TypeObject]], is_typedef--[[#: boolean]], mode--[[#: Mode]])--[[#: TypeObject]]
	if obj.Type == "function" then
		-- c can write to what a pointer that is not const points to
		local out_arguments = {}--[[# as List<|number|>]]
		local input_signature = obj:GetInputSignature()--[[# as TTuple]]
		local output_signature = obj:GetOutputSignature()--[[# as TTuple]]

		for i, v in ipairs(input_signature:GetData()) do
			if v.Type == "table" and not v.const_pointer then
				local kv = v:GetData()[1]

				if kv and kv.key.Type == "number" and not kv.key:IsLiteral() then
					table.insert(out_arguments, i)
				end
			end
		end

		if out_arguments[1] then
			obj:SetAfterCall(function(analyzer--[[#: Analyzer]], input--[[#: TTuple]])
				for _, i in ipairs(out_arguments) do
					local arg = input:GetWithNumber(i)

					if arg then cparser.reset_cdata(arg) end
				end
			end)
		end

		for i, v in ipairs(input_signature:GetData()) do
			local newtype = process_arg(v)

			if newtype then input_signature:Set(i, newtype) end
		end

		local ret = output_signature:GetData()[1]

		-- a pointer that is returned can be NULL, which is a cdata that == nil, and not nil
		if ret and ret.Type == "table" then output_signature:Set(1, TCData(ret)) end
	end

	local analyzer = current_analyzer()

	if current_environment.IsRuntime(analyzer) then
		if mode == "cdef" and not is_typedef then
			newindex_operator.NewIndexOperator(analyzer, assert(get_value(analyzer, "runtime", "ffi"):Get(LString("C"))), key, obj)
		end
	end

	return obj
end

-- returns the type that is asked for when mode is not "cdef", and the $ and ? that were filled in
local function analyze(c_code--[[#: TypeObject]], mode--[[#: Mode]], ...--[[#: ...(TypeObject | nil)]])--[[#: TypeObject, boolean]]
	if c_code.Type == "union" then
		local captured--[[#: TypeObject]] = Any()
		local has_dollar_signs = false

		for _, v in ipairs(c_code:GetData()) do
			captured, has_dollar_signs = analyze(v, mode, ...)
		end

		return captured, has_dollar_signs
	end

	local c_code_raw = c_code:GetData()
	assert(type(c_code_raw) == "string", "c_code:GetData() must return a string")
	analyzer_state.MarkEmbeddedCode(current_analyzer(), c_code_raw, "c")

	if mode == "typeof" then
		c_code_raw = "typedef void (*TYPEOF_CDECL)(" .. c_code_raw .. ");"
	elseif mode == "ffinew" then
		c_code_raw = "void (*TYPEOF_CDECL)(" .. c_code_raw .. ");"
	end

	local code = Code(c_code_raw, "test.c")
	local typedef_names = {}--[[# as Map<|string, true|>]]

	for _, kv in ipairs(types:GetData()) do
		if kv.key.Type == "string" then
			local name = kv.key:GetData()

			if name then typedef_names[name] = true end
		end
	end

	local parser = Parser(Lexer(code):GetTokens(), code, typedef_names)
	local ast = parser:ParseRootNode()
	local dollar_signs = parser.dollar_signs
	local a = Analyzer(variables, types, c_state, dollar_signs and gen(dollar_signs, ...) or {})
	a:AnalyzeRoot(ast, process_type, mode)
	-- (void) takes nothing, and void is any
	return a.captured or Any(), dollar_signs ~= false
end

local ok, ffi = pcall(require, "ffi")

function cparser.sizeof(cdecl--[[#: TypeObject]], len--[[#: nil | TypeObject]])--[[#: number | TypeObject]]
	-- TODO: support non string sizeof
	if ffi and cdecl.Type == "string" and cdecl:IsLiteral() then
		analyze(cdecl, "typeof")
		local ok, val = pcall(ffi.sizeof, cdecl:GetData(), len and len:GetData() or nil)

		if ok then return val end
	end

	return Number()
end

function cparser.cdef(cdecl--[[#: TypeObject]], ...--[[#: ...(TypeObject | nil)]])--[[#: TTable, TTable]]
	assert(cdecl:IsLiteral(), "cdecl must be a string literal")
	analyze(cdecl, "cdef", ...)
	return variables, types
end

-- what was declared in C, without an analyzer to take it out of the environment of
function cparser.forget_declarations()
	variables = Table()
	types = Table()
	c_state = ast_walker.NewState()
end

function cparser.reset()
	variables = Table()
	types = Table()
	c_state = ast_walker.NewState()
	local analyzer = current_analyzer()
	local ffi_module = get_value(analyzer, "runtime", "ffi")--[[# as TTable]]
	ffi_module.mutator:Clear()
	error_handling.ErrorIfFalse(analyzer, ffi_module:Set(LString("C"), Table()))
end

function cparser.cast(cdecl--[[#: TypeObject]], src--[[#: nil | TypeObject]])--[[#: nil | TypeObject]]
	if cdecl.Type == "string" and cdecl:IsLiteral() then
		local ctype = analyze(cdecl, "ffinew")

		if src and (ctype.Type == "integer" or ctype.Type == "range" and ctype.CIntegerType) then
			return cparser.box(ctype, src)
		end

		local cdata = TCData(ctype)

		if src and src:IsNil() then cdata:SetNullPointer(true) end

		return cdata
	elseif cdecl.Type == "function" then
		local ctype = analyze(LString("void(*)()"), "ffinew")
		return TCData(ctype)
	elseif cdecl.Type == "table" then
		if src and src.Type == "string" then
			local ctype = analyze(LString("const char *"), "ffinew")
			return TCData(ctype)
		end

		local T = cdecl:Get(LString("T"))

		if T then
			local cdata = TCData(T)

			if src and src:IsNil() then cdata:SetNullPointer(true) end

			return cdata
		end

		return TCData(cdecl)
	end

	return nil
end

function cparser.box(T--[[#: TypeObject]], value--[[#: nil | TypeObject]])--[[#: TypeObject]]
	local ctype = T.Type == "integer" and T.CType or T.Type == "range" and T.CIntegerType

	if not ctype then return Nil() end

	if value and value.Type == "tuple" then
		value = value:GetWithNumber(1) or nil
	end

	-- a box is a new object each time it is made, see TInteger.Identity
	if not value then return integer.Fresh(assert(integer.ConvertTo(LNumber(0), ctype))) end

	return integer.Fresh(integer.ConvertTo(value, ctype) or integer.Integer(ctype))
end

function cparser.typeof(cdecl--[[#: TypeObject]], ...--[[#: ...(TypeObject | nil)]])--[[#: TypeObject]]
	if cdecl.Type == "string" and cdecl:IsLiteral() then
		local ctype = analyze(cdecl, "typeof", ...)
		return TCType(ctype)
	end

	local ctype = analyze(LString("void *"), "typeof")
	return TCType(ctype)
end

function cparser.typeof_arg(cdecl--[[#: TypeObject]], ...--[[#: ...(TypeObject | nil)]])--[[#: TypeObject]]
	assert(cdecl:IsLiteral(), "c_declaration must be a string literal")
	local ctype = analyze(cdecl, "typeof", ...)
	return process_arg(ctype) or ctype
end

-- The type of what an index of a cdata gives, from the type that is stored there (obj)
-- numbers and booleans are read as is, the rest is a cdata. A pointer can be NULL, which is still a cdata
-- (it is truthy, only == nil tells it apart)
-- obj is a union if the key could be any of several fields
function cparser.element(obj--[[#: TypeObject]])--[[#: TypeObject]]
	if obj.Type == "union" then
		local out = Union()

		for _, v in ipairs(obj:GetData()) do
			out:AddType(cparser.element(v))
		end

		return out
	end

	if obj.Type == "number" or obj.Type == "range" or obj.Type == "symbol" or obj.Type == "integer" then
		return obj
	end

	return TCData(obj)
end

function cparser.call(func--[[#: TypeObject]], ...--[[#: ...TypeObject]])--[[#: nil | TypeObject]]
	local analyzer = current_analyzer()
	local ret = error_handling.Assert(analyzer, call_operator.Call(analyzer, func, Tuple({...})))

	-- the error was reported
	if ret.Type ~= "tuple" then return Any() end

	local first = ret:GetWithNumber(1)

	if not first then return nil end

	return cparser.element(first)
end

local function is_cdata(obj--[[#: TypeObject]])--[[#: boolean]]
	return obj.Type == "table" and obj:GetLuaType() == "cdata"
end

do
	local function unbox(obj--[[#: TypeObject]])--[[#: TypeObject]]
		if is_cdata(obj) then
			local T = obj:Get(LString("T"))

			if T and (T.Type == "number" or T.Type == "range") then
				return integer.ConvertTo(T, "int64") or integer.Integer("int64")
			end
		end

		return obj
	end

	-- b is nil for the prefix -
	function cparser.arithmetic(op--[[#: string]], a--[[#: TypeObject]], b--[[#: TypeObject]])--[[#: TypeObject | false]]
		local l = unbox(a)

		if b.Type == "symbol" and b:IsNil() then
			return assert(l.Type == "integer" and l):PrefixOperator(op)
		end

		local r = unbox(b)

		if op == "<" or op == "<=" then
			local res = integer.Compare(l, r, op)

			if res == nil then return Boolean() end

			return res and True() or False()
		end

		return (integer.BinaryOperator(l, r, op))
	end
end

local function is_nil(obj--[[#: TypeObject]])--[[#: boolean]]
	return obj.Type == "symbol" and obj:IsNil()
end

-- a pointer is a table with one key that is any number, an array has the keys 0 .. n
local function is_pointer_table(obj--[[#: TypeObject]])--[[#: boolean]]
	if obj.Type ~= "table" then return false end

	local data = obj:GetData()
	local kv = data[1]
	return kv ~= nil and data[2] == nil and kv.key.Type == "number" and not kv.key:IsLiteral()
end

-- what the field (or element) key of a cdata of the type T is declared as
local function field_decl(T--[[#: TypeObject]], key--[[#: TypeObject]])--[[#: nil | TypeObject]]
	if T.Type ~= "table" then return nil end

	if is_pointer_table(T) and key.Type == "string" then
		local of = assert(T:GetData()[1]).val
		return of.Type == "table" and of:Get(key) or nil
	end

	-- the elements of an array or a pointer are of one type, luajit does not check the bounds of an index
	if key.Type == "number" or key.Type == "range" then
		local kv = T:GetData()[1]

		if kv and (kv.key.Type == "number" or kv.key.Type == "range") then return kv.val end
	end

	return T:Get(key) or nil
end

-- what is stored in a field that is declared as decl when value is written to it, like luajit converts it
local function convert(decl--[[#: TypeObject]], value--[[#: TypeObject]])--[[#: (TypeObject, nil) | (nil, Reason | nil)]]
	if value.Type == "union" then
		local out = Union()
		local first_err--[[#: nil | Reason]]

		for _, v in ipairs(value:GetData()) do
			local stored, err = convert(decl, v)

			if stored then
				out:AddType(stored)
			elseif not is_nil(v) then
				return nil, err
			else
				first_err = first_err or err
			end
		end

		-- a value that might be nil is written as what it is when it is not, like a pointer that might be null is
		-- indexed. It is an error when it is only nil (TODO: a strict mode that says it)
		if out:IsEmpty() then return nil, first_err end

		return out, nil
	end

	if value.Type == "any" then return cparser.element(decl), nil end

	-- a 64 bit field holds an integer, what is written to it is converted
	if decl.Type == "integer" then
		local stored = integer.ConvertTo(value, decl.CType)

		if stored then return stored, nil end

		-- a box of a double, which is converted like the number in it
		if is_cdata(value) then return decl, nil end

		return nil, {"cannot convert ", value, " to ", decl}
	end

	-- an integer written to a narrower field is cut to it, and read as a number
	if decl.Type == "range" and value.Type == "integer" then
		if value:IsLiteral() and decl.CIntegerType then
			return LNumber(tonumber(assert(assert(integer.ConvertTo(value, decl.CIntegerType)):GetData()))), nil
		end

		return decl, nil
	end

	-- an integer type is a range, what is written to it is converted to it like luajit does: a number is cut to an
	-- integer and wraps around, what is not known is any number of the range
	if decl.Type == "range" then
		if value.Type == "number" and value:IsLiteral() and type(value:GetData()) == "number" then
			local min, max = decl:GetMin(), decl:GetMax()
			local n = value:GetData()
			n = n < 0 and math.ceil(n) or math.floor(n)

			if n ~= n or n == math.huge or n == -math.huge then return decl, nil end

			if n < min or n > max then n = (n - min) % (max - min + 1) + min end

			return LNumber(n), nil
		end

		if value.Type == "range" and value:GetMin() >= decl:GetMin() and value:GetMax() <= decl:GetMax() then
			return value, nil
		end

		if value.Type == "number" or value.Type == "range" or is_cdata(value) then return decl, nil end

		return nil, {"cannot convert ", value, " to ", decl}
	end

	if decl.Type == "number" then
		if value.Type == "number" or value.Type == "range" then return value, nil end

		-- a boxed number, like an int64_t
		if is_cdata(value) then return Number(), nil end

		return nil, {"cannot convert ", value, " to ", decl}
	end

	-- a field that is one of several types (like a pointer that can be nil), what it is written as is the first
	-- of them that it can be
	if decl.Type == "union" and not shared.IsSubsetOf(decl, Boolean()) then
		local first_err--[[#: nil | Reason]]

		for _, d in ipairs(decl:GetData()) do
			if not is_nil(d) then
				local stored, err = convert(d, value)

				if stored then return stored, nil end

				first_err = first_err or err
			end
		end

		return nil, first_err or {"cannot convert ", value, " to ", decl}
	end

	-- bool
	if decl.Type == "union" or decl.Type == "symbol" then
		if value.Type == "symbol" and not is_nil(value) then return value, nil end

		if value.Type == "number" or value.Type == "range" then return Boolean(), nil end

		return nil, {"cannot convert ", value, " to ", decl}
	end

	if decl.Type == "function" then return cparser.element(decl), nil end

	if decl.Type == "table" then
		if is_pointer_table(decl) then
			-- nil is the null pointer, which is a cdata and not nil
			if is_nil(value) then
				local ptr = TCData(decl)
				ptr:SetNullPointer(true)
				return ptr, nil
			end

			if is_cdata(value) then return value, nil end

			-- a string is a pointer to its characters
			if value.Type == "string" then return TCData(decl), nil end

			return nil, {"cannot convert ", value, " to a pointer"}
		end

		-- a struct or an array that is in it, what is written is copied into it
		if value.Type == "table" then
			local child = TCData(decl)

			if not is_cdata(value) then cparser.init(child, value) end

			return child, nil
		end

		return nil, {"cannot convert ", value, " to ", decl}
	end

	return value, nil
end

local function write(
	analyzer--[[#: Analyzer]],
	self--[[#: TTable]],
	key--[[#: TypeObject]],
	decl--[[#: TypeObject]],
	stored--[[#: TypeObject]]
)
	local buckets = self.mutator:Get()

	-- a key that is not known, like arr[i], can be any of the ones that were written before
	if not key:IsLiteral() then
		local keys = {}--[[# as List<|TypeObject|>]]

		for _, bucket in pairs(buckets or {}) do
			local entry = bucket[#bucket]

			if entry and entry.key and entry.key:IsLiteral() then table.insert(keys, entry.key) end
		end

		for _, k in ipairs(keys) do
			local current = self:GetMutatedValue(k, scopes.GetScope(analyzer))
			mutator_helpers.MutateTable(analyzer, self, k, current and Union({current, stored}) or stored)
		end
	end

	local hash = key:GetHashForMutationTracking()

	if hash == nil then return end

	-- what the field is before it is written to is what it is declared as, and not what the table that is
	-- the cdata has (nothing)
	if not (buckets and buckets[hash]) then
		self:Mutate(key, cparser.element(decl), self:GetCreationScope() or scopes.GetScope(analyzer))
	end

	-- what it is filled in with when it is made is written when it is made
	if self.cdata_initializing then
		self:Mutate(key, stored, self:GetCreationScope() or scopes.GetScope(analyzer))
		return
	end

	mutator_helpers.MutateTable(analyzer, self, key, stored)
end

-- cdata[key] = value, what is read after it is what was written, converted to what the field is
function cparser.newindex(self--[[#: TTable]], key--[[#: TypeObject]], value--[[#: TypeObject]])--[[#: nil]]
	local analyzer = current_analyzer()

	if self:GetNullPointer() == true then
		error_handling.Error(analyzer, "attempt to index null cdata")
		return
	end

	local T = self:Get(LString("T"))

	if not T or T.Type ~= "table" then
		error_handling.Error(analyzer, "non indexable cdata")
		return
	end

	if key.Type == "union" then
		-- it is one of them that is written to, the others are what they were
		for _, k in ipairs(key:GetData()) do
			local decl = field_decl(T, k)

			if decl then
				local stored = convert(decl, value)

				if stored then
					local current = self:GetMutatedValue(k, scopes.GetScope(analyzer))

					if current and is_nil(current) then current = cparser.element(decl) end

					write(analyzer, self, k, decl, current and Union({current, stored}) or stored)
				end
			end
		end

		return
	end

	local decl = field_decl(T, key)

	if not decl then
		error_handling.Error(analyzer, {"cdata has no member named ", key})
		return
	end

	local stored, err = convert(decl, value)

	if not stored then
		error_handling.Error(analyzer, assert(err))
		return
	end

	write(analyzer, self, key, decl, stored)
end

-- ffi.new(ct, ...) and ct(...) fill in the cdata with what is given, which is like writing to its fields
function cparser.init(obj--[[#: TTable]], ...--[[#: ...TypeObject]])--[[#: nil]]
	local analyzer = current_analyzer()
	local T = obj:Get(LString("T"))

	if not T or T.Type ~= "table" or is_pointer_table(T) then return end

	-- what is given from the typesystem is a tuple
	local args = {}--[[# as List<|TypeObject|>]]

	for i = 1, select("#", ...) do
		local v = select(i, ...)

		if v and v.Type == "tuple" then
			for _, v in ipairs(v:GetData()) do
				table.insert(args, v)
			end
		elseif v then
			table.insert(args, v)
		end
	end

	if not args[1] then return end

	obj.cdata_initializing = true
	cparser.fill(obj, T, args)
	obj.cdata_initializing = false
end

function cparser.fill(obj--[[#: TTable]], T--[[#: TTable]], args--[[#: List<|TypeObject|>]])--[[#: nil]]
	local analyzer = current_analyzer()
	local first = args[1]

	if not first then return end

	local kv = T:GetData()[1]

	if not kv then return end

	if kv.key.Type == "number" or kv.key.Type == "range" then
		if first.Type ~= "table" or is_cdata(first) then return end

		local values = {}--[[# as List<|TypeObject|>]]

		for i = 1, 10000 do
			local v = first:Get(LNumber(i))

			if not v then break end

			values[i] = v
		end

		local size = math.huge

		if kv.key.Type == "range" then
			size = kv.key:GetMax() + 1
		elseif kv.key:IsLiteral() then
			size = assert(kv.key:GetData()) + 1
		end

		if #values > size then error_handling.Error(analyzer, "too many initializers") end

		for i, v in ipairs(values) do
			cparser.newindex(obj, LNumber(i - 1), v)
		end

		return
	end

	if first.Type == "table" and not is_cdata(first) and #args == 1 then
		-- one table with the fields that are given by name, the rest are zero filled
		for _, kv in ipairs(T:GetData()) do
			local v = first:Get(kv.key)

			if v and not is_nil(v) then cparser.newindex(obj, kv.key, v) end
		end

		return
	end

	for i, kv in ipairs(T:GetData()) do
		local v = args[i]

		-- a string is converted to a number, what number is not known
		if v and v.Type ~= "string" and not is_nil(v) then cparser.newindex(obj, kv.key, v) end
	end
end

-- c can write to what it is given a pointer to, what was written to it before is not known any more. What is in
-- it, and what it points to, too
function cparser.reset_cdata(obj--[[#: TypeObject]], visited--[[#: nil | Map<|TypeObject, true|>]])--[[#: nil]]
	visited = visited or {}

	if obj.Type == "union" then
		for _, v in ipairs(obj:GetData()) do
			cparser.reset_cdata(v, visited)
		end

		return
	end

	if obj.Type ~= "table" or not is_cdata(obj) or visited[obj] then return end

	visited[obj] = true
	local analyzer = current_analyzer()
	local T = obj:Get(LString("T"))

	if not T or T.Type ~= "table" then return end

	local keys = {}--[[# as List<|TypeObject|>]]

	for _, bucket in pairs(obj.mutator:Get() or {}) do
		local entry = bucket[#bucket]

		if entry and entry.key and not entry.from_tracking then table.insert(keys, entry.key) end
	end

	for _, key in ipairs(keys) do
		local decl = field_decl(T, key)

		if decl then
			local current = obj:GetMutatedValue(key, scopes.GetScope(analyzer))
			local keep = false

			if current then
				for _, v in ipairs(current.Type == "union" and current:GetData() or {current}) do
					if is_cdata(v) then
						cparser.reset_cdata(v, visited)
						-- a struct that is in it is the same memory, a pointer can be another one
						if decl.Type == "table" and not is_pointer_table(decl) then keep = true end
					end
				end
			end

			if not keep then mutator_helpers.MutateTable(analyzer, obj, key, cparser.element(decl)) end
		end
	end
end

function cparser.get_type(cdecl--[[#: TypeObject]], ...--[[#: ...(TypeObject | nil)]])--[[#: TypeObject]]
	assert(cdecl:IsLiteral(), "c_declaration must be a string literal")
	local ctype = analyze(cdecl, "typeof", ...)
	return TCData(ctype)
end

function cparser.get_raw_type(cdecl--[[#: TypeObject]], ...--[[#: ...(TypeObject | nil)]])--[[#: TypeObject]]
	assert(cdecl:IsLiteral(), "c_declaration must be a string literal")
	local ctype = analyze(cdecl, "typeof", ...)
	return ctype
end

function cparser.new(cdecl--[[#: TypeObject]], ...--[[#: ...TypeObject]])--[[#: TypeObject]]
	-- a ctype that is one of several, ie a struct that is not the same on every os
	if cdecl.Type == "union" then
		local out = Union()

		for _, v in ipairs(cdecl:GetData()) do
			out:AddType(cparser.new(v, ...))
		end

		return out
	end

	if cdecl.Type == "table" then
		local T = cdecl:Get(LString("T"))

		if T then return TCData(T, ...) end
	end

	-- what it is of is not known, so what it makes is not either
	if cdecl.Type == "any" or (cdecl.Type == "string" and not cdecl:IsLiteral()) then
		return TCData(Any())
	end

	local ctype, has_dollar_signs = analyze(cdecl, "ffinew", ...)

	if has_dollar_signs then return TCData(ctype) end

	return TCData(ctype, ...)
end

do
	function cparser.metatype(ctype--[[#: TypeObject]], meta--[[#: TypeObject]])--[[#: TypeObject]]
		local T--[[#: nil | TypeObject]]

		if ctype.Type == "string" and ctype:IsLiteral() then
			T = analyze(ctype, "typeof")
		elseif ctype.Type == "table" then
			T = ctype:Get(LString("T")) or nil
		end

		if not T then return ctype end

		if meta.Type == "table" then metatypes.Set(T, meta) end

		return TCType(T)
	end

	local function get_metamethod(T--[[#: TypeObject]], name--[[#: string]])--[[#: nil | TypeObject]]
		local _, meta = metatypes.Get(T)

		if not meta then return nil end

		return meta:Get(LString(name)) or nil
	end

	local function call_in_runtime(func--[[#: TypeObject]], args--[[#: List<|TypeObject|>]])--[[#: TypeObject]]
		local analyzer = current_analyzer()
		current_environment.PushAnalyzerEnvironment(analyzer, "runtime")
		local ret = error_handling.Assert(analyzer, call_operator.Call(analyzer, func, Tuple(args)))
		current_environment.PopAnalyzerEnvironment(analyzer)

		-- the error was reported
		if ret.Type ~= "tuple" then return Any() end

		return ret:GetWithNumber(1) or Nil()
	end

	function cparser.has_metamethod(T--[[#: TypeObject]], name--[[#: TString]])--[[#: TypeObject]]
		return get_metamethod(T, assert(name:GetData())) and True() or False()
	end

	function cparser.call_metamethod(T--[[#: TypeObject]], name--[[#: TString]], ...--[[#: ...TypeObject]])--[[#: TypeObject]]
		return call_in_runtime(assert(get_metamethod(T, assert(name:GetData()))), {...})
	end

	-- a key that is not a field of the struct is looked up in the __index of its metatable
	function cparser.has_meta_index(T--[[#: TypeObject]], key--[[#: TypeObject]])--[[#: TypeObject]]
		local struct, meta = metatypes.Get(T)

		if not struct or key.Type ~= "string" or not key:IsLiteral() then return False() end

		if struct:Get(key) then return False() end

		return meta:Get(LString("__index")) and True() or False()
	end

	function cparser.meta_index(self--[[#: TypeObject]], T--[[#: TypeObject]], key--[[#: TypeObject]])--[[#: TypeObject]]
		local _, meta = metatypes.Get(T)
		local index = assert(assert(meta):Get(LString("__index")))

		if index.Type == "function" then return call_in_runtime(index, {self, key}) end

		local analyzer = current_analyzer()
		current_environment.PushAnalyzerEnvironment(analyzer, "runtime")
		local val = error_handling.Assert(analyzer, index_operator.IndexOperator(analyzer, index, key))
		current_environment.PopAnalyzerEnvironment(analyzer)
		return val
	end
end

function cparser.load(lib--[[#: TypeObject]])--[[#: TTable]]
	return variables
end

return cparser
