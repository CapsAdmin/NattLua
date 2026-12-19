local preprocess = require("nattlua.definitions.lua.ffi.preprocessor.preprocessor")
local Lexer = require("nattlua.lexer.lexer").New
local Parser = require("nattlua.definitions.lua.ffi.parser").New
local Code = require("nattlua.code").New
local Emitter = require("nattlua.definitions.lua.ffi.emitter").New
local ast_walker = require("nattlua.definitions.lua.ffi.ast_walker")
local buffer = require("string.buffer")

local function build_lua(c_header, expanded_defines, extra_lua, options)
	options = options or {}
	-- Options:
	--   collect_metadata: boolean - if true, returns metadata about enums and structs as second return value
	local code = Code(c_header, "test.c")
	local lex = Lexer(code)
	local tokens = lex:GetTokens()
	local parser = Parser(tokens, code)
	local ast = parser:ParseRootNode()
	local buf = buffer.new()
	local typedefs = {}
	local valid_qualifiers = {
		["void"] = true,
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
		["ptrdiff_t"] = true,
		["ssize_t"] = true,
		["wchar_t"] = true,
		["int64_t"] = true,
		["uint64_t"] = true,
		["long long"] = true,
		["long long int"] = true,
		["signed long long"] = true,
		["signed long long int"] = true,
		["unsigned long long"] = true,
		["unsigned long long int"] = true,
		["const"] = true,
		["volatile"] = true,
		["restrict"] = true,
	}
	local lua_keywords = {
		["and"] = true,
		["break"] = true,
		["do"] = true,
		["else"] = true,
		["elseif"] = true,
		["end"] = true,
		["false"] = true,
		["for"] = true,
		["function"] = true,
		["if"] = true,
		["in"] = true,
		["local"] = true,
		["nil"] = true,
		["not"] = true,
		["or"] = true,
		["repeat"] = true,
		["return"] = true,
		["then"] = true,
		["true"] = true,
		["until"] = true,
		["while"] = true,
	}
	local typedefss = {}
	-- Track function pointer typedefs
	local function_ptr_typedefs = {}
	-- Track enum typedefs (these become Lua tables, not ffi types)
	local enum_typedefs = {}
	-- Metadata collection (when options.collect_metadata is true)
	-- Maps enum type name -> { prefix = "VK_...", values = { {name="SUFFIX", value=numeric_value}, ... } }
	local enum_metadata = {}
	-- Maps struct name -> { fields = { {name=..., type_name=...}, ... } }
	local struct_metadata = {}
	-- Maps a typedef name -> the enum or struct typedef it renames
	local type_aliases = {}

	-- the name of the type a field is declared with, nil for pointers and the types C has
	local function get_field_type_name(decl)
		if decl.type == "root" then return get_field_type_name(decl.of) end

		if decl.type == "array" then return get_field_type_name(decl.of) end

		if decl.type == "pointer" then return nil end -- pointers are not translated
		if decl.type == "type" then
			for i = #decl.modifiers, 1, -1 do
				local mod = decl.modifiers[i]

				if
					type(mod) == "string" and
					not valid_qualifiers[mod] and
					mod ~= "const" and
					mod ~= "volatile"
				then
					return mod
				end
			end
		end

		return nil
	end

	-- Helper to check if a field declaration is a pointer type
	local function is_pointer_type(decl)
		if decl.type == "root" then return is_pointer_type(decl.of) end

		if decl.type == "pointer" then return true end

		return false
	end

	-- Helper to check if a type is a Vulkan/custom type that needs parameterization
	local function is_custom_type(type_name)
		return typedefss[type_name]
	end

	-- Track which struct/union types have been fully defined (not just forward declared)
	local defined_structs = {}

	-- Emit a type reference, either as-is or as $ with parameterization
	-- self_struct: name of the struct being defined (for self-referential structs)
	-- keep_const: if true, keep const/volatile qualifiers (needed for pointer base types like const char*)
	local function emit_type_ref(decl, parameterized, self_struct, keep_const)
		if decl.type == "root" then
			return emit_type_ref(decl.of, parameterized, self_struct, keep_const)
		end

		if decl.type == "type" then
			local buf = buffer.new()

			for i, mod in ipairs(decl.modifiers) do
				if type(mod) == "string" then
					if self_struct and mod == self_struct then
						-- Self-referential struct: use struct tag name for forward reference
						-- Don't parameterize it
						buf:put("struct ", mod, " ")
					elseif enum_typedefs[mod] then
						-- Enum types become Lua tables, so use uint32_t in FFI structs
						buf:put("uint32_t ")
					elseif is_custom_type(mod) and parameterized then
						buf:put("$ ")
						table.insert(parameterized, mod)
					elseif is_custom_type(mod) then
						buf:put("$ ")
					elseif not keep_const and (mod == "const" or mod == "volatile") then

					-- Skip const/volatile for non-pointer struct fields to avoid LuaJIT issues
					else
						buf:put(mod, " ")
					end
				elseif type(mod) == "table" and (mod.type == "struct" or mod.type == "union") then
					-- Handle anonymous or named struct/union in type position
					-- If it's a self-reference, use the tag name directly
					if self_struct and mod.identifier == self_struct then
						buf:put(mod.type, " ", mod.identifier, " ")
					else
						buf:put(mod.type, " ")

						if mod.identifier then buf:put(mod.identifier, " ") end
					end
				end
			end

			return tostring(buf)
		elseif decl.type == "pointer" then
			local buf = buffer.new()
			-- Pass keep_const=true to preserve const for pointer base types (e.g., const char*)
			local base = emit_type_ref(decl.of, parameterized, self_struct, true)
			-- Trim trailing whitespace from base
			base = base:gsub("%s+$", "")
			buf:put(base)
			buf:put("*")

			for _, mod in ipairs(decl.modifiers or {}) do
				if type(mod) == "string" then
					if not keep_const and (mod == "const" or mod == "volatile") then

					-- Skip const/volatile on the pointer itself when not keeping const
					else
						buf:put(" ", mod)
					end
				end
			end

			return tostring(buf)
		elseif decl.type == "array" then
			-- int x[2][3] is an array of 2 arrays of 3, the outermost size is written first
			local dims = buffer.new()

			while decl.type == "array" do
				dims:put("[", decl.size or "", "]")
				decl = decl.of
			end

			local base = emit_type_ref(decl, parameterized, self_struct, keep_const)
			return base:gsub("%s+$", "") .. tostring(dims)
		end

		return ""
	end

	-- Emit a complete declaration
	local function emit(decl, ident, is_typedef)
		if decl.type == "root" then return emit(decl.of, ident, is_typedef) end

		-- Handle function pointer typedefs (e.g., typedef void (*PFN_foo)(...))
		if decl.type == "pointer" and decl.of and decl.of.type == "function" then
			-- Function pointer typedef - use ffi.typeof
			local buf = buffer.new()
			local params = {}
			local func = decl.of
			buf:put("mod.", ident, " = ffi.typeof([[")
			buf:put(emit_type_ref(func.rets, params))
			buf:put("(*)(")

			for i, arg in ipairs(func.args) do
				buf:put(emit_type_ref(arg, params))

				if i < #func.args then buf:put(", ") end
			end

			buf:put(")]]")

			for _, param in ipairs(params) do
				buf:put(", mod.", param)
			end

			buf:put(")")
			typedefss[ident] = true
			function_ptr_typedefs[ident] = true
			return tostring(buf)
		end

		-- Handle pointer/array typedefs (e.g., typedef struct Foo* VkBuffer)
		if decl.type == "pointer" or decl.type == "array" then
			-- Check if this is an opaque handle (struct without definition)
			local is_opaque = false

			if decl.type == "pointer" and decl.of and decl.of.type == "type" then
				for _, mod in ipairs(decl.of.modifiers) do
					if type(mod) == "table" and (mod.type == "struct" or mod.type == "union") then
						-- Opaque handle: struct/union mentioned but not defined (no fields)
						if not mod.fields then
							is_opaque = true

							break
						end
					end
				end
			end

			local buf = buffer.new()
			local params = {}
			buf:put("mod.", ident, " = ffi.typeof([[")

			if is_opaque then
				-- Use void* for opaque handles
				buf:put("void*")
			else
				-- a space keeps int[2] from closing the long string early: [[int[2] ]]
				buf:put(emit_type_ref(decl, params), " ")
			end

			buf:put("]]")

			for _, param in ipairs(params) do
				buf:put(", mod.", param)
			end

			buf:put(")")
			typedefss[ident] = true
			return tostring(buf)
		end

		if decl.type == "type" then
			-- Check if this is a struct/union/enum definition
			for _, v in ipairs(decl.modifiers) do
				if type(v) == "table" then
					if v.type == "enum" then
						local buf = buffer.new()
						buf:put("mod.", ident, " = {\n")

						-- the values are evaluated, so the enum does not need to refer to its other fields
						local values = {}

						for _, field in ipairs(v.fields or {}) do
							buf:put("\t", field.identifier, " = ", tostring(field.value), ",\n")
							table.insert(values, {name = field.identifier, value = field.value})
						end

						if v.fields and options.collect_metadata then
							enum_metadata[ident] = {values = values}
						end

						buf:put("}")

						enum_typedefs[ident] = true
						typedefss[ident] = true
						return tostring(buf)
					elseif v.type == "struct" or v.type == "union" then
						local buf = buffer.new()
						local params = {}
						local struct_name = ident or v.identifier
						-- Mark this struct as being defined (not just declared)
						typedefss[struct_name] = true
						-- Collect struct field metadata
						local field_metadata = {}

						if v.fields and options.collect_metadata then
							for _, field in ipairs(v.fields) do
								if field.identifier then
									local type_name = get_field_type_name(field)
									local is_ptr = is_pointer_type(field)
									table.insert(
										field_metadata,
										{name = field.identifier, type_name = type_name, is_pointer = is_ptr}
									)
								end
							end

							struct_metadata[struct_name] = {fields = field_metadata}
						end

						buf:put("mod.", struct_name, " = ffi.typeof([[", v.type)

						if v.fields then
							buf:put(" {\n")

							for _, field in ipairs(v.fields) do
								buf:put("\t")
								-- Check if this field is self-referential
								local is_self_ref = false

								local function check_self_ref(decl)
									if decl.type == "root" then
										return check_self_ref(decl.of)
									elseif decl.type == "pointer" or decl.type == "array" then
										-- Only replace if it's a pointer to self
										if decl.type == "pointer" then
											return check_self_ref(decl.of)
										end
									elseif decl.type == "type" then
										for _, mod in ipairs(decl.modifiers) do
											if mod == struct_name then
												return true
											elseif type(mod) == "table" and mod.identifier == struct_name then
												return true
											end
										end
									end

									return false
								end

								is_self_ref = check_self_ref(field)
								-- Extract array dimensions if present
								local array_dims = {}
								local base_decl = field

								while base_decl do
									if base_decl.type == "root" then
										base_decl = base_decl.of
									elseif base_decl.type == "array" then
										table.insert(array_dims, base_decl.size or "")
										base_decl = base_decl.of
									else
										break
									end
								end

								local field_type

								if is_self_ref then
									-- Use void* for self-referential pointers
									-- Navigate to the pointer declaration
									local ptr_decl = field

									if field.type == "root" then ptr_decl = field.of end

									if ptr_decl.type == "pointer" then
										-- Collect all const/volatile modifiers
										local quals = {}

										-- Check for const in the pointed-to type
										if ptr_decl.of and ptr_decl.of.type == "type" then
											for _, mod in ipairs(ptr_decl.of.modifiers or {}) do
												if mod == "const" or mod == "volatile" then
													table.insert(quals, mod)
												end
											end
										end

										-- Build the type string
										if #quals > 0 then
											field_type = table.concat(quals, " ") .. " void*"
										else
											field_type = "void*"
										end
									else
										field_type = emit_type_ref(field, params, struct_name)
									end
								else
									-- Get base type without array dimensions
									local base_type_decl = field

									while base_type_decl.type == "root" or base_type_decl.type == "array" do
										if base_type_decl.type == "root" then
											base_type_decl = base_type_decl.of
										elseif base_type_decl.type == "array" then
											base_type_decl = base_type_decl.of
										end
									end

									field_type = emit_type_ref(base_type_decl, params, struct_name)
								end

								-- Trim whitespace
								field_type = field_type:gsub("%s+$", "")
								buf:put(field_type)

								if field.identifier then buf:put(" ", field.identifier) end

								-- Add array dimensions after identifier
								for _, dim in ipairs(array_dims) do
									buf:put("[", dim, "]")
								end

								if field.bits_unknown then
									error("the width of bitfield " .. tostring(field.identifier) .. " in " .. struct_name .. " is not a constant")
								end

								if field.bits then buf:put(" : ", field.bits) end

								buf:put(";\n")
							end

							buf:put("}]]")
						else
							buf:put("]]")
						end

						-- Add parameterized types
						for _, param in ipairs(params) do
							buf:put(", mod.", param)
						end

						if v.fields then
							buf:put(")\n")
							buf:put(
								"ffi.metatype(mod.",
								struct_name,
								", {__tostring = function(s) return ('struct " .. struct_name .. "[%p]'):format(s) end,__new = function(T, t) \n"
							)

							if v.type == "union" then
								-- For unions: create object, then assign whichever field is provided
								buf:put("local obj = N(T)\n")
								buf:put("if not t then return obj end\n")

								for i, field in ipairs(v.fields) do
									if field.identifier then
										if lua_keywords[field.identifier] then
											buf:put(
												"obj['",
												field.identifier,
												"'] = t['",
												field.identifier,
												"']"
											)
										else
											buf:put(
												"obj.",
												field.identifier,
												" = t.",
												field.identifier
											)
										end

										buf:put("\n")
									end
								end

								buf:put("return obj\n")
							else
								-- For structs: use field-by-field assignment to avoid LuaJIT NYI
								-- issues with union members (same pattern as unions above)
								buf:put("local obj = N(T)\n")
								buf:put("if not t then return obj end\n")

								for i, field in ipairs(v.fields) do
									if field.identifier then
										if lua_keywords[field.identifier] then
											buf:put(
												"obj['",
												field.identifier,
												"'] = t['",
												field.identifier,
												"']\n"
											)
										else
											buf:put(
												"obj.",
												field.identifier,
												" = t.",
												field.identifier,
												"\n"
											)
										end
									end
								end

								buf:put("return obj\n")
							end

							buf:put("end,\n})")
						end

						return tostring(buf)
					end
				end
			end

			-- an alias of an enum is the same lua table, an alias of a struct is noted for the builders
			local target = get_field_type_name(decl)

			if target and enum_typedefs[target] then
				enum_typedefs[ident] = true
				type_aliases[ident] = target
				return "mod." .. ident .. " = mod." .. target
			end

			if target and struct_metadata[target] then type_aliases[ident] = target end

			-- Simple typedef
			local buf = buffer.new()
			local params = {}
			buf:put("mod.", ident, " = ffi.typeof([[")
			buf:put(emit_type_ref(decl, params))
			buf:put("]]")

			-- Add parameterized types
			for _, param in ipairs(params) do
				buf:put(", mod.", param)
			end

			buf:put(")")
			typedefss[ident] = true
			return tostring(buf)
		elseif decl.type == "function" then
			local buf = buffer.new()
			local params = {}
			buf:put("ffi.cdef([[")
			buf:put(emit_type_ref(decl.rets, params))
			buf:put(" ", ident, "(")

			for i, arg in ipairs(decl.args) do
				buf:put(emit_type_ref(arg, params))

				if i < #decl.args then buf:put(", ") end
			end

			buf:put(");]]")

			-- Add parameterized types
			for _, param in ipairs(params) do
				buf:put(", mod.", param)
			end

			buf:put(")")
			return tostring(buf)
		end

		error(
			"Unhandled declaration type: " .. tostring(decl.type) .. " for identifier: " .. tostring(ident)
		)
	end

	-- Initialize output buffer with header
	buf:put("local ffi = require(\"ffi\")\n")
	buf:put("local N = ffi.new\n")
	buf:put("local mod = {}\n\n")

	if extra_lua then buf:put(extra_lua, "\n\n") end

	if expanded_defines then
		buf:put("do -- Preprocessor Definitions\n")
		local sorted = {}

		for k, v in pairs(expanded_defines) do
			table.insert(sorted, {key = v.key, val = v.val})
		end

		table.sort(sorted, function(a, b)
			return a.key < b.key
		end)

		for _, def in ipairs(sorted) do
			buf:put("\tmod.", def.key, " = ", def.val, "\n")
		end

		buf:put("end\n")
	end

	-- Single pass: emit all declarations in order
	local state = ast_walker.NewState()
	state.wide_constants = true

	ast_walker.Walk(ast, state, function(decl, ident, is_typedef)
		if decl.type == "constant" then
			-- the values of an enum are in the table of the enum, a 64 bit constant is written as it is: 1ULL
			if not decl.enum then
				buf:put("mod.", ident, " = ", decl.value and tostring(decl.value) or ast_walker.Render(decl.expression), "\n")
			end

			return
		end

		-- variables are not bound
		if not is_typedef and decl.type ~= "function" then return end

		local result = emit(decl, ident, is_typedef)

		if result and result ~= "" then buf:put(result, "\n") end
	end)

	-- Add return statement
	buf:put("\nreturn mod\n")

	if options.collect_metadata then
		return tostring(buf), {enums = enum_metadata, structs = struct_metadata, aliases = type_aliases}
	end

	return tostring(buf)
end

return build_lua
