local analyze_old = _G.analyze

local function analyze(c)
	return analyze_old([=[
			§require("nattlua.definitions.lua.ffi.main").reset()
		]=] .. c)
end

analyze[=[
	local ctype = ffi.typeof([[struct {
		uint32_t foo;
		uint8_t uhoh;
		uint64_t bar1;
	}]])
		

	local struct = ctype()
	attest.superset_of<|{
		foo = number,
		uhoh = number,
		bar1 = uint64_t,
	}, struct.T|>
]=]
analyze[=[
	local ctype = ffi.typeof([[struct {
		uint32_t foo;
		uint8_t uhoh;
		uint64_t bar1;
	}]])

	local box = ffi.typeof("$[1]", ctype)
	
	local struct = box()
	
	attest.superset_of<|{
		[0] = {
			foo = number,
			uhoh = number,
			bar1 = uint64_t,
		}
	}, struct.T|>
]=]
analyze[=[
	ffi.cdef("typedef size_t lol;")

	ffi.cdef([[
		struct foo {int bar;};
		struct foo {uint8_t bar;};
		int foo(int, bool, lol);
	]])

	attest.equal(ffi.C.foo, _ as function=(number | TCData<|number|> | int64_t | uint64_t, boolean, TCData<|number|> | number | int64_t | uint64_t)>(number))
]=]
analyze[=[
	local struct
	local LINUX = jit.os == "Linux"
	local X64 = jit.arch == "x64"

	if LINUX then
		struct = ffi.typeof([[struct {
			uint32_t foo;
			uint8_t uhoh;
			uint64_t bar1;
		}]])
	else
		if X64 then
			struct = ffi.typeof([[struct {
				uint32_t foo;
				uint64_t bar2;
			}]])
		else
			struct = ffi.typeof([[struct {
				uint32_t foo;
				uint32_t bar3;
			}]])
		end	
	end

	local val = struct()
	-- calling a ctype gives cdata of it
	attest.equal<|val, TCData<|{foo = number, bar2 = number}|> | TCData<|{foo = number, bar3 = number}|> | TCData<|{foo = number, uhoh = number, bar1 = number}|>|>
]=]
analyze[=[
	local ctype = ffi.typeof("struct { const char *foo; }")
	attest.equal(ctype().foo, _ as ffi.get_type<|"const char*"|>)
]=]
analyze[=[
	local struct
	local LINUX = jit.os == "Linux"
	local X64 = jit.arch == "x64"

	if LINUX then
		ffi.cdef("void foo(int a);")
		attest.equal(ffi.C.foo, _ as function=(number | TCData<|number|> | int64_t | uint64_t)>())
	else
		if X64 then
			ffi.cdef("void foo(const char *a);")
			attest.equal(ffi.C.foo, _ as function=(string | nil | ffi.new<|"const char*"|>)>())
		else
			ffi.cdef("int foo(int a);")
			attest.equal(ffi.C.foo, _ as function=(number | TCData<|number|> | int64_t | uint64_t)>(number))
		end	
	end

	attest.equal(ffi.C.foo, _ as function=(number | TCData<|number|> | int64_t | uint64_t)>() | function=(number | TCData<|number|> | int64_t | uint64_t)>(number) | function=(nil | string | ffi.new<|"const char*"|>)>())
]=]
analyze[=[
	ffi.cdef("void foo(void *ptr, int foo, const char *test);")

	ffi.C.foo(nil, 1, nil)
	ffi.C.foo(nil, 1, "")
]=]
analyze[=[
	local ctype = ffi.typeof("struct { int foo; }")
	local cdata = ctype({})
	attest.equal<|tonumber((typeof cdata).foo), number|>
]=]
pending[=[
	local handle = ffi.typeof("struct {}")
	local pointer = ffi.typeof("$*", handle)
	local meta = {}
	meta.__index = meta

	do
		local translate_mode = {
			read = "r",
			write = "w",
			append = "a",
		}
		ffi.cdef("$ fopen(const char *, const char *);", pointer)

		function meta:__new(file_name: string, mode: ref ("write" | "read" | "append"))
			mode = translate_mode[mode]
			attest.equal<|file_name, string|>
			attest.equal<|mode, "w"|>
			local f = ffi.C.fopen(file_name, mode)

			if f == nil then return nil, "cannot open file" end

			return f
		end

		function meta:__gc()
			self:close()
		end

		ffi.cdef("int fclose($);", pointer)

		function meta:close()
			return ffi.C.fclose(self)
		end
	end

	ffi.metatype(handle, meta)
	local f = handle("YES", "write")

	if f then
		local int = f:close()
		attest.equal<|int, number|>
	end
]=]
analyze[=[	
	ffi.cdef([[
		struct in6_addr {
            union {
                uint8_t u6_addr8[16];
                uint16_t u6_addr16[8];
                uint32_t u6_addr32[4];
            } u6_addr;
        };
	]])

	local lol = ffi.new("struct in6_addr")
	attest.equal(lol.u6_addr.u6_addr16, _ as TCData<|{[0..7] = 0 .. 65535}|>)
]=]
analyze[=[
	ffi.cdef[[
		typedef size_t SOCKET;
	]]
	
	local num = ffi.new("SOCKET", -1)
	-- size_t is unsigned, -1 is the largest one
	attest.equal<|tonumber(num), 18446744073709551615|>
]=]
analyze[=[
	local buffer = ffi.new("char[?]", 5)
	attest.equal<|buffer, TCData<|{[0..4] = number}|>|>

	local buffer = ffi.new("char[8]")
	attest.equal<|buffer, TCData<|{[0..7] = number}|>|>
]=]
analyze[[
	if _ as boolean then
		local function foo()
			ffi.cdef("void test()")
			if _ as boolean then
				local function test()
					local x = ffi.C.test
					attest.equal(x, _ as function=()>())
				end
				test()
			end
		end
		foo()
	end

]]
analyze[=[
	if math.random() > 0.5 then
		ffi.cdef([[
			void readdir();
		]])
	else
		ffi.cdef([[
			void readdir();
		]])
	end
	
	ffi.C.readdir()
	
]=]
analyze[[
	ffi.cdef("typedef struct ac_t ac_t;")
	attest.equal(ffi.C.ac_t, ffi.C.ac_t)

	local ptr = ffi.new("ac_t*")
	attest.expect_diagnostic("warning", "if condition is always true")
	if ptr then
		ptr = ptr + 1
		ptr = ptr - 1
	end
]]
analyze[[
	local newbuf = ffi.new("char [?]", _ as number)
	attest.equal(newbuf, _ as TCData<|{[number] = number}|>)
]]
analyze[[
	local gbuf_n = 1024
	local gbuf = ffi.new("char [?]", gbuf_n)
	gbuf = gbuf + 1
	attest.equal(gbuf, gbuf)
]]
analyze[==[
	ffi.cdef([[
		struct addrinfo {
			bool foo;
			struct addrinfo *ai_next;
		};
	]])
	
	local addrinfo = ffi.new("struct addrinfo")
	
	attest.equal(addrinfo.foo, _ as boolean)
	local next = addrinfo.ai_next
	assert(next)
	attest.equal(next.foo, _ as boolean)
]==]
analyze[==[
	ffi.cdef([[
		uint32_t FormatMessageA(
			uint32_t dwFlags,
			...
		);
	]])
	
	attest.equal(ffi.C.FormatMessageA(0, nil, true, true, false, {}, "LOL"), _ as 0 .. 4294967295)

]==]
analyze[=[
	ffi.cdef[[
		struct sockaddr {
			uint8_t sa_len;
			uint8_t sa_family;
			char sa_data[14];
		};
	
		struct sockaddr_in {
			uint8_t sin_len;
			uint8_t sin_family;
			uint16_t sin_port;
			char sin_zero[8];
		};
	]]
	
	
	local a = ffi.new("struct sockaddr_in")
	local b = ffi.cast("struct sockaddr *", a)
	attest.equal<|b, ffi.new("struct sockaddr *")|>
]=]
analyze[=[
	ffi.cdef[[
		struct foo {
			int a;
			int b;
		};
	]]
	
	local box = ffi.new("struct foo[1]")
	
	attest.equal(box[0], _ as TCData{a = number, b = number})
]=]
analyze[=[
    ffi.cdef([[
        struct subtest {
            int sa_data;
        };
        struct test {
            struct subtest * ai_addr;
        };
    ]])
    local type AddressInfo = {
        addrinfo = ffi.get_type<|"struct test*"|> ~ nil,
    }
    
    local function addrinfo_get_ip(self: AddressInfo)
        if self.addrinfo.ai_addr == nil then return nil end
    
        local x = assert(assert(self.addrinfo).ai_addr).sa_data
        attest.equal(x, _ as number)
    end
    
    local info = {} as AddressInfo
    addrinfo_get_ip(info)  
]=]
analyze[=[
	local ffi = require("ffi")
	ffi.cdef[[
		struct sockaddr {
			int foo;
		};
		struct sockaddr2 {
			short a;
			short b;
		};
		int WSAAddressToStringA(struct sockaddr2 *);
	]]
	
	local srcaddr = ffi.new("struct sockaddr")
	local x = ffi.cast("struct sockaddr2 *", srcaddr)
]=]
analyze[=[
	local ffi = require("ffi")
	ffi.cdef[[
		struct pollfd {
			short fd;
			short events;
			short revents;
		};
	]]

	local M = {}

	function M.poll(
		s: ffi.new<|"struct pollfd*"|>,
	)
		local pfd = {
			fd = s.fd,
		}
		attest.equal(pfd.fd, _ as number)
	end
]=]
analyze[=[
	local t = ffi.new([[
		struct {
			int a;
			union {
			  int b;
			  float c;
			};
			int d;
		  }
	]])
	attest.equal(t.a, _ as number)
	attest.equal(t.b, _ as number)
	attest.equal(t.c, _ as number)
	attest.equal(t.d, _ as number)
]=]
pending[=[
	local meta = {}
	meta.__index = meta
	ffi.cdef[[
	struct foo {
		int x;
	};

	struct foo foo_new();
	]]

	function meta:__new()
		local self = ffi.C.foo_new()
		self.x = 10
		return self
	end

	function meta:test()
		return self.x
	end

	meta = ffi.metatype("struct foo", meta)
	local x = meta() --ffi.new("struct foo")
	attest.equal(x:test(), 10)
]=]
pending[=[
	local ffi = require("ffi")
	ffi.cdef[[
	struct OpusEncoder { int dummy; };
	struct OpusEncoder *opus_encoder_create();
	int opus_encoder_ctl(struct OpusEncoder *st);
	]]
	local Encoder = {}
	Encoder.__index = Encoder

	function Encoder:__new()
		local state = assert(ffi.C.opus_encoder_create())
		return state
	end

	function Encoder:get(id: number)
		ffi.C.opus_encoder_ctl(self)
	end

	local Encoder = ffi.metatype("OpusEncoder", Encoder)
	local test = Encoder()
]=]
pending[=[
	local ffi = require("ffi")
	ffi.cdef[[
	struct OpusEncoder { int dummy; };
	struct OpusEncoder *opus_encoder_create();
	int opus_encode(struct OpusEncoder *st);
	]]
	local Encoder = {}
	Encoder.__index = Encoder

	function Encoder:__new()
		return assert(ffi.C.opus_encoder_create())
	end

	function Encoder:encode()
		--attest.equal(assert(self.dummy), _ as number)
		print(self)
		return ffi.C.opus_encode(self)
	end

	local Encoder = ffi.metatype("OpusEncoder", Encoder)

]=]
analyze[[
    local ffi = require("ffi")

    do
        local C

        -- make sure C is not C | nil because it's assigned to the same value in both branches

        if ffi.os == "Windows" then
            C = assert(ffi.load("ws2_32"))
        else
            C = ffi.C
        end
        
        do 
            attest.equal(C, _ as ffi.C)
        end
    end
]]
analyze[=[
    local ffi = require("ffi")

    if math.random() > 0.5 then
        ffi.cdef[[
            uint32_t FormatMessageA(
                uint32_t dwFlags
            );
        ]]
        
        do
            if math.random() > 0.5 then
                ffi.C.FormatMessageA(1)
            end
        end
    
        if math.random() > 0.5 then
            ffi.C.FormatMessageA(1)
        end
    end
]=]
analyze[=[
    local ffi = require("ffi")

    local x: boolean
    if x == true then
        error("LOL")
    end
    
    attest.equal(x, false)
    
    ffi.cdef[[
        void strerror(int errnum);
    ]]
    
    if ffi.os == "Windows" then
        local x = ffi.C.strerror
        attest.equal(x, _ as function=(number | TCData<|number|> | int64_t | uint64_t)>())
    end
]=]
analyze[=[
	ffi.cdef[[void FormatMessageA(void*);]]
	local a = ffi.C.FormatMessageA
	ffi.cdef[[int GetLastError();]]
	attest.equal(ffi.C.FormatMessageA, a)
]=]
analyze[[
	local function foo(x: ffi.typeof_arg("void*")) end
	local y = _ as TCData<|{["s_addr"] = number}|>
	foo(y)
]]
analyze[=[
	ffi.cdef([[
	struct wwww {
		int ai_flags;
		int ai_family;
	};
	]])
	local res = ffi.new("struct wwww[1]", {{ai_flags = 0}})
	attest.equal(res[0].ai_flags, _ as 0)
	attest.equal(res[0].ai_family, _ as number)
]=]
analyze[=[
	local stat_struct
	local OSX = ffi.os == "OSX"
	local X64 = ffi.arch == "x64"

	if OSX then
		stat_struct = ffi.typeof([[
				struct {
					uint32_t st_dev;
					uint16_t st_mode;
				}
			]])
	else
		if X64 then
			stat_struct = ffi.typeof([[
					struct {
						uint64_t st_dev;
						uint64_t st_ino;
					}
				]])
		else
			stat_struct = ffi.typeof([[
					struct {
						uint64_t st_dev;
						uint32_t __st_ino;
					}
				]])
		end
	end

	local statbox = ffi.typeof("$[1]", stat_struct)
	local buff = statbox()
	local s = assert(buff[0])
	attest.equal(s.st_dev, _ as 0 .. 4294967295 | uint64_t)

]=]
analyze[=[
	local x = ffi.typeof("int[?]", 4)
	local x = ffi.new(x, 0, 1, 2, 3)
	attest.equal(x, _ as TCData<|{[0..3] = number}|>)
]=]
analyze[[
	local str_v = ffi.new("const char *[?]", 1)

	attest.equal(str_v, _ as ffi.new<|"const char*[1]"|>)
	attest.equal(str_v[0], _ as ffi.new<|"const char*"|>)
	if str_v[0] ~= nil then
		local x = str_v[0]
		§ assert(env.runtime.x:GetNullPointer() == false)
		ffi.string(x)
	end
]]
analyze[[
	ffi.cdef([=[
		struct foo {
			char *str;
		}
	]=])
	local foo = ffi.new("struct foo")

	if foo.str ~= nil then
		local x = foo.str
		§ assert(env.runtime.x:GetNullPointer() == false)
		ffi.string(foo.str)
	end
]]
-- Nullability narrowing tests
analyze[=[
	local ptr = ffi.new("const char*")
	-- Pointer cdata is nullable by default
	§ assert(env.runtime.ptr:GetNullPointer() ~= false)
]=]
analyze[=[
	local ptr = ffi.new("const char*")
	if ptr ~= nil then
		-- ~= nil guard narrows to non-nullable
		§ assert(env.runtime.ptr:GetNullPointer() == false)
	end
]=]
analyze[=[
	local ptr = ffi.new("const char*")
	if ptr == nil then
		-- == nil guard keeps nullable
		§ assert(env.runtime.ptr:GetNullPointer() ~= false)
	end
]=]
analyze[=[
	local ptr = ffi.new("const char*")
	if ptr ~= nil then
		-- Inside guard: non-nullable
		§ assert(env.runtime.ptr:GetNullPointer() == false)
	end
	-- After block: resets to nullable
	§ assert(env.runtime.ptr:GetNullPointer() ~= false)
]=]
analyze[=[
	local ptr = ffi.new("const char*")
	local ptr2 = ptr
	-- Assignment propagates nullability
	§ assert(env.runtime.ptr2:GetNullPointer() ~= false)

	if ptr2 ~= nil then
		§ assert(env.runtime.ptr2:GetNullPointer() == false)
		local ptr3 = ptr2
		-- Assignment inside narrowed scope preserves non-nullable
		§ assert(env.runtime.ptr3:GetNullPointer() == false)
	end
]=]
analyze[=[
	local result = ffi.cast(ffi.typeof("uint8_t *"), nil)
	attest.equal(result, _ as TCData<|{[number] = 0 .. 255}|>)
	attest.expect_diagnostic<|"error", "attempt to index null cdata"|>
	local x = result[0] -- this should error
]=]
analyze[=[
	local ffi = require("ffi")
	local t = ffi.typeof("bool")
	local c = ffi.new(t, 1)
	attest.equal(tonumber(c), 1)
]=]

if false then
	analyze[=[
		local t = ffi.typeof("int[1]")
		local c = ffi.new(t, 1)
		attest.equal(c[0], 1)
	]=]
	analyze[=[
		local ffi = require("ffi")
		local c = ffi.new("bool", false)
		attest.equal(tonumber(c), 0)
	]=]
end
analyze[=[
	-- the length of a variable length array is given when the array is created
	local vla = ffi.typeof("int[?]")
	local a = ffi.new(vla, 4)
	local b = vla(4)
	attest.equal(a, _ as TCData<|{[number] = number}|>)
	attest.equal(b, _ as TCData<|{[number] = number}|>)
]=]
analyze[=[
	-- reading an array or pointer with an unknown index gives the element type, not nil
	local a = ffi.new("uint32_t[10]")
	local b = ffi.new("uint32_t[?]", 10)
	local c = ffi.new("uint32_t *")
	local i = _ as number
	attest.equal(a[i], _ as 0 .. 4294967295)
	attest.equal(b[i], _ as 0 .. 4294967295)
	attest.equal(c[i], _ as 0 .. 4294967295)
	local x = a[i] * 7
]=]
analyze[=[
	-- indexing cdata with a key we know nothing about
	local a = ffi.new("uint32_t[10]")
	local function f(index)
		local x = a[index] * 7
	end
]=]
analyze[=[
	-- ffi.istype takes a ctype or a string describing one
	ffi.cdef("struct istype_point { int x; int y; };")
	local p = ffi.new("struct istype_point")
	local a = ffi.istype("struct istype_point", p)
	local b = ffi.istype(ffi.typeof("struct istype_point"), p)
	local c = ffi.istype("int[10]", ffi.new("int[10]"))
	attest.equal(a, _ as boolean)
]=]
analyze[=[
	-- alignof and offsetof take a ctype or a string, and offsetof a field name
	ffi.cdef("struct offsetof_point { int x; int y; };")
	local a = ffi.alignof("int")
	local b = ffi.alignof(ffi.typeof("struct offsetof_point"))
	local c = ffi.offsetof("struct offsetof_point", "y")
	local d = ffi.offsetof(ffi.typeof("struct offsetof_point"), "y")
	attest.equal(a, _ as number)
	attest.equal(c, _ as number)
]=]
analyze[=[
	-- several declarators in one struct field declaration share the type
	ffi.cdef[[
		typedef struct { double x, y; } multi_vec2;
		struct multi_fields { int a, b, c; char *p, *q; double d[2], e, f[3]; };
	]]
	local v = ffi.new("multi_vec2", 1, 2)
	local m = ffi.new("struct multi_fields")
	attest.equal(v.x, 1)
	attest.equal(v.y, 2)
	attest.equal(m.a, _ as number)
	attest.equal(m.b, _ as number)
	attest.equal(m.c, _ as number)
	attest.equal(m.e, _ as number)
	attest.equal(m.d[1], _ as number)
	attest.equal(m.f[2], _ as number)
	attest.equal(m.q, m.p)
]=]
analyze[=[
	-- a struct read with a field name we don't know is the type of one of its fields
	ffi.cdef[[
		struct dynamic_numbers { int x; int y; };
		struct dynamic_mixed { int n; char *p; bool b; };
	]]
	local numbers = ffi.new("struct dynamic_numbers")
	local mixed = ffi.new("struct dynamic_mixed")
	local name = _ as string
	attest.equal(numbers[name], _ as number)
	attest.equal(mixed[name], _ as number | boolean | ffi.new<|"char *"|>)
	-- literal names are unchanged
	attest.equal(mixed.n, _ as number)
	attest.equal(mixed.b, _ as boolean)
	attest.equal(mixed.p, _ as ffi.new<|"char *"|>)
]=]

-- a ctype that is one of several, a struct that is not the same on every os, can be used as a type
analyze[=[
	local struct_type

	if _ as boolean then
		struct_type = ffi.typeof([[struct { int a; }]])
	else
		struct_type = ffi.typeof([[struct { int a; int b; }]])
	end

	local function get_a(x: ffi.new<|struct_type|>)
		return x.a
	end

	attest.equal(get_a(struct_type()), _ as number)
]=]
analyze[=[
	local struct_type

	if _ as boolean then
		struct_type = ffi.typeof([[struct { int a; }]])
	else
		struct_type = ffi.typeof([[struct { int a; int b; }]])
	end

	local ptr = ffi.typeof("$*", struct_type)
	local function get_a(x: ffi.new<|ptr|>)
		return x.a
	end
]=]

-- what is made of something that is not known is a cdata, and not a crash
analyze[=[
	local function f(x: any, s: string)
		local a = ffi.new<|x|>
		local b = ffi.new<|s|>
		attest.equal(a, _ as cdata)
		attest.equal(b, _ as cdata)
	end
]=]

-- a struct that is made with a table of the fields that are given has the others as what they are
analyze[=[
	local ctype = ffi.typeof([[struct {
		int a;
		int b;
		int c;
	}]])
	local v = ctype({b = 2})
	attest.equal(v.a, _ as number)
	attest.equal(v.b, _ as 2)
	attest.equal(v.c, _ as number)
	local w = ffi.new("struct { int x; int y; }", {y = 3})
	attest.equal(w.x, _ as number)
	attest.equal(w.y, _ as 3)
]=]

-- what a cdata is made with is the value of that one, and not of the ones that are made of the type after it
analyze[=[
	local ctype = ffi.typeof("struct { int a; int b; }")
	local first = ctype({a = 1})
	local second = ctype()
	attest.equal(second.a, _ as number)
	local third = ctype({b = 2})
	attest.equal(third.a, _ as number)
	attest.equal(first.a, _ as 1)
	attest.equal(first.b, _ as number)
	attest.equal(third.b, _ as 2)
	local array = ffi.typeof("struct { int x; }[2]")
	local one = array({{x = 5}})
	local two = array()
	attest.equal(one[0].x, _ as 5)
	attest.equal(two[0].x, _ as number)
]=]

-- a struct made with values that are cdata, like a pointer, has the fields that are not given as what they are
analyze[=[
	local inner = ffi.typeof("struct { uint16_t a; }")
	local inner_ptr = ffi.typeof("$*", inner)
	local outer = ffi.typeof("struct { int x; int y; $ *p; void *q; }", inner)
	local storage = ffi.new("uint8_t[?]", 16)
	local v = outer{p = ffi.cast(inner_ptr, storage)}
	attest.equal(v.x, _ as number)
	attest.equal(v.y, _ as number)
	local w = ffi.new("struct { int x; int y; }", {x = ffi.cast("int", 5)})
	attest.equal(w.y, _ as number)
]=]

-- a ctype is a cdata to lua, type() of it is cdata
analyze[=[
	local ctype = ffi.typeof("int")
	attest.equal(type(ctype), "cdata")
	attest.equal(type(ctype()), "cdata")
	attest.equal(type(ffi.typeof("struct { int a; }*")), "cdata")
]=]

-- a field that is given a cdata, like a pointer, is what the cdata is of, like the field of one that was not given it
analyze[=[
	local inner = ffi.typeof("struct { uint16_t a; }")
	local inner_ptr = ffi.typeof("$*", inner)
	local outer = ffi.typeof("struct { int x; $ *p; }", inner)
	local storage = ffi.new("uint8_t[?]", 16)
	local given = outer{p = ffi.cast(inner_ptr, storage)}
	local plain = outer()
	attest.equal(given.p, plain.p)
	local function takes(x: ffi.new<|outer|>) end
	takes(given)
	takes(plain)
]=]

-- the elements of an array are of one type, an index that can be outside of it is not checked by luajit
analyze[=[
	local buf = ffi.new("char[?]", 1024)
	local i = _ as 0 .. inf
	buf[i] = 1
	attest.equal(buf[i], 1)
]=]

-- the types luajit knows without a typedef
analyze[=[
	ffi.cdef("ssize_t ssize_read(int fd); ptrdiff_t diff(int x); wchar_t wide(wchar_t *s);")
	attest.equal(ffi.C.ssize_read(1), _ as int64_t)
	attest.equal(ffi.C.diff(1), _ as int64_t)
	attest.equal(ffi.C.wide(nil), _ as number)
]=]

-- each $ is the argument at its place in the declaration, also when the arguments of a function are read before what it returns
analyze[=[
	local a = ffi.typeof("struct { uint32_t a; }")
	local b = ffi.typeof("struct { uint16_t b; }")
	local both = ffi.typeof("struct { $ x; $ y; }", a, b)
	attest.equal(both().x.a, _ as 0 .. 4294967295)
	attest.equal(both().y.b, _ as 0 .. 65535)
	ffi.cdef("int take_a($ *out); int take_b($ *out); $ *b_to_a($ *in);", a, b, a, b)
	ffi.C.take_a(ffi.new("$[1]", a))
	ffi.C.take_b(ffi.new("$[1]", b))
	attest.equal(ffi.C.b_to_a(ffi.new("$[1]", b))[0].a, _ as 0 .. 4294967295)
]=]
-- void is a type like any other to ffi.typeof and ffi.cast
analyze[[
    local ffi = require("ffi")
    local ptr: any
    local a = ffi.typeof("void")
    local b = ffi.cast("void", ptr)
]]
-- the name of a field can be given as an argument
analyze[[
    local ffi = require("ffi")
    local obj = ffi.typeof("struct { int $; }", "foo")()
    obj.foo = 5
    attest.equal(obj.foo, 5)
]]
