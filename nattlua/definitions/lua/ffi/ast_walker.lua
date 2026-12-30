-- turns the C declarations of the parser into the types the analyzer and binding_gen read:
-- {type = "type", modifiers = {words and struct, union, enum}}, "pointer", "reference", "array",
-- "function", "va_list" and "constant" (an enum value or a static const), each with the type it
-- is made of in .of (a function in .rets.of)
--
-- It also evaluates the constant expressions of array sizes, bitfields, enum values and static
-- consts like LuaJIT does: with 32 bit integers that are int32 or uint32, and the constants,
-- typedefs, structs and variables declared before them, which are kept in a state that lives as
-- long as the declarations do.
--[[#local type { Token } = import("~/nattlua/lexer/token.lua")]]

--[[#local type { Node, Nodes, RootNode, CDeclaration, CDeclarator, CSpecifier, CRecord, CEnum, CEnumField, CExpression } = import("~/nattlua/parser/node.lua")]]
--[[#local type DollarSign = Nodes["expression_dollar_sign"] ]]
--[[#local type CType = deferred]]
--[[#local type Enum = deferred]]
-- value is an uint32, or nil when it is not known, id is what evaluate says of its type and number is what lua reads
--[[#local type Constant = {value = nil | number, id = number, number = nil | number, ctype = CType}]]
-- what a type has when it is the one of a field, a parameter or a declaration
--[[#local type Name = nil | string | DollarSign]]
--[[#local type Declared = {
	identifier = Name,
	padding = nil | boolean,
	bits = nil | number,
	bits_unknown = nil | true,
	field_packed = nil | true,
	-- false when the size it is aligned to is not known
	field_aligned = nil | false | number,
	aligned = nil | false | number,
}]]
--[[#local type Record = {
	type = "struct" | "union",
	identifier = nil | string,
	-- it has none when it is only named
	fields = nil | List<|CType|>,
	packed = nil | true,
	aligned = nil | false | number,
	pack = nil | false | number,
	layout_size = nil | number,
	layout_align = nil | number,
}]]
--[[#type Enum = {
	type = "enum",
	identifier = nil | string,
	fields = List<|{
		type = "enum_field",
		identifier = string,
		expression = false | CExpression,
		value = nil | number,
		constant = Constant,
	}|>,
}]]
--[[#local type NamedType = Declared & {
	type = "type",
	modifiers = List<|string | Record | Enum|>,
	dollar_sign = nil | DollarSign,
}]]
--[[#local type ArrayType = Declared & {
	type = "array",
	-- the size as it is written, "" when there is none
	size = string,
	length = nil | number,
	vector = nil | true,
	dollar_sign = nil | DollarSign,
	of = CType,
}]]
--[[#local type ConstantType = Declared & {
	type = "constant",
	value = nil | number,
	constant = Constant,
	expression = nil | CExpression,
	enum = nil | Enum,
	of = CType,
}]]
--[[#type CType = NamedType | ArrayType | ConstantType | (Declared & {type = "pointer", modifiers = List<|string|>, of = CType}) | (Declared & {type = "reference", of = CType}) | (Declared & {type = "va_list"}) | (Declared & {
	type = "function",
	args = List<|CType|>,
	rets = {type = "root", of = CType},
})]]
--[[#local type Attributes = {
	packed = nil | true,
	aligned = nil | false | number,
	vector_size = nil | false | number,
	mode = nil | string,
}]]
--[[#local type State = {
	constants = Map<|string, Constant|>,
	typedefs = Map<|string, CType|>,
	-- "struct foo", "union foo" and "enum foo" that have been defined
	records = Map<|string, Record | Enum|>,
	-- the variables and functions, an expression can take their type: sizeof(foo)
	externs = Map<|string, CType|>,
	-- the numbers given to $ for this code
	dollar_values = false | Map<|DollarSign, number|>,
	-- the enum constants of the declaration that is folded, they are given to the callback
	pending_constants = List<|{typ = ConstantType, name = string, node = CEnumField}|>,
	-- keep the constants of 64 bit integers, which LuaJIT does not have, without a value:
	-- binding_gen makes them lua numbers like 1ULL
	wide_constants = boolean,
}]]
--[[#local type BaseType = {
	size = number,
	align = number,
	kind = "signed" | "unsigned" | "bool" | "float" | "complex" | "pointer",
}]]
--[[#local type Words = Map<|string, true|>]]
local assert = _G.assert
local ipairs = _G.ipairs
local pcall = _G.pcall
local table = _G.table
local type = _G.type
local error = _G.error
local tonumber = _G.tonumber
local tostring = _G.tostring
local math = _G.math
local bit = require("bit")
local Emitter = require("nattlua.definitions.lua.ffi.emitter").New
local ast_walker = {}
--[[#type ast_walker.CType = CType]]
--[[#type ast_walker.Record = Record]]
--[[#type ast_walker.Enum = Enum]]
--[[#type ast_walker.State = State]]
--[[#type ast_walker.Constant = Constant]]
--[[#type ast_walker.DollarSign = DollarSign]]

function ast_walker.NewState()--[[#: State]]
	return {
		constants = {},
		typedefs = {},
		records = {},
		externs = {},
		dollar_values = false,
		pending_constants = {},
		wide_constants = false,
	}
end

local function fail(node--[[#: Node]], msg--[[#: string]])
	local pos = node:GetCode():SubPosToLineChar(node.code_start, node.code_stop)
	error(msg .. " at " .. pos.line_start .. ":" .. pos.character_start, 0)
end

function ast_walker.Render(node--[[#: CExpression]])--[[#: string]]
	local em = Emitter(
		{
			pretty_print = true,
			no_newlines = true,
			comment_type_annotations = false,
			type_annotations = true,
		}
	)
	em:EmitCExpression(node)
	return em:Concat()
end

local base_types = {}--[[# as Map<|string, BaseType|>]]
ast_walker.BaseTypes = base_types

do
	local ok, ffi = pcall(require, "ffi")
	-- what LuaJIT runs on decides these, which is also where the analyzed code runs
	local pointer_size = ok and ffi.sizeof("void *") or 8
	local long_size = ok and ffi.sizeof("long") or 8
	local wchar_size = ok and ffi.sizeof("wchar_t") or 4

	local function def(
		names--[[#: string]],
		size--[[#: number]],
		kind--[[#: BaseType["kind"] ]],
		align--[[#: number | nil]]
	)
		for name in names:gmatch("[^,]+") do
			base_types[name] = {size = size, align = align or size, kind = kind}
		end
	end

	def("char,signed char,int8_t", 1, "signed")
	def("unsigned char,uint8_t", 1, "unsigned")
	def("bool,_Bool", 1, "bool")
	def("short,int16_t", 2, "signed")
	def("unsigned short,uint16_t", 2, "unsigned")
	def("int,int32_t", 4, "signed")
	def("unsigned int,uint32_t", 4, "unsigned")
	def("long", long_size, "signed")
	def("unsigned long", long_size, "unsigned")
	def("long long,int64_t", 8, "signed")
	def("unsigned long long,uint64_t", 8, "unsigned")
	def("__int128", 16, "signed")
	def("unsigned __int128", 16, "unsigned")
	def("intptr_t,ptrdiff_t,ssize_t", pointer_size, "signed")
	def("uintptr_t,size_t", pointer_size, "unsigned")
	def("wchar_t", wchar_size, wchar_size == 2 and "unsigned" or "signed")
	def("float", 4, "float")
	def("double", 8, "float")
	def("long double", 16, "float")
	def("complex float", 8, "complex", 4)
	def("complex double", 16, "complex", 8)
	def("va_list,__builtin_va_list,__gnuc_va_list", pointer_size, "pointer")
	ast_walker.pointer_size = pointer_size
end

local base_type_name--[[#: function=(modifiers: List<|string | Record | Enum|>)>(string)]]

do
	-- the words that do not say what the type is
	local ignored_words = {
		["const"] = true,
		["__const"] = true,
		["__const__"] = true,
		["volatile"] = true,
		["__volatile"] = true,
		["__volatile__"] = true,
		["restrict"] = true,
		["__restrict"] = true,
		["__restrict__"] = true,
		["inline"] = true,
		["__inline"] = true,
		["__inline__"] = true,
		["extern"] = true,
		["static"] = true,
		["auto"] = true,
		["register"] = true,
		["__extension__"] = true,
		["__cdecl"] = true,
		["__thiscall"] = true,
		["__fastcall"] = true,
		["__stdcall"] = true,
		["__ptr32"] = true,
		["__ptr64"] = true,
	}--[[# as Words]]
	local sign_words = {
		["signed"] = "signed",
		["__signed"] = "signed",
		["__signed__"] = "signed",
		["unsigned"] = "unsigned",
	}--[[# as Map<|string, "signed" | "unsigned"|>]]
	local complex_words = {
		["_Complex"] = true,
		["complex"] = true,
		["__complex"] = true,
		["__complex__"] = true,
	}--[[# as Words]]
	local sized_ints = {
		["__int8"] = "8",
		["__int16"] = "16",
		["__int32"] = "32",
		["__int64"] = "64",
	}--[[# as Map<|string, string|>]]

	-- the name of the type that the words of a declaration make, which is a key of base_types when it
	-- is not a typedef: char unsigned is "unsigned char", long unsigned long int is
	-- "unsigned long long" and unsigned __int8 is "uint8_t"
	function base_type_name(modifiers--[[#: List<|string | Record | Enum|>]])--[[#: string]]
		local sign = false--[[# as false | "signed" | "unsigned"]]
		local longs = 0
		local short = false
		local complex = false
		local name = false--[[# as false | string]]

		for _, word in ipairs(modifiers) do
			if type(word) == "string" and not ignored_words[word] then
				if sign_words[word] then
					sign = sign_words[word]
				elseif word == "long" then
					longs = longs + 1
				elseif word == "short" then
					short = true
				elseif complex_words[word] then
					complex = true
				elseif word ~= "int" then
					name = word
				end
			end
		end

		if complex then
			return name == "float" and "complex float" or "complex double"
		end

		if name == "char" then return sign and sign .. " char" or "char" end

		if name == "double" and longs == 1 then return "long double" end

		if name and sized_ints[name] then
			return (sign == "unsigned" and "uint" or "int") .. sized_ints[name] .. "_t"
		end

		if name == "__int128" then
			return sign == "unsigned" and "unsigned __int128" or "__int128"
		end

		if name then return name end

		local prefix = sign == "unsigned" and "unsigned " or ""

		if short then return prefix .. "short" end

		if longs >= 2 then return prefix .. "long long" end

		if longs == 1 then return prefix .. "long" end

		return prefix .. "int"
	end

	ast_walker.BaseTypeName = base_type_name
end

local int_type = {type = "type", modifiers = {"int"}}--[[# as CType]]
local uint_type = {type = "type", modifiers = {"unsigned", "int"}}--[[# as CType]]
local char_type = {type = "type", modifiers = {"char"}}--[[# as CType]]

-- the struct, union or enum the type is, with its fields, false if it is not one or not defined
local function record_of(typ--[[#: CType]], state--[[#: State]])--[[#: false | Record | Enum]]
	for _ = 1, 100 do
		if typ.type ~= "type" then return false end

		local last = typ.modifiers[#typ.modifiers]

		if type(last) == "table" then
			if last.fields then return last end

			if not last.identifier then return false end

			return state.records[last.type .. " " .. last.identifier] or false
		end

		local def = state.typedefs[base_type_name(typ.modifiers)]

		if not def then return false end

		typ = def
	end

	return false
end

-- the base type a type is when typedefs are looked through, false for a struct, union or enum
local function base_type_of(typ--[[#: CType]], state--[[#: State]])--[[#: false | BaseType]]
	for _ = 1, 100 do
		if typ.type ~= "type" or type(typ.modifiers[#typ.modifiers]) == "table" then
			return false
		end

		local name = base_type_name(typ.modifiers)

		if base_types[name] then return base_types[name] end

		local def = state.typedefs[name]

		if not def then return false end

		typ = def
	end

	return false
end

-- the type a typedef name stands for
local function resolve_typedef(typ--[[#: CType]], state--[[#: State]])--[[#: CType]]
	for _ = 1, 100 do
		if typ.type ~= "type" then return typ end

		local def = state.typedefs[base_type_name(typ.modifiers)]

		if not def then return typ end

		typ = def
	end

	return typ
end

local const_words = {["const"] = true, ["__const"] = true, ["__const__"] = true}--[[# as Words]]

local function is_const(typ--[[#: CType]], state--[[#: State]])--[[#: boolean]]
	for _ = 1, 100 do
		if typ.type ~= "type" then return false end

		for _, word in ipairs(typ.modifiers) do
			if type(word) == "string" and const_words[word] then return true end
		end

		local def = state.typedefs[base_type_name(typ.modifiers)]

		if not def then return false end

		typ = def
	end

	return false
end

ast_walker.BaseTypeOf = base_type_of
local size_of--[[#: function=(typ: CType, state: State)>((number, number) | (nil, nil))]]

do
	local function align_up(n--[[#: number]], align--[[#: number]])--[[#: number]]
		return math.ceil(n / align) * align
	end

	local size_of_unaligned--[[#: function=(typ: CType, state: State)>((number, number) | (nil, nil))]]

	-- lays out the fields like lj_cparse.c's cp_struct_layout, offsets are in bits
	local function record_layout(record--[[#: Record]], state--[[#: State]])--[[#: (number, number) | (nil, nil)]]
		if record.layout_size and record.layout_align then
			return record.layout_size, record.layout_align
		end

		local is_union = record.type == "union"
		local max_align = record.aligned or 1
		local offset = 0
		local union_size = 0

		for _, field in ipairs(assert(record.fields)) do
			local last = field.type == "type" and field.modifiers[#field.modifiers]
			local transparent_enum = not field.identifier and
				type(last) == "table" and
				last.type == "enum"

			if field.type ~= "constant" and not transparent_enum then
				local size, align = size_of(field, state)

				if not size and field.type == "array" and not field.length and not is_union then
					-- a[] and a[?] at the end take no room
					local _
					_, align = size_of(field.of, state)
					size = align and 0
				end

				if not size or not align or field.bits_unknown or field.field_aligned == false then
					return nil, nil
				end

				if record.packed or field.field_packed then
					align = field.field_aligned or 1
				elseif field.field_aligned and field.field_aligned > align then
					align = field.field_aligned
				end

				if record.pack and record.pack < align then align = record.pack end

				local bits = field.bits

				if align > max_align and bits ~= 0 then max_align = align end

				local align_bits = align * 8

				if bits then
					if
						bits == 0 or
						field.field_aligned or
						(
							not (
								record.packed or
								field.field_packed
							)
							and
							offset % align_bits + bits > size * 8
						)
					then
						offset = align_up(offset, align_bits)
					end
				else
					offset = align_up(offset, align_bits)
					bits = size * 8
				end

				if is_union then
					union_size = math.max(union_size, bits)
				else
					offset = offset + bits
				end
			end
		end

		local size = align_up(is_union and union_size or offset, max_align * 8) / 8
		record.layout_size = size
		record.layout_align = max_align
		return size, max_align
	end

	-- the size and alignment of a type in bytes, nil when it has none or it is not known
	function size_of(typ--[[#: CType]], state--[[#: State]])--[[#: (number, number) | (nil, nil)]]
		if typ.aligned ~= nil then
			-- __attribute__((aligned(n))) on a declaration gives its type that alignment
			local size = size_of_unaligned(typ, state)

			if not size or not typ.aligned then return nil, nil end

			return size, typ.aligned
		end

		return size_of_unaligned(typ, state)
	end

	function size_of_unaligned(typ--[[#: CType]], state--[[#: State]])--[[#: (number, number) | (nil, nil)]]
		local kind = typ.type

		if kind == "pointer" or kind == "reference" then
			return ast_walker.pointer_size, ast_walker.pointer_size
		elseif kind == "array" then
			if not typ.length then return nil, nil end

			local size, align = size_of(typ.of, state)

			if not size then return nil, nil end

			if typ.vector then
				return typ.length * size, math.min(typ.length * size, 16)
			end

			return typ.length * size, align
		elseif kind == "type" then
			local last = typ.modifiers[#typ.modifiers]

			if type(last) == "table" then
				if last.type == "enum" then return 4, 4 end

				local record = record_of(typ, state)

				if not record or record.type == "enum" or record.aligned == false then
					return nil, nil
				end

				return record_layout(record, state)
			end

			local name = base_type_name(typ.modifiers)

			if base_types[name] then
				return base_types[name].size, base_types[name].align
			end

			if state.typedefs[name] then return size_of(state.typedefs[name], state) end
		elseif kind == "constant" then
			return size_of(typ.of, state)
		end

		return nil, nil
	end

	ast_walker.SizeOf = size_of
end

local evaluate--[[#: function=(node: CExpression, state: State)>(nil | number, number, nil | CType)]]
local specifiers_type--[[#: function=(specifiers: List<|CSpecifier|>, state: State)>(NamedType, boolean, Attributes)]]
local fold_declarator--[[#: function=(node: false | CDeclarator, typ: CType, state: State)>(CType, Name)]]

local function fold_type_name(node--[[#: CDeclaration]], state--[[#: State]])--[[#: CType]]
	local base = specifiers_type(node.specifiers, state)
	local decl = node.declarators[1]

	if decl and decl.declarator then return (fold_declarator(decl.declarator, base, state)) end

	return base
end

do
	local MOD = 4294967296
	local INT32, UINT32, OTHER = 1, 2, 3

	local function to_u32(n--[[#: number]])--[[#: number]]
		return bit.tobit(n) % MOD
	end

	local function to_i32(u--[[#: number]])--[[#: number]]
		return bit.tobit(u)
	end

	-- u32 * u32 without the precision a double does not have
	local function mul32(a--[[#: number]], b--[[#: number]])--[[#: number]]
		local a_lo, b_lo = a % 65536, b % 65536
		local hi = ((a - a_lo) / 65536 * b_lo + a_lo * (b - b_lo) / 65536) % 65536
		return (hi * 65536 + a_lo * b_lo) % MOD
	end

	local escapes = {a = 7, b = 8, f = 12, n = 10, r = 13, t = 9, v = 11, e = 27}--[[# as Map<|string, number|>]]

	-- the bytes of a C string or character literal, the quotes are taken off
	local function c_string_bytes(str--[[#: string]])--[[#: List<|number|>]]
		local out = {}--[[# as List<|number|>]]
		local i = 2
		local stop = #str - 1

		while i <= stop do
			local c = str:sub(i, i)

			if c == "\\" then
				local e = str:sub(i + 1, i + 1)

				if escapes[e] then
					out[#out + 1] = escapes[e]
					i = i + 2
				elseif e == "x" then
					local hex = assert(str:match("^%x*", i + 2))
					out[#out + 1] = (tonumber(hex, 16) or 0) % 256
					i = i + 2 + #hex
				elseif e:find("%d") then
					-- like LuaJIT, any digit, up to 3 of them
					local digits = assert(str:match("^%d%d?%d?", i + 1))
					local n = 0

					for j = 1, #digits do
						n = n * 8 + digits:byte(j) - 48
					end

					out[#out + 1] = n % 256
					i = i + 1 + #digits
				else
					out[#out + 1] = e:byte()
					i = i + 2
				end
			else
				out[#out + 1] = c:byte()
				i = i + 1
			end
		end

		return out
	end

	-- LuaJIT reads numbers that fit 32 bits, with an u to make them unsigned
	local function parse_integer(str--[[#: string]], node--[[#: CExpression]])--[[#: number, number]]
		local s = str:lower()
		local unsigned = false

		if s:sub(-1) == "u" then
			unsigned = true
			s = s:sub(1, -2)
		end

		local n

		if s:find("^0x%x+$") then
			n = tonumber(s:sub(3), 16)
		elseif s:find("^0b[01]+$") then
			n = tonumber(s:sub(3), 2)
		elseif s:find("^0[0-7]*$") then
			n = tonumber(s, 8)
		elseif s:find("^[1-9]%d*$") then
			n = tonumber(s, 10)
		end

		if not n or n >= MOD then fail(node, "malformed number " .. str) end

		return n, (unsigned or n >= 2147483648) and UINT32 or INT32
	end

	-- the id of the type that a cast or a constant gives a value
	local function id_of(typ--[[#: CType]], state--[[#: State]])--[[#: number]]
		local resolved = resolve_typedef(typ, state)

		if resolved.type == "type" and not is_const(typ, state) then
			local name = base_type_name(resolved.modifiers)

			if name == "int" or name == "int32_t" then return INT32 end

			if name == "unsigned int" or name == "uint32_t" then return UINT32 end
		end

		return OTHER
	end

	-- whether sizeof can be taken of the type, LuaJIT errors for void, functions and what is not defined
	local function check_complete(node--[[#: CExpression]], typ--[[#: CType]], state--[[#: State]])
		local resolved = resolve_typedef(typ, state)

		if resolved.type == "function" then fail(node, "a function has no size") end

		if resolved.type == "type" then
			local last = resolved.modifiers[#resolved.modifiers]

			if type(last) == "table" then
				if last.type ~= "enum" and not record_of(resolved, state) then
					fail(node, last.type .. " " .. tostring(last.identifier) .. " is not defined, it has no size")
				end
			elseif base_type_name(resolved.modifiers) == "void" then
				fail(node, "void has no size")
			end
		end
	end

	local comparisons = {
		["<"] = true,
		[">"] = true,
		["<="] = true,
		[">="] = true,
		["=="] = true,
		["!="] = true,
		["&&"] = true,
		["||"] = true,
	}--[[# as Words]]

	-- returns the value as an uint32 or nil when it is not known, the id of its type and its C
	-- type, which sizeof, . and -> need
	-- the id is INT32, UINT32 or OTHER like the type ids of LuaJIT: the larger one of two is the
	-- type of what an operator gives and only INT32 is signed
	function evaluate(node--[[#: CExpression]], state--[[#: State]])--[[#: nil | number, number, nil | CType]]
		local kind = node.Type

		if kind == "expression_c_value" then
			if node.strings then
				local length = 1

				for _, tk in ipairs(node.strings) do
					length = length + #c_string_bytes(tk:GetValueString())
				end

				return nil, OTHER, {type = "array", length = length, size = tostring(length), of = char_type}
			end

			local tk = assert(node:GetToken("value"))
			local str = tk:GetValueString()

			if tk.type == "string" then
				local bytes = c_string_bytes(str)

				if #bytes ~= 1 then fail(node, "a character constant must be one character") end

				local byte = assert(bytes[1])

				-- char is signed
				return to_u32(byte >= 128 and byte - 256 or byte), INT32, int_type
			end

			if str:find("^%d") then
				local n, id = parse_integer(str, node)
				return n, id, id == INT32 and int_type or uint_type
			end

			local constant = state.constants[str]

			if constant then return constant.value, constant.id, constant.ctype end

			if state.externs[str] then return nil, OTHER, state.externs[str] end

			fail(node, str .. " is not a declared constant")
		elseif kind == "expression_dollar_sign" then
			local n = state.dollar_values and state.dollar_values[node]

			if n then return to_u32(n), INT32, int_type end

			return nil, INT32, nil
		elseif kind == "expression_c_paren" then
			return evaluate(node.expression, state)
		elseif kind == "expression_c_cast" then
			-- a cast does not convert the value, it only gives it a type
			local typ = fold_type_name(node.type_name, state)
			local value = evaluate(node.expression, state)
			return value, id_of(typ, state), typ
		elseif kind == "expression_c_sizeof" then
			local typ

			if node.type_name then
				typ = fold_type_name(node.type_name, state)
			else
				local _, _, t = evaluate(assert(node.expression), state)
				typ = t
			end

			local size, align

			if typ then
				check_complete(node, typ, state)
				size, align = size_of(typ, state)
			end

			if node:GetToken("sizeof"):GetValueString() ~= "sizeof" then size = align end

			return size, UINT32, uint_type
		elseif kind == "expression_c_prefix" then
			local op = node:GetToken("operator"):GetValueString()
			local value, id, typ = evaluate(node.right, state)

			if op == "*" then
				if not typ then return nil, OTHER, nil end

				typ = resolve_typedef(typ, state)

				if typ.type ~= "pointer" and typ.type ~= "array" then
					fail(node, "only a pointer can be dereferenced")
				end

				-- what is pointed to is not known, LuaJIT takes 0
				return 0, OTHER, typ.of
			elseif op == "&" then
				return value, OTHER, typ and {type = "pointer", modifiers = {}, of = typ}
			elseif op == "!" then
				if not value then return nil, INT32, int_type end

				return value == 0 and 1 or 0, INT32, int_type
			end

			if not value then return nil, id, typ end

			if op == "-" then
				return to_u32(-value), id, typ
			elseif op == "~" then
				return to_u32(bit.bnot(value)), id, typ
			end

			return value, id, typ
		elseif kind == "expression_c_binary" then
			local op = node:GetToken("operator"):GetValueString()
			local a, a_id = evaluate(node.left, state)
			local b, b_id, b_type = evaluate(node.right, state)

			if op == "," then return b, b_id, b_type end

			if comparisons[op] then
				if not a or not b then return nil, INT32, int_type end

				local result

				if op == "==" then
					result = a == b
				elseif op == "!=" then
					result = a ~= b
				elseif op == "&&" then
					result = a ~= 0 and b ~= 0
				elseif op == "||" then
					result = a ~= 0 or b ~= 0
				else
					if a_id == INT32 and b_id == INT32 then
						a = to_i32(a)
						b = to_i32(b)
					end

					if op == "<" then
						result = a < b
					elseif op == ">" then
						result = a > b
					elseif op == "<=" then
						result = a <= b
					else
						result = a >= b
					end
				end

				return result and 1 or 0, INT32, int_type
			end

			-- shifts keep the type of the left side
			local id = a_id

			if op ~= "<<" and op ~= ">>" then id = math.max(a_id, b_id) end

			local typ = id == INT32 and int_type or uint_type

			if not a or not b then return nil, id, typ end

			if op == "+" then
				return to_u32(a + b), id, typ
			elseif op == "-" then
				return to_u32(a - b), id, typ
			elseif op == "*" then
				return mul32(a, b), id, typ
			elseif op == "/" or op == "%" then
				if b == 0 or (id == INT32 and a == 0x80000000 and b == 0xFFFFFFFF) then
					fail(node, "division by zero or overflow")
				end

				if id == INT32 then
					local x, y = to_i32(a), to_i32(b)
					local q = x / y
					q = q >= 0 and math.floor(q) or math.ceil(q)

					if op == "/" then return to_u32(q), id, typ end

					return to_u32(x - q * y), id, typ
				end

				if op == "/" then return math.floor(a / b), id, typ end

				return a % b, id, typ
			elseif op == "|" then
				return to_u32(bit.bor(a, b)), id, typ
			elseif op == "&" then
				return to_u32(bit.band(a, b)), id, typ
			elseif op == "^" then
				return to_u32(bit.bxor(a, b)), id, typ
			elseif op == "<<" then
				return to_u32(bit.lshift(a, b)), id, typ
			elseif op == ">>" then
				if id == INT32 then return to_u32(bit.arshift(a, b)), id, typ end

				return to_u32(bit.rshift(a, b)), id, typ
			end

			fail(node, "unknown operator " .. op)
		elseif kind == "expression_c_ternary" then
			local condition = evaluate(node.condition, state)
			local a, a_id, a_type = evaluate(node.then_expr, state)
			local b, b_id, b_type = evaluate(node.else_expr, state)
			local id = math.max(a_id, b_id)

			if not condition then return nil, id, a_type end

			if condition ~= 0 then return a, id, a_type end

			return b, id, b_type
		elseif kind == "expression_c_member" then
			-- the static consts of a struct are read through a value of it: ((struct foo *)0)->K
			local _, _, typ = evaluate(node.left, state)

			if not typ then return nil, OTHER, nil end

			local name = node:GetToken("identifier"):GetValueString()
			typ = resolve_typedef(typ, state)

			if node:GetToken("operator"):GetValueString() == "->" then
				if typ.type ~= "pointer" and typ.type ~= "array" then
					fail(node, "-> needs a pointer to a struct or union")
				end

				typ = typ.of
			end

			local record = record_of(typ, state)

			if not record or record.type == "enum" then
				fail(node, "." .. name .. " needs a struct or union that is defined")
			end

			local field = ast_walker.FindField(record, name, state)

			if not field then fail(node, "the struct or union has no member named " .. name) end

			if field.type == "constant" then
				return field.constant.value, field.constant.id, field.of
			end

			if field.bits then fail(node, "the bitfield " .. name .. " can't be read in a constant expression") end

			-- the value of a field is not known, LuaJIT takes 0
			return 0, OTHER, field
		elseif kind == "expression_c_index" then
			local _, _, typ = evaluate(node.left, state)
			local _, _, index_type = evaluate(node.expression, state)
			typ = typ and resolve_typedef(typ, state)
			index_type = index_type and resolve_typedef(index_type, state)

			if typ and (typ.type == "pointer" or typ.type == "array") then
				return 0, OTHER, typ.of
			end

			if index_type and (index_type.type == "pointer" or index_type.type == "array") then
				return 0, OTHER, index_type.of
			end

			if typ and index_type then fail(node, "only a pointer or an array can be indexed") end

			return nil, OTHER, nil
		end

		fail(node, "unknown expression " .. kind)
	end

	-- the value of an integer expression as a lua number, nil if it is not known
	function ast_walker.Evaluate(node--[[#: CExpression]], state--[[#: State]])--[[#: nil | number]]
		local value, id, typ = evaluate(node, state)

		-- what is not an integer is not a constant: "foo", (float)1 or (int *)0
		if typ then
			local resolved = resolve_typedef(typ, state)
			local base = base_type_of(resolved, state)

			if
				resolved.type ~= "type" or
				(
					type(resolved.modifiers[#resolved.modifiers]) ~= "table" and
					(
						not base or
						(
							base.kind ~= "signed" and
							base.kind ~= "unsigned"
						)
					)
				)
			then
				fail(node, "the value is not an integer")
			end
		end

		if not value then return nil end

		return id == INT32 and to_i32(value) or value
	end

	-- static const int K = 1; the value is converted to the type, LuaJIT only allows integers of up to 32 bits
	function ast_walker.MakeConstant(typ--[[#: CType]], node--[[#: CExpression]], state--[[#: State]])--[[#: Constant]]
		local base = base_type_of(typ, state)

		if state.wide_constants and base and base.size > 4 and is_const(typ, state) then
			return {value = nil, id = OTHER, number = nil, ctype = typ}
		end

		if
			not base or
			(
				base.kind ~= "signed" and
				base.kind ~= "unsigned"
			)
			or
			base.size > 4 or
			not is_const(typ, state)
		then
			fail(node, "only a const integer of up to 32 bits can be a constant")
		end

		local value = evaluate(node, state)
		local number

		if value then
			local bits = base.size * 8

			if bits < 32 then
				value = value % 2 ^ bits

				if base.kind == "signed" and value >= 2 ^ (bits - 1) then
					value = to_u32(value - 2 ^ bits)
				end
			end

			number = base.kind == "signed" and to_i32(value) or value
		end

		-- the type of a constant is const, so it is not an int32 or uint32 for the operators
		return {value = value, id = OTHER, number = number, ctype = typ}
	end

	-- enum values count up from the one before, LuaJIT keeps uint32 values that do not fit int32
	-- returns the constants of the fields
	function ast_walker.EnumConstants(node--[[#: CEnum]], state--[[#: State]])--[[#: List<|Constant|>]]
		local value = 0--[[# as nil | number]]
		local id = INT32--[[# as number]]
		local out = {}--[[# as List<|Constant|>]]

		for _, field in ipairs(assert(node.fields)) do
			if field.expression then
				local v, v_id = evaluate(field.expression, state)
				ast_walker.Evaluate(field.expression, state)

				if v_id ~= UINT32 or (v and v < 2147483648) then v_id = INT32 end

				value, id = v, v_id
			end

			local constant = {
				value = value,
				id = id,
				number = value and (id == INT32 and to_i32(value) or value) or nil,
				ctype = id == INT32 and int_type or uint_type,
			}
			-- the constants are global and the next field can use them: enum {A, B = A + 1}
			state.constants[field:GetToken("identifier"):GetValueString()] = constant
			table.insert(out, constant)

			if value then
				value = to_u32(value + 1)

				if value == 0x80000000 then id = UINT32 end
			end
		end

		return out
	end
end

-- finds a field by name, also in the anonymous structs, unions and enums it has
function ast_walker.FindField(record--[[#: Record]], name--[[#: string]], state--[[#: State]])--[[#: nil | CType]]
	for _, field in ipairs(assert(record.fields)) do
		if field.identifier == name then return field end

		if not field.identifier and field.type == "type" then
			local inner = record_of(field, state)

			if inner and inner.type == "enum" then
				-- the values of an anonymous enum are in the struct too
				for _, v in ipairs(inner.fields) do
					if v.identifier == name then
						return {type = "constant", value = v.value, constant = v.constant, of = v.constant.ctype}
					end
				end
			elseif inner then
				local found = ast_walker.FindField(inner, name, state)

				if found then return found end
			end
		end
	end

	return nil
end

-- what the attributes of a list of specifiers or declarator attributes say
-- aligned and vector_size are false when their size is not known
local function read_attributes(list--[[#: List<|CSpecifier|>]], out--[[#: ref Attributes]], state--[[#: State]])--[[#: Attributes]]
	for _, v in ipairs(list) do
		if not v.is_token and v.Type == "expression_attribute_expression" then
			local values = v.attribute_values

			if values.packed then out.packed = true end

			if values.aligned == true then
				-- the largest alignment there is, LuaJIT takes 16
				out.aligned = 16
			elseif values.aligned then
				out.aligned = ast_walker.Evaluate(values.aligned, state) or false

				if out.aligned == 0 then out.aligned = 1 end
			end

			if values.vector_size then
				out.vector_size = ast_walker.Evaluate(values.vector_size, state) or false
			end

			if values.mode then out.mode = values.mode end
		end
	end

	return out
end

do
	local mode_sizes = {Q = 1, H = 2, S = 4, D = 8, T = 16, O = 32}--[[# as Map<|string, number|>]]
	local int_names = {[1] = "int8_t", [2] = "int16_t", [4] = "int32_t", [8] = "int64_t", [16] = "__int128"}--[[# as Map<|number, string|>]]
	local uint_names = {[1] = "uint8_t", [2] = "uint16_t", [4] = "uint32_t", [8] = "uint64_t", [16] = "unsigned __int128"}--[[# as Map<|number, string|>]]

	-- mode(DI) makes an integer 64 bit, vector_size(16) and mode(V4SI) make a number a vector of them
	local function apply_type_attributes(typ--[[#: CType]], attributes--[[#: Attributes]], state--[[#: State]])--[[#: CType]]
		if not attributes.mode and not attributes.vector_size then return typ end

		local base = base_type_of(typ, state)

		if not base or base.kind == "bool" or base.kind == "complex" or base.kind == "pointer" then
			return typ
		end

		local vector_size = attributes.vector_size

		if attributes.mode then
			local mode = attributes.mode:gsub("^__", ""):gsub("__$", "")
			local count, rest = mode:match("^V(%d+)(.*)$")
			rest = rest or mode
			local size = mode_sizes[rest:sub(1, 1)]
			local suffix = rest:sub(2, 2)

			if size and (suffix == "I" or suffix == "F") then
				local name

				if base.kind == "float" then
					name = size == 4 and "float" or size == 8 and "double" or nil
				else
					name = (base.kind == "unsigned" and uint_names or int_names)[size]
				end

				if name then
					typ = {type = "type", modifiers = {name}}
					base = assert(base_types[name])
				end

				if count then vector_size = assert(tonumber(count)) * size end
			end
		end

		-- LuaJIT rounds it down to a power of 2
		if vector_size then vector_size = 2 ^ math.floor(math.log(vector_size) / math.log(2) + 1e-9) end

		if vector_size and vector_size >= base.size then
			local length = math.floor(vector_size / base.size)
			typ = {type = "array", vector = true, length = length, size = tostring(length), of = typ}
		end

		return typ
	end

	local function copy_type(base--[[#: NamedType]])--[[#: NamedType]]
		return {type = "type", modifiers = base.modifiers, dollar_sign = base.dollar_sign}
	end

	local function is_static(base--[[#: NamedType]])--[[#: boolean]]
		for _, word in ipairs(base.modifiers) do
			if word == "static" then return true end
		end

		return false
	end

	local function merge_attributes(list--[[#: List<|CSpecifier|>]], base--[[#: Attributes]], state--[[#: State]])--[[#: Attributes]]
		local attributes = read_attributes(list, {}, state)

		if attributes.packed == nil then attributes.packed = base.packed end

		if attributes.aligned == nil then attributes.aligned = base.aligned end

		if attributes.vector_size == nil then attributes.vector_size = base.vector_size end

		if attributes.mode == nil then attributes.mode = base.mode end

		return attributes
	end

	-- attributes are the ones of the specifiers before it: __declspec(align(16)) struct foo {}
	local function record_type(node--[[#: CRecord]], state--[[#: State]], attributes--[[#: Attributes]])--[[#: Record]]
		local identifier = node:GetToken("identifier")
		local out = {
			type = node.Type == "expression_union" and "union" or "struct",
			identifier = identifier and identifier:GetValueString() or nil,
		}--[[# as Record]]

		if node.fields then
			attributes = merge_attributes(node.attributes, attributes, state)
			read_attributes(assert(node.postfix_attributes), attributes, state)
			out.packed = attributes.packed
			out.aligned = attributes.aligned
			out.pack = node.pack
			local fields = {}--[[# as List<|CType|>]]
			out.fields = fields
			local field_count = #node.fields

			for i, field in ipairs(node.fields) do
				local base, _, base_attributes = specifiers_type(field.specifiers, state)

				-- an anonymous struct or union, its fields are the fields of this one
				if not field.declarators[1] then
					if type(base.modifiers[#base.modifiers]) ~= "table" then
						fail(field, "a field must have a name")
					end

					table.insert(fields, copy_type(base))
				end

				for _, decl in ipairs(field.declarators) do
					local attributes = merge_attributes(decl.attributes, base_attributes, state)
					local typ = apply_type_attributes(copy_type(base), attributes, state)
					local name--[[#: Name]]

					if decl.declarator then
						typ, name = fold_declarator(decl.declarator, typ, state)
					end

					if decl.default_expression then
						local constant = ast_walker.MakeConstant(typ, decl.default_expression, state)
						typ = {
							type = "constant",
							value = constant.number,
							constant = constant,
							expression = decl.default_expression,
							of = typ,
						}
					elseif is_static(base) then
						fail(decl, "a static field must be a constant: static const int x = 1")
					elseif typ.type == "function" then
						fail(decl, "a field can't be a function")
					else
						if
							typ.type == "array" and
							(
								typ.size == "" or
								typ.size == "?"
							)
							and
							i ~= field_count
						then
							fail(decl, "only the last field can be an array without a size")
						end

						if decl.bitfield_expression then
							local base_info = base_type_of(typ, state)

							if
								not base_info or
								(
									base_info.kind ~= "signed" and
									base_info.kind ~= "unsigned" and
									base_info.kind ~= "bool"
								)
								or
								base_info.size > 4
							then
								fail(decl, "only an integer of up to 32 bits can be a bitfield")
							end

							local bits = ast_walker.Evaluate(decl.bitfield_expression, state)

							if bits then
								if
									bits < 0 or
									bits > (
										base_info.kind == "bool" and
										1 or
										base_info.size * 8
									)
									or
									(
										bits == 0 and
										name
									)
								then
									fail(decl, "a bitfield of this type can't be " .. bits .. " bits wide")
								end

								typ.bits = bits
							else
								typ.bits_unknown = true
							end
						end

						typ.field_packed = attributes.packed
						typ.field_aligned = attributes.aligned
					end

					-- an unnamed bitfield is padding
					typ.padding = not decl.declarator
					typ.identifier = name
					table.insert(fields, typ)
				end
			end

			if out.identifier then state.records[out.type .. " " .. out.identifier] = out end
		end

		return out
	end

	local function enum_type(node--[[#: CEnum]], state--[[#: State]])--[[#: Enum]]
		local identifier = node:GetToken("identifier")
		local out = {
			type = "enum",
			fields = {},
			identifier = identifier and identifier:GetValueString() or nil,
		}--[[# as Enum]]

		local fields = node.fields

		if fields then
			local constants = ast_walker.EnumConstants(node, state)

			for i, field in ipairs(fields) do
				local name = field:GetToken("identifier"):GetValueString()
				local constant = assert(constants[i])
				table.insert(
					state.pending_constants,
					{
						typ = {type = "constant", value = constant.number, constant = constant, enum = out, of = constant.ctype},
						name = name,
						node = field,
					}
				)
				table.insert(
					out.fields,
					{
						type = "enum_field",
						identifier = name,
						expression = field.expression,
						value = constant.number,
						constant = constant,
					}
				)
			end

			if out.identifier then state.records["enum " .. out.identifier] = out end
		end

		return out
	end

	-- returns the type, whether the specifiers declare a typedef and what their attributes say
	function specifiers_type(specifiers--[[#: List<|CSpecifier|>]], state--[[#: State]])--[[#: NamedType, boolean, Attributes]]
		local modifiers = {}--[[# as List<|string | Record | Enum|>]]
		local dollar_sign--[[#: nil | DollarSign]]
		local is_typedef = false
		local attributes = {}--[[# as Attributes]]

		for _, v in ipairs(specifiers) do
			if v.is_token then
				-- typedef says what the declaration is, not what the type is
				if v:ValueEquals("typedef") then
					is_typedef = true
				else
					table.insert(modifiers, v:GetValueString())
				end
			elseif v.Type == "expression_struct" or v.Type == "expression_union" then
				table.insert(modifiers, record_type(v, state, attributes))
			elseif v.Type == "expression_enum" then
				table.insert(modifiers, enum_type(v, state))
			elseif v.Type == "expression_dollar_sign" then
				table.insert(modifiers, "$")
				dollar_sign = v
			elseif v.Type == "expression_attribute_expression" then
				read_attributes({v}, attributes, state)
			end
		end

		return {type = "type", modifiers = modifiers, dollar_sign = dollar_sign}, is_typedef, attributes
	end

	local function parameter_types(parameters--[[#: List<|CDeclaration|>]], state--[[#: State]])--[[#: List<|CType|>]]
		local args = {}--[[# as List<|CType|>]]

		for _, param in ipairs(parameters) do
			if param:GetToken("...") then
				table.insert(args, {type = "va_list"})
			else
				local base = specifiers_type(param.specifiers, state)
				local decl = param.declarators[1]

				if decl and decl.declarator then
					local typ, name = fold_declarator(decl.declarator, base, state)
					typ.identifier = name
					table.insert(args, typ)
				elseif not (base.modifiers[1] == "void" and not base.modifiers[2] and not parameters[2]) then
					-- (void) takes nothing
					table.insert(args, base)
				end
			end
		end

		return args
	end

	-- the outermost declarator node says what the type is made into first:
	-- in int *x[3] it is the pointer, x is an array of 3 pointers to int
	-- returns the type and the declared name
	function fold_declarator(node--[[#: false | CDeclarator]], typ--[[#: CType]], state--[[#: State]])--[[#: CType, Name]]
		while node do
			local kind = node.Type

			if kind == "expression_c_identifier" then
				return typ, node:GetToken("identifier"):GetValueString()
			elseif kind == "expression_dollar_sign" then
				-- the name is the string argument that fills it, which only the analyzer knows
				return typ, node
			elseif kind == "expression_c_pointer" then
				if resolve_typedef(typ, state).type == "reference" then
					fail(node, "a pointer can't point to a reference")
				end

				local modifiers = {}--[[# as List<|string|>]]

				for _, v in ipairs(node.attributes) do
					if v.is_token then table.insert(modifiers, v:GetValueString()) end
				end

				typ = {type = "pointer", modifiers = modifiers, of = typ}
			elseif kind == "expression_c_reference" then
				if resolve_typedef(typ, state).type == "reference" then
					fail(node, "a reference can't refer to a reference")
				end

				typ = {type = "reference", of = typ}
			elseif kind == "expression_c_array" then
				if typ.type == "function" then fail(node, "an array can't hold functions") end

				if resolve_typedef(typ, state).type == "reference" then
					fail(node, "an array can't hold references")
				end

				if typ.type == "array" and typ.size == "" then
					fail(node, "only the outermost array can leave out its size")
				end

				local size = node.expression
				local length = nil--[[# as nil | number]]
				local dollar_sign = nil--[[# as nil | DollarSign]]

				if size and size.Type == "expression_dollar_sign" then
					dollar_sign = size
					length = state.dollar_values and state.dollar_values[size] or nil
				elseif size then
					length = ast_walker.Evaluate(size, state)

					if length and (length < 0 or length >= 2147483648) then
						fail(size, "the size of an array can't be " .. length)
					end
				end

				typ = {
					type = "array",
					size = size and ast_walker.Render(size) or "",
					length = length,
					dollar_sign = dollar_sign,
					of = typ,
				}
			elseif kind == "expression_c_function" then
				if typ.type == "function" or typ.type == "array" then
					fail(
						node,
						"a function can't return " .. (typ.type == "array" and "an array" or "a function")
					)
				end

				typ = {
					type = "function",
					args = parameter_types(node.parameters, state),
					rets = {type = "root", of = typ},
				}
			end

			node = node.declarator
		end

		return typ
	end

	-- ... is what Walk was given to give it
	--[[#local type Callback = function=(
		typ: CType,
		name: Name,
		is_typedef: boolean,
		node: Node,
		...: ...any
	)>()]]

	local function flush_constants(state--[[#: State]], callback--[[#: Callback]], ...--[[#: ...any]])
		local pending = state.pending_constants

		if not pending[1] then return end

		state.pending_constants = {}

		for _, v in ipairs(pending) do
			callback(v.typ, v.name, false, v.node, ...)
		end
	end

	-- callback(type, name, is_typedef, node, ...) is called for every declared name, for every enum
	-- value (a "constant" with .enum) and for a struct, union or enum that is declared without a
	-- name (node is the declarator, the enum field or the declaration)
	-- the name is the $ node when it is given as an argument
	function ast_walker.Walk(root--[[#: RootNode]], state--[[#: State]], callback--[[#: Callback]], ...--[[#: ...any]])
		state.pending_constants = {}

		for _, node in ipairs(root.statements) do
			if node.Type == "expression_c_declaration" and node.specifiers[1] then
				local base, is_typedef, base_attributes = specifiers_type(node.specifiers, state)
				flush_constants(state, callback, ...)

				if not node.declarators[1] then
					local record = base.modifiers[#base.modifiers]
					callback(base, type(record) == "table" and record.identifier or nil, is_typedef, node, ...)
				end

				for _, decl in ipairs(node.declarators) do
					local attributes = merge_attributes(decl.attributes, base_attributes, state)
					local typ, name = fold_declarator(decl.declarator, apply_type_attributes(copy_type(base), attributes, state), state)

					if attributes.aligned ~= nil then typ.aligned = attributes.aligned end

					flush_constants(state, callback, ...)

					if decl.default_expression then
						local constant = ast_walker.MakeConstant(typ, decl.default_expression, state)
						typ = {
							type = "constant",
							value = constant.number,
							constant = constant,
							expression = decl.default_expression,
							of = typ,
						}

						if type(name) == "string" then state.constants[name] = constant end
					elseif is_static(base) and typ.type ~= "function" then
						fail(decl, "a static declaration must be a constant: static const int x = 1")
					elseif type(name) == "string" then
						if is_typedef then
							state.typedefs[name] = typ
						else
							state.externs[name] = typ
						end
					end

					callback(typ, name, is_typedef, decl, ...)
				end
			end
		end
	end
end

return ast_walker
