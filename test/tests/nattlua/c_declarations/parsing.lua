-- http://unixwiz.net/techtips/reading-cdecl.html
-- https://eli.thegreenplace.net/2007/11/24/the-context-sensitivity-of-cs-grammar/
-- http://benno.id.au/blog/2011/03/10/c-declarations
-- https://c-faq.com/decl/spiral.anderson.html
-- https://cdecl.org/
--[[
	
lj_cparse.c order of parsing

	read attributes:
		const, volatile, restrict, extension, attribute, asm, declspec, ccdecl
		if first, goto end_decl

	try read struct
	try read union
	try read enum
	try read identifier
	try read $

	cp_declarator:
		try *
			read attributes:
		
		try (
			if abstract read function

			cp_declarator
			expect )
		
		try identifier -- direct declarator
		try 
		

]]
if false then
	--[=[
            unsigned long long * (* (* *NAME [1][2])(char *))[3][4];
			|                  | \| \| |NAME is               |  |
			|                  |  |  | |     [1] array1       |  |      
			|                  |  |  | |        [2] of array2 |  | 
			|				   |  |  | * pointer to           |  | 
			|			       |  |  (* pointer to function(char *) returning
			|				   | (* a pointer to              |  |
			|				   |                             [3] array3 of
			|		           |                                [4] array4 of
			|				   * pointing to
			unsigned long long
									
			array1 of array2 of pointer to pointer to function (pointer to char) returning pointer to array3 of array4 of pointer to unsigned long long

											

			unsigned long long * (* (* *NAME |[1][2])(char *))[3][4];
											 |array1
		it's read in the following order:

			#                                                           unsigned long long  #                                   
			#                                                        *  |                   #                 
			#                                                        |  |                   #                 
			#                                       (*               |  |                   #                 
			#                                        |               |  |                   #                 
			#                        (*              |               |  |                   #                 
			#                     *   |              |               |  |                   #                 
			# 1 NAME  2    3      4   5  6           7  8     9     10  11                  #                  
			#         [1]  |             |              |     |                             #       
			#              [2]           |              |     |                             #       
			#                            |              |     |                             #       
			#                            (char *)))     |     |                             #       
			#                                           |     |                             #       
			#                                           [3]   |                             #       
			#                                                 [4]                           #          
		-------
        the above but collapsed in lines:
            NAME = [1][2]**( function( *char )( *[3][4]* unsigned long long ) )
		
		-------
		array1 of array2 of pointer to pointer to function (pointer to char) returning pointer to array3 of array4 of pointer to unsigned long long
		human description:
			array1 of			
				array2 of 
					pointer to 
						pointer to 
							(function(pointer to char)  
								pointer to
									array3 of 
										array4 of 
										pointer to 
										unsigned long long
							)

		
    ]=]
	local NAME = Array1(
		Array2(
			Pointer(
				Pointer(Function({Pointer(char)}, Pointer(Array3(Array4(Pointer("unsigned long long"))))))
			)
		)
	)
	local NAME = Array1(
		Array2(
			Pointer(
				Pointer(
					Function(
						-- arguments
						{Pointer(char)},
						-- return type
						Pointer(Array3(Array4(Pointer("unsigned long long"))))
					)
				)
			)
		)
	)
end

local Lexer = require("nattlua.lexer.lexer").New
local Parser = require("nattlua.definitions.lua.ffi.parser").New
local Emitter = require("nattlua.definitions.lua.ffi.emitter").New
local ast_walker = require("nattlua.definitions.lua.ffi.ast_walker")
local Code = require("nattlua.code").New
local type = _G.type
local pairs = _G.pairs

do
	local blacklist = {
		code_start = true,
		code_stop = true,
		parent = true,
		environment = true,
		Buffer = true,
		Code = true,
	}
	local priority = {
		"tokens",
		"modifiers",
		"pointers",
	}

	local function write(state, str, index)
		str = ("\t"):rep(state.level) .. str

		if index then
			table.insert(state.buffer, index, str)
		else
			table.insert(state.buffer, str)
		end
	end

	local function print_field(state, tbl, k, v)
		if blacklist[k] then return end

		write(state, k .. " = " .. tostring(v) .. "\n")
	end

	local print_node_internal

	local function print_kv(state, k, v)
		if not blacklist[k] and not state.done[v] and type(v) == "table" and next(v) then
			write(state, k .. ": \n")
			state.level = state.level + 1
			state.done[v] = true
			print_node_internal(state, v, k)
			state.level = state.level - 1
			write(state, "\n")
		end
	end

	function print_node_internal(state, node, k)
		if type(node) == "table" then
			-- token
			if node.is_whitespace == false then
				write(state, tostring(node))
				return
			end

			if k == "tokens" then
				local tokens = {}

				for i, v in pairs(node) do
					if type(v) == "table" then
						table.insert(tokens, i .. "=" .. tostring(v.value))
					else
						table.insert(tokens, i .. "=" .. tostring(v))
					end
				end

				write(state, table.concat(tokens, " "))
				return
			end
		end

		for k, v in pairs(node) do
			if type(v) ~= "table" then print_field(state, node, k, v) end
		end

		for _, key in ipairs(priority) do
			if node[key] ~= nil then print_kv(state, key, node[key]) end
		end

		for k, v in pairs(node) do
			print_kv(state, k, v)
		end
	end

	_G.print_node = function(node)
		local state = {level = 0, buffer = {}, done = {}}
		print_node_internal(state, node)
		print(table.concat(state.buffer))
	end
end

local name_id = 0
local field_id = 0
local var_id = 0

local function test(c_code, error_level)
	error_level = error_level or 2
	local start, stop = c_code:find("%%%b{}")

	if start then
		local pattern = c_code:sub(start, stop):sub(3, -2)

		for what in (pattern .. "|"):gmatch("([^|]-)%|") do
			test(c_code:sub(1, start - 1) .. what .. c_code:sub(stop + 1), error_level + 1)
		end

		return
	end

	local using_name = false
	local using_field = false
	local using_var = false
	c_code = c_code:gsub("NAME", function()
		name_id = name_id + 1
		using_name = true
		return "NAME" .. name_id
	end)
	c_code = c_code:gsub("FIELD", function()
		field_id = field_id + 1
		using_field = true
		return "FIELD" .. field_id
	end)
	c_code = c_code:gsub("TYPE", function()
		var_id = var_id + 1
		using_var = true
		return "TYPE" .. var_id
	end)

	if jit and false then
		local ffi = require("ffi")
		ffi.cdef(c_code)
	end

	local code = Code(c_code, "test.c")
	local lex = Lexer(code)
	local tokens = lex:GetTokens()
	local parser = Parser(tokens, code)
	local ast = parser:ParseRootNode()

	if using_name then
		local first_name

		ast_walker.Walk(ast, ast_walker.NewState(), function(t, name)
			-- the values of an enum are declared too
			if not t.enum then first_name = first_name or name or false end
		end)

		if not first_name or not first_name:find("NAME") then
			print_node(ast)
			print(c_code)
			error("the first declared name is " .. tostring(first_name), error_level)
		end
	end

	do -- check if we stored all tokens into the ast
		local function find_all_tokens(tbl, out, done)
			done = done or {}

			for _, v in pairs(tbl) do
				if type(v) == "table" then
					if v.is_token then
						out[v] = v
					else
						if not done[v] then
							done[v] = true
							find_all_tokens(v, out, done)
						end
					end
				end
			end
		end

		local found = {}
		find_all_tokens(ast, found)

		for _, token in ipairs(tokens) do
			if not found[token] then
				error(
					code:BuildSourceCodePointMessage(
						"token " .. tostring(token) .. " was not consumed anywhere",
						token.start,
						token.stop
					),
					error_level
				)
			end
		end
	end

	local emitter = Emitter({skip_translation = true})
	local res = emitter:BuildCode(ast)

	if res ~= c_code then
		print_node(ast)
		print("expected\n", c_code)
		print("got\n", res)
		diff(c_code, res)
		error("UH OH", error_level)
	end

	if ast.statements[2].Type == "statement_end_of_file" then
		return ast.statements[1]
	end

	return ast
end

local function test_field(code)
	test([[ %{struct|union} TYPE { ]] .. code .. [[ }; ]])
end

local function test_anon(code)
	test([[
        void NAME(
            ]] .. code .. [[
        );
    ]], 3)
end

local function check_error(func, c_code, expect)
	local ok, err = pcall(func, c_code)

	if not ok then if not expect or err:find(expect) then return end end

	error("expected error", 2)
end

do -- functions
	do -- plain
		-- it's a normal function declaration if NAME is directly followed by a ( or a )(
		do -- equvilent function returning void
			test([[void NAME();]])
			test([[void (NAME)();]])
		end

		-- attributes
		test([[ long long NAME(); ]])
		test([[ void __attribute__((stdcall)) NAME(); ]])
		test([[ long long __attribute__((stdcall)) NAME(); ]])
		test([[ void __fastcall NAME(); ]])

		do -- pointers
			test[[ void (*NAME()) ;]]
			test[[ void (**NAME()) ;]]
			test[[ void (** volatile NAME()) ;]]
			test[[ void (* volatile * volatile NAME()) ;]]
			test[[ void __ptr32**NAME() ;]]
			test[[ void (__ptr32**NAME()) ;]]
			test[[ void (__stdcall*NAME()) ;]]
		end

		test[[ void NAME(int (*ARG)(int, long)) ;]] -- tricky
		test[[ void (*NAME())() ;]] -- function returning pointer to function returning void
		test([[ int (*NAME())[5] ;]]) -- function returning pointer to an array of 5 ints
		test([[ void (**NAME())() ;]]) -- function returning pointer to pointer to function returning void
		test([[ void NAME(int (*ARG)(const uint8_t *, const uint8_t *)); ]])
		test([[ void NAME() asm("test"); ]])
	end

	do -- pointers
		-- it's a function pointer if NAME is directly followed by a (* or (KEYWORD*
		do -- equivilent pointer to function returning void
			test([[ void (*NAME)() ;]])
			test([[ void (*(NAME))() ;]])
		end

		test([[ void (__stdcall*NAME)(); ]])
		test([[ void (__cdecl*NAME)(); ]])
		test([[ void (__attribute__((stdcall))*NAME)(); ]])
		test([[ void (__attribute__((stdcall))__ptr32*NAME)(); ]])
		test([[ void (__attribute__((__cdecl))*NAME)(); ]])
		test([[ void (__stdcall*(NAME))(); ]])
		test([[ void (__cdecl*(NAME))(); ]])
		test([[ void (__attribute__((stdcall))*(NAME))(); ]])
		test([[ void (__attribute__((__cdecl))*(NAME))(); ]])

		do -- equivilent pointer to pointer to function returning void
			test([[ void (**NAME)(); ]])
			test([[ void (*(*NAME))(); ]])
		end

		test([[ void (* volatile NAME)(); ]]) -- pointer to a volatile void function
		test([[ void (* volatile * NAME)(); ]]) -- pointer to a volatile pointer to a void function
		test([[ void (__ptr32*__ptr32*NAME)(); ]]) -- 32bit pointer to a 32bit pointer to a void function
		test([[ void (*(*NAME)())(); ]]) -- pointer to function returning pointer to function returning void
		test([[ int (*(*NAME)())[5]; ]]) -- pointer to function returning pointer to array 5 of int
		do -- abstract
			test_anon([[ void (*)() ]])

			do -- function returning pointer to function returning void
				test_anon([[ void (*())() ]])
				test_anon([[ void ((*()))() ]])
			end

			-- pointer to function returning pointer to function returning void
			test_anon([[ void (*(*)())() ]])
		end
	end
end

do -- return types
	test[[ struct {int FIELD;} const NAME(); ]]
	test[[ struct {int FIELD;} const static NAME(); ]]
end

do -- function arguments
	test_anon([[ int ]])
	test_anon([[ int, int ]])
	test_anon([[ int ARG ]])
	test_anon([[ int ARG, int ARG ]])
	test_anon([[ int ARG, int ]])
	test_anon([[ void(*)(), void(*)() ]])
	test_anon([[ void(*)(int, int), void(*)(int, int) ]])
	test_anon([[ void(*)(int, int), void(*)(void(*)(int, int), void(*)(int, int)) ]])
	test_anon([[ int ARG, ... ]])
	test_anon([[ char *, short * ]])
-- test_anon([[ ..., void ]])
-- test_anon([[ void, void ]])
end

do -- arrays
	do -- http://unixwiz.net/techtips/reading-cdecl.html
		do
			-- long
			test([[ long NAME; ]])
			-- array 7 of long
			test([[ long NAME[7]; ]])
			-- array 7 of pointer to long
			test[[ long *NAME[7]; ]]
			-- array 7 of pointer to pointer to long
			test[[ long **NAME[7]; ]]
		end

		do
			-- char
			test([[ char NAME; ]])
			-- array of char
			test([[ char NAME[]; ]])
			-- array of array 8 of char
			test([[ char NAME[][8]; ]])
			-- array of array 8 of pointer to char
			test([[ char *NAME[][8]; ]])
			-- array of array 8 of pointer to pointer to char
			test([[ char **NAME[][8]; ]])
			-- array of array 8 of pointer to pointer to function returning char
			test([[ char (**NAME[][8])(); ]])
			-- array of array 8 of pointer to pointer to function returning pointer to char 
			test([[ char *(**NAME[][8])(); ]])
			-- array of array 8 of pointer to pointer to function returning pointer to array of char 
			test([[ char (*(**NAME[][8])())[]; ]])
			-- array of array 8 of pointer to pointer to function returning pointer to array of pointer to char 
			test([[ char *(*(**NAME[][8])())[]; ]])
		end
	end

	-- pointer to array 5 of pointer to function returning void
	test([[ void (*(*NAME)[5])() ;]])
	-- array of 5 pointers to void functions
	test([[ void (*NAME[5])() ;]])
	-- array of 5 pointers to pointers to void functions
	test([[ void (**NAME[5])() ;]])
	-- array of array 8 of pointer to function returning pointer to array of pointer to char
	test([[ char *(*(*NAME[][8])())[]; ]])
	-- array of array 8 of pointer to function returning pointer to array of array of pointer to char
	test([[ char *(*(*NAME[][8])())[][8]; ]])
	-- array of array 8 of pointer to function returning pointer to function returning char
	test([[ char (*(*NAME[][8])())(); ]])
	-- array of array 8 of pointer to function returning pointer to function returning pointer to char
	test([[ char *(*(*NAME[][8])())(); ]])
	-- array 2 of array 8 of pointer to pointer to function (pointer to char) returning pointer to array of pointer to long
	test([[ long int unsigned long *(*(**NAME [2][8])(char *))[]; ]])
	-- array 7 of pointer to pointer to long
	test([[ long int unsigned long **NAME[7]; ]])
	test_anon[[ int ARG[1+2] ]]
	test_anon[[ int ARG[1+2*2] ]]
	test_anon[[ int ARG[1<<2] ]]
	test_anon[[ int ARG[sizeof(int)] ]]
	test_anon(" int [10][5] ")
	test_anon(" int [10][5][3][2][7] ")
	test_anon(" int ([10])[5] ")
	test_anon(" int *[10] ")
	test_anon(" int (*)[10] ")
	test_anon(" int (*[5])[10] ")
	test_anon(" struct { int x; char y; } [10] ")
	test_anon(" volatile int *(* const *[5][10])(void) ")
	test_anon(" int [] ")
	test_anon(" int __attribute__((aligned(8))) [10] ")
	test_anon(" __attribute__((aligned(8))) int [10] ")
	test_anon(" int [10] __attribute__((aligned(8))) ")
	test_anon(" char ['a'] ")
	test_anon(" char ['\\123'] ")
	test_anon(" char ['\x4F'] ")
	test_anon(" char [sizeof(\"aa\" \"bb\")] ")
	test_anon(" char [15 * sizeof(int) - 4 * sizeof(void * ) - sizeof(size_t)] ")
test_anon[[ int ARG[1?2:3] ]]
end

do -- struct and union declarations
	test([[ %{struct|union} TYPE; ]]) -- forward declaration
	test([[ %{struct|union} TYPE { int FIELD; }; ]]) -- single field
	test([[ %{struct|union} TYPE { int FIELD, FIELD; }; ]]) -- multiple fields of same type
	test([[ %{struct|union} TYPE { int FIELD: 1, FIELD: 1; }; ]]) -- multiple fields of same type with bitfield
	test([[ %{struct|union} TYPE { char FIELD, *FIELD, **FIELD, FIELD: 1; }; ]])

	do -- anonymous
		test([[ %{struct|union} TYPE { %{struct|union} { int FIELD; }; }; ]])
		test([[ %{struct|union} TYPE { %{struct|union} { int FIELD; }; int FIELD; }; ]]) -- anonymous
		test([[ %{struct|union} TYPE { %{struct|union} { int FIELD; } FIELD; }; ]]) -- anonymous in field
	end

	test([[ %{struct|union} TYPE { %{struct|union} TYPE { int FIELD; } FIELD; }; ]]) -- declared in field
	do -- complex fields
		-- repeat the above maybe?
		test_field[[ char FIELD; ]]
		test_field[[ char FIELD: 1; ]]
		test_field[[ const int FIELD:8; ]]
		test_field[[ char FIELD: +1+1; ]]
		test_field[[ long **FIELD[7]; ]]
		test_field[[ uint8_t __attribute__((mode(__V16QI__))) FIELD; ]]
		test_field[[ uint8_t __attribute__((mode(__V16QI__))) FIELD[2]; ]]
		test_field[[ static const int FIELD = 17; ]]
		test_field[[ enum { FIELD = -37 }; ]] -- doesn't have a meaning
		test_field[[ enum { FIELD = -37 } FIELD; ]] -- doesn't have a meaning
		test_field[[ int FIELD[10]; ]]
		test_field[[ const int FIELD[10]; ]]
		test_field[[ int FIELD, FIELD; ]]
		test_field[[ uint8_t __attribute__((mode(__V16QI__))) FIELD; ]]
		test_field[[ int __attribute__((mode(__V4SI__))) FIELD; ]]
		test_field[[ double __attribute__((mode(__V2DF__))) FIELD; ]]
		test_field[[ const int **FIELD; ]]
		test_field[[ void **FIELD; ]]
		test_field[[ char *(*FIELD)(char *, const char *); ]]
		test_field[[ int *__ptr32 FIELD; ]]
		test_field[[ volatile int *FIELD; ]]
		test_field[[ int **FIELD; ]]
	check_error(test_field, [[ int FIELD ]], ";")
	end

	test[[ struct TYPE { char *(*(**FIELD[][8])())[]; }; ]]
	test([[ %{struct|union} NAME(NAME)( %{struct|union} NAME);]])
	test[[ int foo ]] -- a single statement is allowed not to have a semicolon
	check_error(test, [[ int foo; int foo ]], ";") -- but 2 statements and above must all have semicolons
end

do -- enum
	local function test_field(code)
		test([[ enum TYPE { ]] .. code .. [[ }; ]])
	end

	test[[ enum TYPE; ]] -- forward declaration
	test[[ enum TYPE { FIELD }; ]] -- single field
	test[[ enum TYPE { FIELD, }; ]] -- single field with trailing comma
	test[[ enum TYPE { FIELD, FIELD }; ]] -- multiple fields
	test[[ enum TYPE { FIELD, FIELD, }; ]] -- multiple fields with trailing comma
	do -- complex fields
		test_field[[ FIELD = 17  , FIELD = 37,   FIELD = 42  ]]
		test_field[[ FIELD = 17  , FIELD, 		 FIELD       ]]
		test_field[[ FIELD = 17  , FIELD, 		 FIELD = 42  ]]
		test_field[[ FIELD = 17  , FIELD = 37,   FIELD 		 ]]
		test_field[[ FIELD = 17+1, FIELD = 37+2, FIELD = 2*5 ]]
	end
end

do -- typedef and variable declarations
	test[[ %{typedef|} %{struct|union|enum} TYPE NAME; ]]
	test[[ %{typedef|} %{struct|union|enum} TYPE NAME, NAME; ]]
	test[[ %{typedef|} enum TYPE { FIELD } NAME; ]]
	test[[ %{typedef|} enum TYPE { FIELD } NAME, NAME; ]]
	test[[ %{typedef|} enum TYPE { FIELD } *NAME; ]]
	test[[ %{typedef|} enum TYPE { FIELD } *NAME, *NAME; ]]
	test[[ %{typedef|} %{struct|union} TYPE { int FIELD; } NAME; ]]
	test[[ %{typedef|} %{struct|union} TYPE { int FIELD; } NAME, NAME; ]]
	test[[ %{typedef|} %{struct|union} TYPE { int FIELD; } *NAME; ]]
	test[[ %{typedef|} %{struct|union} TYPE { int FIELD; } *NAME, *NAME; ]]
	test[[ %{typedef|} int NAME; ]] -- NAME becomes int
	test[[ %{typedef|} int NAME, NAME; ]] -- NAME and NAME become int
	test[[ %{typedef|} int NAME, *NAME; ]] -- NAME becomes int and NAME becomes int *
	test[[ %{typedef|} int (*NAME)(int); ]] -- NAME becomes int (*)(int)
	test[[ %{typedef|} int (*NAME)(int), NAME; ]] -- NAME becomes int (*)(int) and NAME becomes int
	test[[ %{typedef|} int * const NAME; ]]
	test[[ %{typedef|} const int * NAME; ]]
	test[[ int *NAME, NAME, NAME[1], (*NAME)(void), NAME(void); ]]
	test[[ static const int NAME = 1; ]]
	test[[ static const int NAME = 1, NAME = 2; ]]
end

do -- what LuaJIT reads that is not standard C
	test[[ int &NAME; ]]
	test[[ int &&NAME; ]]
	test[[ void NAME(int &, const struct TYPE &ARG); ]]
	test[[ int (&NAME)[3]; ]]
	test[[ static inline int NAME(int x) { if (x) { return 1; } return x + 1; } ]]
	test[[ int NAME(void) { return 1; } int NAME; ]]
	test[[ ; int NAME;; ]]
	test("#pragma pack(push, 1)\nstruct TYPE { char a; int b; } NAME;\n#pragma pack(pop)")
	test("#pragma once\nint NAME;")
	test("#line 10\nint NAME;")
	test("# 10 \"foo.h\"\nint NAME;")
	test("int NAME;\n#pragma pack()\nint NAME;")
	test[[ struct __attribute__((packed, aligned(4))) TYPE { char a; } __attribute__((aligned(8))) NAME; ]]
	test[[ typedef float NAME __attribute__((vector_size(16))); ]]
	test[[ typedef int NAME __attribute__((mode(DI))); ]]
	test[[ __declspec(align(16)) struct TYPE { int a; } NAME; ]]
	test[[ struct TYPE { enum { FIELD = 99 }; static const int FIELD = 55; } NAME; ]]
	test[[ char NAME[sizeof(int) * 2 + (1 << 3) % 5 - -1]; ]]
	test[[ char NAME[(1 ? 2 : 3 ? 4 : 5, 6 ? 7 : 8)]; ]]
	test[[ char NAME[!0 && ~0 || 1 ^ 2 & 3 | 4 == 5 != 6 < 7 > 8 <= 9 >= 10 << 11 >> 12]; ]]
	test[[ char NAME[(int)3 + (unsigned char)'a' + sizeof "foo" "bar" + __alignof__(double)]; ]]
	test[[ struct s { static const int k = 1; } NAME, *ptr; char arr[((struct s *)0)->k + ((struct s)0).k + ptr->k + ptr[0].k + (*ptr).k + sizeof(&ptr)]; ]]
	test[[ char NAME[sizeof(int (*)(void)) + sizeof(struct { int x; }[2])]; ]]
end

do -- the constants that the expressions are evaluated to, like LuaJIT does
	local function values(c_code, expected)
		local code = Code(c_code, "test.c")
		local ast = Parser(Lexer(code):GetTokens(), code):ParseRootNode()
		local out = {}

		ast_walker.Walk(ast, ast_walker.NewState(), function(t, name)
			if t.type == "constant" then
				table.insert(out, tostring(name) .. "=" .. tostring(t.value))
			elseif t.type == "array" then
				table.insert(out, tostring(name) .. "[" .. tostring(t.length) .. "]")
			end
		end)

		local got = table.concat(out, " ")

		if got ~= expected then
			error("\n" .. c_code .. "\nexpected: " .. expected .. "\ngot:      " .. got, 2)
		end
	end

	values("enum { A, B, C = 10, D };", "A=0 B=1 C=10 D=11")
	values("enum { A = 1 << 4, B, C = A | B };", "A=16 B=17 C=17")
	values("enum { A = 5 ^ 3, B = 1 | 2 == 2, C = 3 & 6 };", "A=6 B=1 C=2")
	values("enum { A = -7 / 2, B = -7 % 3, C = 7 % -3, D = -8 >> 1 };", "A=-3 B=-1 C=1 D=-4")
	values("enum { A = 0x80000000, B, C = 0x7FFFFFFF, D };", "A=2147483648 B=2147483649 C=2147483647 D=2147483648")
	values("enum { A = -1, B = 4294967295, C = -2147483647 - 1 };", "A=-1 B=4294967295 C=-2147483648")
	values("enum { A = 65536 * 65536, B = 100000 * 100000, C = 0xFFFFFFFF * 0xFFFFFFFF };", "A=0 B=1410065408 C=1")
	values("enum { A = 1 << 31, B = 1 << 32, C = ~0, D = !5, E = ~0u >> 1 };", "A=-2147483648 B=1 C=-1 D=0 E=2147483647")
	values("enum { A = 3 > -1, B = 3u > -1, C = (unsigned)-1 > 0, D = (int)-1 > 0 };", "A=1 B=0 C=1 D=0")
	values("enum { A = 'a', B = '\\e', C = '\\xff', D = '\\101', E = sizeof(\"ab\" \"c\") };", "A=97 B=27 C=-1 D=65 E=4")
	values("enum { A = 010, B = 0b101, C = 10u, D = 0x10, E = (1, 2), F = 0 ? 1 : 2 };", "A=8 B=5 C=10 D=16 E=2 F=2")
	values("enum { A = sizeof(int), B = sizeof(char[3][5]), C = __alignof__(double), D = sizeof(int16_t) * 3 };", "A=4 B=15 C=8 D=6")
	values("enum { A = sizeof(struct { char a; int b; }), B = sizeof(union { char a; double b; int c[3]; }) };", "A=8 B=16")
	values("enum { A = sizeof(struct { int a : 3; int b : 5; int c : 30; }), B = sizeof(struct { char a; int b; } __attribute__((packed))) };", "A=8 B=5")
	values("enum { A = sizeof(double complex), B = sizeof(struct { int a; char b[]; }) };", "A=16 B=4")
	values("static const int K = 1 + 2 * 3; static const char C = 300; static const unsigned char U = -1;", "K=7 C=44 U=255")
	values("static const short S = -1; static const unsigned int U = -1;", "S=-1 U=4294967295")
	-- a constant has a const type, which is not int32 and so compared as unsigned
	values("static const int K = 5; enum { A = K - 6, B = K - 6 > 0 };", "K=5 A=-1 B=1")
	values("typedef const int CI; static CI K = 3;", "K=3")
	values("enum { N = 4 }; static const int K = N + 1; char a[N][K], b[sizeof(a)];", "N=4 K=5 a[4] b[20]")
	values("char a[1 + 2], b[];", "a[3] b[nil]")
	values("struct S { static const int K = 5; } V; char a[V.K], b[((struct S *)0)->K], c[((struct S)0).K];", "a[5] b[5] c[5]")
	values("struct S { enum { K = 8 }; int x; }; char a[((struct S *)0)->K], b[((struct S *)0)->x];", "K=8 a[8] b[0]")
	values("typedef struct { char a; int b; } T __attribute__((aligned(16))); char a[sizeof(T)], b[__alignof__(T)];", "a[8] b[16]")
	values("#pragma pack(push, 1)\nstruct P { char a; int b; };\n#pragma pack(pop)\nchar a[sizeof(struct P)];", "a[5]")
	values("typedef float v4 __attribute__((vector_size(16))); char a[sizeof(v4)];", "v4[4] a[16]")
	values("typedef int i64 __attribute__((mode(DI))); char a[sizeof(i64)];", "a[8]")
end

do -- the types the declarations are folded into
	local describe

	local function describe_list(list)
		local out = {}

		for i, v in ipairs(list) do
			out[i] = describe(v)
		end

		return table.concat(out, ", ")
	end

	function describe(t)
		if t.type == "type" then
			local out = {}

			for i, v in ipairs(t.modifiers) do
				out[i] = type(v) == "table" and (v.type .. (v.identifier and " " .. v.identifier or "")) or v
			end

			return table.concat(out, " ")
		elseif t.type == "pointer" then
			local quals = t.modifiers[1] and table.concat(t.modifiers, " ") .. " " or ""
			return quals .. "pointer to " .. describe(t.of)
		elseif t.type == "array" then
			return "array[" .. t.size .. "] of " .. describe(t.of)
		elseif t.type == "function" then
			return "function(" .. describe_list(t.args) .. ") returning " .. describe(t.rets.of)
		elseif t.type == "reference" then
			return "reference to " .. describe(t.of)
		elseif t.type == "constant" then
			return "constant " .. tostring(t.value) .. " of " .. describe(t.of)
		elseif t.type == "va_list" then
			return "..."
		end

		error("unknown " .. t.type)
	end

	local function shape(c_code, expected)
		local code = Code(c_code, "test.c")
		local ast = Parser(Lexer(code):GetTokens(), code):ParseRootNode()
		local out = {}

		ast_walker.Walk(ast, ast_walker.NewState(), function(t, name, is_typedef)
			table.insert(out, (is_typedef and "typedef " or "") .. tostring(name) .. ": " .. describe(t))
		end)

		local got = table.concat(out, "; ")

		if got ~= expected then
			error("\n" .. c_code .. "\nexpected: " .. expected .. "\ngot:      " .. got, 2)
		end
	end

	shape("int x;", "x: int")
	shape("int *x[3];", "x: array[3] of pointer to int")
	shape("int (*x)[3];", "x: pointer to array[3] of int")
	shape("int x[2][3];", "x: array[2] of array[3] of int")
	shape("int (*f(int))(double);", "f: function(int) returning pointer to function(double) returning int")
	shape("void (*f)(int, char *);", "f: pointer to function(int, pointer to char) returning void")
	shape("void (__stdcall *f)(void);", "f: pointer to function() returning void")
	shape("void (__cdecl f)(int);", "f: function(int) returning void")
	shape("void f(int (*)(int), ...);", "f: function(pointer to function(int) returning int, ...) returning void")
	shape("void f(int (x));", "f: function(int) returning void")
	shape("typedef int T; void f(int (T));", "typedef T: int; f: function(function(T) returning int) returning void")
	shape(
		"char *(*(**x[][8])())[];",
		"x: array[] of array[8] of pointer to pointer to function() returning pointer to array[] of pointer to char"
	)
	shape("int const * volatile x;", "x: volatile pointer to int const")
	shape("int * const * x;", "x: pointer to const pointer to int")
	shape("int x, *y, z[2];", "x: int; y: pointer to int; z: array[2] of int")
	shape("int typedef T;", "typedef T: int")
	shape("long foo_t;", "foo_t: long")
	shape("int x __asm__(\"foo\");", "x: int")
	shape("struct S;", "S: struct S")
	shape("typedef struct S { int a; } T, *P;", "typedef T: struct S; typedef P: pointer to struct S")
	shape("char x[sizeof(struct { int x; })];", "x: array[sizeof(struct{intx;})] of char")
	shape("int &x;", "x: reference to int")
	shape("int (&x)[3];", "x: reference to array[3] of int")
	shape("int *&x;", "x: reference to pointer to int")
	shape("void f(const int &);", "f: function(reference to const int) returning void")
	shape("static const int K = 1;", "K: constant 1 of static const int")
	shape("enum E { A, B };", "A: constant 0 of int; B: constant 1 of int; E: enum E")
	shape("int f(int x) { return x; } int y;", "f: function(int) returning int; y: int")
end

do -- what LuaJIT does not accept is an error
	local function fails(c_code, expected)
		local code = Code(c_code, "test.c")
		local ok, err = pcall(function()
			ast_walker.Walk(Parser(Lexer(code):GetTokens(), code):ParseRootNode(), ast_walker.NewState(), function() end)
		end)

		if ok then error(c_code .. " was accepted", 2) end

		if not err:find(expected, 1, true) then
			error(c_code .. ": expected an error with " .. expected .. " but got " .. err, 2)
		end
	end

	fails("int;", "expected a name")
	fails("typedef;", "expected a type")
	fails("int x int y;", "expected ❲;❳")
	fails("typedef int A B;", "expected ❲;❳")
	fails("int x[3;", "expected ❲]❳")
	fails("int (*x[3];", "expected ❲)❳")
	fails("void f(int,);", "expected a type")
	fails("void f(,int);", "expected a type")
	fails("void f(int x int y);", "expected ❲)❳")
	fails("void f(void, int);", "void must be the only parameter")
	fails("void f(..., int);", "expected ❲)❳")
	fails("int x, ;", "expected a name")
	fails("int x = 1;", "expected ❲;❳")
	fails("const int x = 1;", "expected ❲;❳")
	fails("struct S { const int k = 1; };", "expected ❲;❳")
	fails("int * * * ;", "expected a name")
	fails("** int x;", "expected a type")
	fails("struct S { int a };", "expected ❲;❳")
	fails("struct S { int a; ;", "expected a type")
	fails("struct S { int a; } struct T x;", "unexpected struct after the type")
	fails("typedef int T; T int x;", "unexpected int after the type")
	fails("enum E { A B };", "expected ❲}❳")
	fails("enum E { };", "expected a name")
	fails("int x; int y", "expected ❲;❳")
	fails("void f()();", "a function can't return a function")
	fails("void f()[3];", "a function can't return an array")
	fails("int x[3]();", "an array can't hold functions")
	fails("int x[3][];", "only the outermost array can leave out its size")
	fails("int x[3;", "at 1:8")
	fails("static int x;", "a static declaration must be a constant")
	fails("static const int x;", "a static declaration must be a constant")
	fails("static const double x = 1;", "only a const integer of up to 32 bits can be a constant")
	fails("static const long long x = 1;", "only a const integer of up to 32 bits can be a constant")
	fails("static int x = 1;", "only a const integer of up to 32 bits can be a constant")
	fails("static const bool x = 1;", "only a const integer of up to 32 bits can be a constant")
	fails("static const int *x = 0;", "only a const integer of up to 32 bits can be a constant")
	fails("extern int x = 1;", "expected ❲;❳")
	fails("auto int x;", "a declaration can't be auto")
	fails("register int x;", "a declaration can't be register")
	fails("struct S { extern int a; };", "a field can't be extern")
	fails("struct S { static int a; };", "a static field must be a constant")
	fails("struct S { int f(void); };", "a field can't be a function")
	fails("void f(static int x);", "a parameter can't be static")
	fails("struct S { char a[]; int b; };", "only the last field can be an array without a size")
	fails("struct S { int a : 33; };", "can't be 33 bits wide")
	fails("struct S { int a : 0; };", "can't be 0 bits wide")
	fails("struct S { bool a : 2; };", "can't be 2 bits wide")
	fails("struct S { float a : 2; };", "only an integer of up to 32 bits can be a bitfield")
	fails("struct S { long long a : 2; };", "only an integer of up to 32 bits can be a bitfield")
	fails("int &*x;", "a pointer can't point to a reference")
	fails("int &x[3];", "an array can't hold references")
	fails("typedef int &R; R &x;", "a reference can't refer to a reference")
	fails("enum { A = 1 / 0 };", "division by zero")
	fails("enum { A = B };", "B is not a declared constant")
	fails("enum { A = 'ab' };", "a character constant must be one character")
	fails("enum { A = \"abc\" };", "the value is not an integer")
	fails("enum { A = (float)1 };", "the value is not an integer")
	fails("enum { A = 4294967296 };", "malformed number")
	fails("enum { A = 10L };", "malformed number")
	fails("enum { A = 1.5 };", "malformed number")
	fails("enum { A = sizeof(struct U) };", "struct U is not defined")
	fails("enum { A = sizeof(void) };", "void has no size")
	fails("char a[-1];", "the size of an array can't be -1")
	fails("char a[0x80000000];", "the size of an array can't be 2147483648")
	fails("struct S { static const int K = 1; int a[K]; };", "K is not a declared constant")
	fails("struct S { int x; }; char a[((struct S *)0)->y];", "has no member named y")
	fails("struct S { int x : 3; }; char a[((struct S *)0)->x];", "the bitfield x can't be read")
	fails("#define X 1", "there is no preprocessor")
	fails("#line foo", "expected a line number")
	fails("#pragma pack(push", "expected ')' to end #pragma pack")
	fails("int f(void) {", "expected '}' but got the end of the file")
	fails("enum { A = 1 + };", "expected an expression")
end
