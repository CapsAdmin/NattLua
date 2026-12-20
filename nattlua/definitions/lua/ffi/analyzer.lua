--[[HOTRELOAD
	run_test("test/tests/nattlua/c_declarations/cdef.nlua")
]]
local math = _G.math
local setmetatable = _G.setmetatable
local ipairs = _G.ipairs
local pairs = _G.pairs
local table = _G.table
local type = _G.type
local assert = _G.assert
local class = require("nattlua.other.class")
local META = class.CreateTemplate("analyzer")
local Table = require("nattlua.types.table").Table
local Tuple = require("nattlua.types.tuple").Tuple
local Function = require("nattlua.types.function").Function
local Number = require("nattlua.types.number").Number
local Integer = require("nattlua.types.integer").Integer
local LNumberRange = require("nattlua.types.range").LNumberRange
local LString = require("nattlua.types.string").LString
local LNumber = require("nattlua.types.number").LNumber
local Nil = require("nattlua.types.symbol").Nil
local Boolean = require("nattlua.types.union").Boolean
local Union = require("nattlua.types.union").Union
local Any = require("nattlua.types.any").Any
local shared = require("nattlua.types.shared")
local ERROR_REDECLARE = false
local ast_walker = require("nattlua.definitions.lua.ffi.ast_walker")
local base_type_name = ast_walker.BaseTypeName
require("nattlua.other.context_mixin")(META)
local valid_qualifiers = {
	["double"] = true,
	["float"] = true,
	["int8_t"] = true,
	["uint8_t"] = true,
	["int16_t"] = true,
	["uint16_t"] = true,
	["int32_t"] = true,
	["uint32_t"] = true,
	["char"] = true,
	["signed char"] = true,
	["unsigned char"] = true,
	["short"] = true,
	["short int"] = true,
	["signed short"] = true,
	["signed short int"] = true,
	["unsigned short"] = true,
	["unsigned short int"] = true,
	["int"] = true,
	["signed"] = true,
	["signed int"] = true,
	["unsigned"] = true,
	["unsigned int"] = true,
	["long"] = true,
	["long int"] = true,
	["signed long"] = true,
	["signed long int"] = true,
	["unsigned long"] = true,
	["unsigned long int"] = true,
	["float"] = true,
	["double"] = true,
	["long double"] = true,
	["size_t"] = true,
	["intptr_t"] = true,
	["uintptr_t"] = true,
	["ssize_t"] = true,
	["wchar_t"] = true,
	["ptrdiff_t"] = true,
	["int64_t"] = true,
	["uint64_t"] = true,
	["long long"] = true,
	["long long int"] = true,
	["signed long long"] = true,
	["signed long long int"] = true,
	["unsigned long long"] = true,
	["unsigned long long int"] = true,
}

-- what a box of a narrow integer type is, ffi.new("uint8_t", 3) is uint8_t(3)
local box_types = {
	["int8_t"] = "int8",
	["uint8_t"] = "uint8",
	["signed char"] = "int8",
	["unsigned char"] = "uint8",
	["int16_t"] = "int16",
	["uint16_t"] = "uint16",
	["int32_t"] = "int32",
	["uint32_t"] = "uint32",
}
-- the 64 bit integer types, what is read of them is an integer (a cdata) and not a number. The ones that are as wide
-- as the platform makes them are 64 bit when they are in the luajit that runs the analyzer
local integer_types = {
	["int64_t"] = "int64",
	["uint64_t"] = "uint64",
	["long long"] = "int64",
	["long long int"] = "int64",
	["signed long long"] = "int64",
	["signed long long int"] = "int64",
	["unsigned long long"] = "uint64",
	["unsigned long long int"] = "uint64",
}

do
	local ffi = _G.jit and require("ffi")

	if ffi then
		for name, ctype in pairs({
			["long"] = "int64",
			["long int"] = "int64",
			["signed long"] = "int64",
			["signed long int"] = "int64",
			["unsigned long"] = "uint64",
			["unsigned long int"] = "uint64",
			["size_t"] = "uint64",
			["ssize_t"] = "int64",
			["intptr_t"] = "int64",
			["uintptr_t"] = "uint64",
			["ptrdiff_t"] = "int64",
		}) do
			if ffi.sizeof(name) == 8 then integer_types[name] = ctype end
		end
	end
end

-- the integer types that are as wide on every platform, what is read of them is a number of the range
local integer_ranges = {
	["int8_t"] = {-128, 127},
	["uint8_t"] = {0, 255},
	["signed char"] = {-128, 127},
	["unsigned char"] = {0, 255},
	["int16_t"] = {-32768, 32767},
	["uint16_t"] = {0, 65535},
	["int32_t"] = {-2147483648, 2147483647},
	["uint32_t"] = {0, 4294967295},
}

local function cast(self, decl)
	if decl.type == "array" then
		local size

		if decl.dollar_sign then
			size = self.dollar_signs_vars[decl.dollar_sign]
		else
			size = LNumber(decl.length or math.huge)
		end

		if size.Type == "number" then
			if size:IsLiteral() then
				if size:GetData() == 1 then
					size = LNumber(0)
				else
					size = LNumberRange(0, size:GetData() - 1)
				end
			else
				size = Number()
			end
		end

		local arr = Table()
		arr:Set(size, cast(self, assert(decl.of)))
		return arr
	elseif decl.type == "constant" then
		if decl.value then return LNumber(decl.value) end

		return cast(self, decl.of)
	elseif decl.type == "reference" then
		-- a reference is read as what it refers to, it is given a pointer or an array of one
		if self:GetContextRef("function_argument") == true then
			local arr = Table()
			arr:Set(Number(), cast(self, decl.of))
			return arr
		end

		return cast(self, decl.of)
	elseif decl.type == "pointer" then
		local arr = Table()
		arr:Set(Number(), cast(self, assert(decl.of)))

		-- what it points to can't be written to through it
		if decl.of.type == "type" then
			for _, v in ipairs(decl.of.modifiers) do
				if v == "const" then arr.const_pointer = true end
			end
		end

		if self:GetContextRef("function_argument") == true then
			if decl.of.type == "type" and arr.const_pointer and base_type_name(decl.of.modifiers) == "char" then
				arr.is_string = true
			end
		end

		return arr
	elseif decl.type == "type" then
		for _, v in ipairs(decl.modifiers) do
			if type(v) == "table" then
				-- only catch struct, union and enum TYPE declarations
				if v.type == "struct" or v.type == "union" then
					local ident = v.identifier
					local tbl

					if v.fields then
						tbl = Table()

						if ident then
							table.insert(self.current_decls, {ident = ident, tbl = tbl})
						end

						for _, v in ipairs(v.fields) do
							if not v.padding then
								local obj = cast(self, v)

								if v.bits then
									-- a bitfield holds as many bits as it says
									local base = ast_walker.BaseTypeOf(v, self.c_state)

									if base and base.kind == "signed" then
										obj = LNumberRange(-2 ^ (v.bits - 1), 2 ^ (v.bits - 1) - 1)
									elseif base and base.kind == "unsigned" then
										obj = LNumberRange(0, 2 ^ v.bits - 1)
									end
								end

								if not v.identifier then
									-- the fields of an anonymous struct or union are the fields of this one, an
									-- anonymous enum only declares its values
									if obj.Type == "table" then
										for _, kv in ipairs(obj:GetData()) do
											tbl:Set(kv.key, kv.val)
										end
									end
								else
									tbl:Set(LString(v.identifier), obj)
								end
							end
						end

						if ident then table.remove(self.current_decls) end
					elseif ident then
						local current = self.current_decls and self.current_decls[#self.current_decls]

						if current and current.ident == v.identifier then
							-- recursion
							tbl = current.tbl
						else
							-- previously defined type or new type {}
							tbl = self.type_table:Get(LString(ident)) or
								self.type_table:Get(LString(ident)) or
								Table()
						end
					else
						error("what")
					end

					if ident then self.type_table:Set(LString(ident), tbl) end

					return tbl
				elseif v.type == "enum" then
					local ident = v.identifier
					local tbl = Table()

					for _, v in ipairs(v.fields) do
						tbl:Set(LString(v.identifier), v.value and LNumber(v.value) or Number())
					end

					if ident then
						if ERROR_REDECLARE then
							local existing = self.type_table:Get(LString(ident))

							if existing and not shared.Equal(existing, tbl) and not existing:IsEmpty() then
								error(
									"attempt to redeclare type " .. ident .. " = " .. tostring(existing) .. " as " .. tostring(tbl)
								)
							end
						end

						self.type_table:Set(LString(ident), tbl)
					end

					return Number()
				end
			end
		end

		local t = base_type_name(decl.modifiers)

		if integer_ranges[t] then
			local obj = LNumberRange(integer_ranges[t][1], integer_ranges[t][2])
			-- what a box of the type is, a read of it is a number
			obj.CIntegerType = box_types[t]
			return obj
		elseif integer_types[t] then
			return Integer(integer_types[t])
		elseif valid_qualifiers[t] then
			return Number()
		elseif t == "bool" or t == "_Bool" then
			return Boolean()
		elseif t == "complex float" or t == "complex double" then
			local tbl = Table()
			tbl:Set(LString("re"), Number())
			tbl:Set(LString("im"), Number())
			return tbl
		elseif t == "void" then
			return Any()
		elseif t == "$" or t == "?" then
			return self.dollar_signs_vars[decl.dollar_sign]
		elseif t == "va_list" then
			return Tuple():AddRemainder(Tuple({Any()}):SetRepeat(math.huge))
		else
			local s = LString(t)
			local obj, err = self.type_table:Get(s)

			if not obj then error(tostring(s) .. " is not a declared type") end

			if obj then return obj end
		end

		return Number()
	elseif decl.type == "va_list" then
		return Tuple():AddRemainder(Tuple({Any()}):SetRepeat(math.huge))
	elseif decl.type == "function" then
		local args = {}
		local rets = {}

		if not self.super_hack then self:PushContextRef("function_argument") end

		for i, v in ipairs(decl.args) do
			local arg = cast(self, v)

			-- luajit converts any number that is given to an integer argument to it. The argument of TYPEOF_CDECL is
			-- the type that ffi.new and ffi.typeof are given
			if not self.super_hack and (arg.Type == "range" or arg.Type == "integer") then arg = Number() end

			table.insert(args, arg)
		end

		if not self.super_hack then self:PopContextRef("function_argument") end

		local ret = cast(self, assert(decl.rets))

		-- void is any, which is what a void pointer points to, a function that returns void returns nothing
		if ret.Type == "any" then return (Function(Tuple(args), Tuple({}))) end

		return (Function(Tuple(args), Tuple{ret}))
	elseif decl.type == "root" then
		return (cast(self, assert(decl.of)))
	end

	error("unknown type " .. decl.type)
end

local function callback(decl, ident, typedef, node, self, process_type, mode)
	if ident == "TYPEOF_CDECL" then self.super_hack = true -- TODO
	end

	local obj = cast(self, decl)

	-- a declaration of only a type (struct foo {}; enum {A};) declares no variable, cast declared the type
	if node.Type == "expression_c_declaration" then return end

	local key

	if type(ident) == "table" then
		-- a name given as an argument to $ is whatever string type the argument is
		key = self.dollar_signs_vars[ident]
	else
		key = LString(ident)
	end

	if typedef then
		obj = process_type(key, obj, true, mode)
		self.type_table:Set(key, obj)
	else
		obj = process_type(key, obj, false, mode)
		self.vars_table:Set(key, obj)
	end

	if ident == "TYPEOF_CDECL" then
		self.captured = obj:GetData()[1].val:GetInputSignature():GetData()[1]
	end

	if ident == "TYPEOF_CDECL" then self.super_hack = false -- TODO
	end
end

-- state is the C declarations that were made before, which the constant expressions can use
function META:AnalyzeRoot(ast, vars, typs, process_type, mode, state)
	self.type_table = typs or Table()
	self.vars_table = vars or Table()
	self.c_state = state
	state.dollar_values = {}

	if self.dollar_signs_vars then
		for node, obj in pairs(self.dollar_signs_vars) do
			if obj.Type == "number" and obj:IsLiteral() then
				state.dollar_values[node] = obj:GetData()
			end
		end
	end

	ast_walker.Walk(ast, state, callback, self, process_type, mode)
	return self.vars_table, self.type_table
end

function META.New()
	return META.NewObject{
		context_values = {},
		type_table = false,
		vars_table = false,
		analyzer = false,
		context_ref = false,
		super_hack = false,
		env = false,
		dollar_signs_vars = false,
		current_decls = {},
		c_state = false,
	}
end

return META
