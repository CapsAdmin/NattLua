local variables = require("nattlua.analyzer.base.variables")
local LString = require("nattlua.types.string").LString
local shared = require("nattlua.types.shared")

test("arguments", function()
	local analyzer = analyze[[
        local function test(a,b,c)
            return a+b+c
        end
        local a = test(1,2,3)
    ]]
	equal(6, variables.GetLocalOrGlobalValue(analyzer, LString("a")):GetData())
end)

test("arguments should get annotated", function()
	local analyzer = analyze[[
        local function test(a,b,c)
            return a+c
        end

        test(1,"",3)
    ]]
	local args = variables.GetLocalOrGlobalValue(analyzer, LString("test")):GetInputSignature()
	equal("number", args:GetWithNumber(1):GetType("number").Type)
	equal("string", args:GetWithNumber(2):GetType("string").Type)
	equal("number", args:GetWithNumber(3):GetType("number").Type)
	local rets = variables.GetLocalOrGlobalValue(analyzer, LString("test")):GetOutputSignature()
	equal("number", rets:GetWithNumber(1).Type)
end)

test("arguments and return types are volatile", function()
	local analyzer = analyze[[
        local function test(a)
            return a
        end

        test(1)
        test("")
    ]]
	local func = variables.GetLocalOrGlobalValue(analyzer, LString("test"))
	local args = func:GetInputSignature()
	equal(true, args:GetWithNumber(1):HasType("number"))
	equal(true, args:GetWithNumber(1):HasType("string"))
	local rets = func:GetOutputSignature()
	equal(true, rets:GetWithNumber(1):HasType("number"))
	equal(true, rets:GetWithNumber(1):HasType("string"))
end)

test("which is not explicitly annotated should not dictate return values", function()
	local analyzer = analyze[[
        local function test(a)
            return a
        end

        test(1)

        local a = test(true)
    ]]
	local val = variables.GetLocalOrGlobalValue(analyzer, LString("a"))
	equal(true, val.Type == "symbol")
	equal(true, val:GetData())
end)

test("which is explicitly annotated should error when the actual return value is different", function()
	analyze(
		[[
        local function test(a)
            return a
        end

        local a: string = test(1)
    ]],
		"1{any}{mismatch}{any}string"
	)
end)

test("which is explicitly annotated should error when the actual return value is unknown", function()
	analyze(
		[[
        local function test(a: number): string
            return a
        end
    ]],
		"number{any}{mismatch}{any}string"
	)
end)

test("call within a function shouldn't mess up collected return types", function()
	local analyzer = analyze[[
        local function b()
            (function() return 888 end)()
            return 1337
        end

        local c = b()
    ]]
	local c = variables.GetLocalOrGlobalValue(analyzer, LString("c"))
	equal(1337, c:GetData())
end)

test("arguments with any", function()
	analyze([[
        local function test(b: any, a: any)

        end

        test(123, "a")
    ]])
end)

test("self argument should be volatile", function()
	local analyzer = analyze([[
        local meta = {}
        function meta:Foo(b)

        end
        local a = meta.Foo
    ]])
	local self = variables.GetLocalOrGlobalValue(analyzer, LString("a")):GetInputSignature():GetWithNumber(1):GetType("table")
	equal("table", self.Type)
end)

test("arguments that are explicitly typed should error", function()
	analyze(
		[[
        local function test(a: 1)

        end

        test(2)
    ]],
		"2 {mismatch} 1"
	)
	analyze(
		[[
        local function test(a: number)

        end

        test("a")
    ]],
		"\"a\"{any}{mismatch}{any}number"
	)
	analyze(
		[[
        local function test(a: number, b: 1)

        end

        test(5123, 2)
    ]],
		"2 {mismatch} 1"
	)
	analyze(
		[[
        local function test(b: 123, a: number)

        end

        test(123, "a")
    ]],
		"\"a\"{any}{mismatch}{any}number"
	)
end)

test("arguments that are not explicitly typed should be volatile", function()
	do
		local analyzer = analyze[[
            local function test(a, b)
                return 1337
            end

            test(1,"a")
        ]]
		local args = variables.GetLocalOrGlobalValue(analyzer, LString("test")):GetInputSignature()
		local a = args:GetWithNumber(1)
		local b = args:GetWithNumber(2)
		equal("number", a:GetType("number").Type)
		equal(1, a:GetType("number"):GetData())
		equal("string", b:GetType("string").Type)
		equal("a", b:GetType("string"):GetData())
	end

	do
		local analyzer = analyze[[
            local function test(a, b)
                return 1337
            end

            test(1,"a")
            test("a",1)
        ]]
		local args = variables.GetLocalOrGlobalValue(analyzer, LString("test")):GetInputSignature()
		local a = args:GetWithNumber(1)
		local b = args:GetWithNumber(2)
		assert(shared.Equal(a, b))
	end

	do
		local analyzer = analyze[[
            local function test(a, b)
                return 1337
            end

            test(1,"a")
            test("a",1)
            test(4,4)
        ]]
		local args = variables.GetLocalOrGlobalValue(analyzer, LString("test")):GetInputSignature()
		local a = args:GetWithNumber(1)
		local b = args:GetWithNumber(2)
		assert(shared.Equal(a, b))
	end

	local analyzer = analyze[[
        local function test(a, b)
            return 1337
        end

        test(1,2)
        test("awddwa",{})
    ]]
	local b = variables.GetLocalOrGlobalValue(analyzer, LString("b"))
end)

test("https://github.com/teal-language/tl/blob/master/spec/lax/lax_spec.lua", function()
	local analyzer = analyze[[
        function f1()
            return { data = function () return 1, 2, 3 end }
        end

        function f2()
            local one, two, three
            local data = f1().data
            one, two, three = data()
            return one, two, three
        end

        local a,b,c = f2()
    ]]
	local a = variables.GetLocalOrGlobalValue(analyzer, LString("a"))
	local b = variables.GetLocalOrGlobalValue(analyzer, LString("b"))
	local c = variables.GetLocalOrGlobalValue(analyzer, LString("c"))
	equal(1, a:GetData())
	equal(2, b:GetData())
	equal(3, c:GetData())
end)

test("return type", function()
	local analyzer = analyze[[
        function foo(a: number):string return '' end
    ]]
end)

test("calling a union", function()
	analyze[[
        local type test = function=(boolean, boolean)>(number) | function=(boolean)>(string)

        local a = test(true, true)
        local b = test(true)

        attest.equal(a, _ as number)
        attest.equal(b, _ as string)
    ]]
end)

test("calling a union that has no key a function should error", function()
	analyze(
		[[
        local type test = function=(boolean, boolean)>(number) | function=(boolean)>(string) | number

        test(true, true)
    ]],
		"union .- contains uncallable object number"
	)
end)

pending("pcall", function()
	analyze[[
        local ok, err = pcall(function()
            local a, b = 10.5, nil
            return a < b
        end)

        attest.equal(ok, _ as false)
        attest.equal(err, _ as "not a valid binary operation")
    ]]
end)

test("complex", function()
	analyze[[
        local function foo()
            return foo()
        end
        
        foo()

        attest.superset_of(foo, nil as function=()>(any))
    ]]
end)

analyze[[
    do
        type x = boolean | number
    end

    local type c = x
    local a: c
    local type b = {foo = a as any}
    local c: function=(a: number, w:number)>(b, b)

    attest.equal(
        c, 
        nil as function=(number, number)>({foo = any}, {foo = any})
    )

    type x = nil
]]
analyze[[
    local x: function=(a: number)>(a, a)
    attest.equal(x, _ as function=(number)>(number, number))
]]
analyze[[
    local function test(a:number,b: number)
        return a + b
    end

    test(1,1)

    attest.equal(test, nil as function=(_:number, _:number)>(number))
]]

test("make sure analyzer return flags dont leak over to deferred calls", function()
	local foo = variables.GetLocalOrGlobalValue(analyze([[
        local function bar() end
        bar()
        
        function foo()
            a = 1
            return true
        end
        
        return nil
    ]]), LString("foo"))
	equal(foo:GetOutputSignature():GetWithNumber(1):GetData(), true)
end)

analyze[[
    local a = function()
        if Any() then
            -- the return value here sneaks into val
            return ""
        end
        
        -- val is "" | 1
        local val = (function() return 1 end)()
        
        attest.equal(val, 1)

        return val
    end

    attest.equal(a(), _ as 1 | "")
]]
analyze[[
    local x = (" "):rep(#tostring(_ as string))
    attest.equal(x, _ as string | "")
]]
analyze[[
    local function foo()
        return "foo"
    end
    
    local function bar()
        return "bar"
    end
    
    local function genfunc(name)
        local f = name == "foo" and foo or bar
        return f
    end
    
    local f = genfunc("foo")
    attest.equal(f(), "foo")
]]
analyze[[
    function faz(a)
        return foo(a + 1)
    end
    
    function bar(a)
        return faz(a + 1)
    end
    
    function foo(a)
        return bar(a + 1)
    end
    
    attest.equal(foo(1), _ as any)
]]
analyze[[
    local Foo = {Bar = {foo = {bar={test={}}}}}

    function Foo.Bar.foo.bar.test:init() end

    attest.superset_of(Foo.Bar.foo.bar.test.init, _ as function=(...any)>(...any))
]]
analyze[[
    local aaa = function(...) end
    function foo(...: ...number)
        aaa(...)
    end
]]
analyze[[
    local analyzer function test2(a: any, ...: ...any)
        local b,c,d = ...
        assert(a:GetData() == "1")
        assert(b:GetData() == 2)
        assert(c:GetData() == 3)
        assert(d:GetData() == 4)
    end
    
    local function test(a, ...)
        test2(a, ...)
    end
    
    test("1",2,3,4)
]]
analyze[[
    local function foo(a,b,c,d)
        attest.equal(a, 1)
        attest.equal(b, 2)
        attest.equal(c, _ as any)
        attest.equal(d, _ as any)
    end
    
    Any()(function(...)
        foo(1,2,...)
    end)
]]
analyze[[
    local func = function(one, two) end
    func(1, 2)
    func(1, "2")
]]
analyze[[
    local type Token = {
        type = string,
        value = string,
    }
    
    local tbl = {
        foo = 1,
        bar = 2,
        faz = 3,
    }
    
    local function foo(arg: Token)
        return tbl[arg.value]
    end
    
    attest.equal(foo({value = "test", type = "lol"}), _ as 1|2|3|nil)
    attest.equal(foo({value = "test", type = "lol"}), _ as 1|2|3|nil)
]]
analyze[[
    local function test()
        if Any() then
            return true
        end
    end
    
    local x = test()
    attest.equal(x, _ as nil | true)
]]
analyze[[
    local function test(cb: function=(string)>(string))

    end
    
    test(function(s)
        return ""
    end)

    §assert_diagnostic_count(analyzer)
]]
analyze[[
    local function test(): ref number 
        return 1
    end 
    
    local x = test()
    attest.equal(x, 1)
]]
analyze[[
    local function test(): number 
        return 1
    end 
    
    local x = test()
    attest.equal(x, _ as number)
]]
analyze[[
    local A = {kind = "a"}
    function A:Foo()
        return self.kind
    end
    
    local B = {kind = "b"}
    function B:Bar()
        return self.kind
    end
    
    local C = {kind = "c"}
    C.Foo = A.Foo
    C.Bar = B.Bar
    
    attest.equal(C:Foo(), "c")
    attest.equal(C:Bar(), "c")
    
    attest.equal(A:Foo(), "a")
    attest.equal(B:Bar(), "b")
]]
analyze[[
    local function foo(str: boolean | nil)

    end
    
    foo()
]]
analyze[[
    local function foo(x: { foo = nil | number })

    end

    foo({})
]]
analyze[[
    local type MyTable = {foo = number}

    local function foo(tbl: MyTable & {bar = boolean | nil})
        attest.equal<|tbl.foo, number|>
        attest.equal<|tbl.bar, boolean | nil|>
        return tbl
    end

    local tbl = foo({
        foo = 1337
    })

    attest.equal<|tbl.foo, number|>
    attest.equal<|tbl.bar, boolean | nil|>
]]
analyze[[
    local type foo = (function=(
        boolean | nil, 
        boolean | nil, 
        string, 
        number | nil
    )>(nil))
    
    foo(true, nil, "")
]]
analyze[[
    local tbl = {}

    local function add(
        name: ref string
    )
        tbl[name] = function(name2: ref string)
            attest.equal(name, name2)
        end
    end
    
    add("FooNumber")
    add("BarString")
    
    tbl.FooNumber("FooNumber")
    tbl.BarString("BarString")
]]
analyze[[
    local type mytuple = (string, number, boolean)
    local type lol = function=(mytuple)>(mytuple)

    attest.equal(lol, _ as function=(string, number, boolean)>(string, number, boolean))
]]
analyze[[
    type lol = function =(foo: string, number)>(bar: string, string)

    attest.equal(lol, _ as function =(string, number)>(string, string))
    
    type lol = nil
]]
analyze[[
    local type Type = "foo" | "bar" 
    local type Object = {
        foo = Type,
        --[1337] = 1, TODO, this should error
    }

    local table_pool = function(alloc: ref (function=()>({[string] = any})))
        local pool = {} as {[number] = return_type<|alloc|>[1]}
        return function()
            return pool[1]
        end
    end

    local tk = table_pool(function() return { foo = "foo" } as Object end)()
    tk.foo = "bar"
    attest.equal<|tk.foo, Type|>
]]
-- because the value is any, and thus potentially nil, this effectively means that the table is empty
-- this makes {[777] = 777} assignable to {}. this follows the same logic as tables with optional keys
pending(
	[[
    local table_pool = function(alloc: (function=()>({[string] = any})))
        local pool = {} as {[number] = return_type<|alloc|>[1]}
        return function()
            return pool[1]
        end
    end

    table_pool(function() return { [777] = 777 } end)()
]],
	"777{any}{mismatch}{any}string"
)
analyze[[
    local function foo(x: function=(number, string)>())

    end
    
    foo(function(x, y)
        attest.equal(x, _ as number)
        attest.equal(y, _ as string)
    end)
]]
analyze[[
    local function foo(x: function=(number, string)>())

    end
    
    foo(function(x: number, y: string)
        attest.equal(x, _ as number)
    end)
]]
analyze[[
    local foo = function(s: string)
        return "code" as string
    end
    
    (function(arg: List<|string|>)
        local code = foo(assert(arg[1]))
        attest.equal(code, _ as string)
    end)(arg)
]]
analyze[[
    local function IREqual(IR1: {number, number})
        return true
    end
    
    local function replaceIRs(haystack: {[number] = {number, number}})
        § assert(env.runtime.haystack:GetViewOf() and env.runtime.haystack:GetContract())
        local i: number
        IREqual(haystack[i])
        § assert(env.runtime.haystack:GetViewOf() and env.runtime.haystack:GetContract())
        IREqual(haystack[i])
        § assert(env.runtime.haystack:GetViewOf() and env.runtime.haystack:GetContract())
    end
    
    local instList = {{1, 0}}
    § assert(not env.runtime.instList:GetContract())
    replaceIRs(instList)
    § assert(not env.runtime.instList:GetContract())    
]]
analyze[[
    local z = 2
    do
        local function WORD(low: number, high: number)
        end
    
        do
            local function WSAStartup(a: any,b: any) end
            local x = 1
    
            local wsa_data = _ as function=()>() | nil
    
            local function initialize()
                -- make sure  parent scope of initialize is preserved when scope is cloned
                § analyzer.SuppressDiagnostics = true
                local data = wsa_data() -- scope clone occurs here because wsdata can be nil
                § analyzer.SuppressDiagnostics = nil
    
                attest.equal(x, 1)
                attest.equal(z, 2)
    
                WSAStartup(WORD(2, 2), data)
            end
        end
    end
]]
analyze[[
    local func: function=(number, string)>(nil)
    local x: function=(unpack<|Parameters<|func|>|>)>(nil)
    attest.equal(x, func)
]]
analyze[[
    local analyzer function foo(n: number): number, string
        return types.LNumber(1337), types.LString("foo")
    end
    
    local x,y = foo(1)
    attest.equal(x, 1337)
    attest.equal(y, "foo")
    
    attest.equal<|foo, function=(number)>(number, string)|>
]]
analyze[[
    local function foo(str: ref (nil | string))
        return str
    end
    attest.equal(foo("hello"), "hello")
]]
analyze[[
    local function foo(x: any)
        local y = {foo = 0}
    
        if type(x) == "string" then
            y.foo = 1
        elseif type(x) == "number" then
            y.foo = 2
        elseif type(x) ~= "table" then
            y.foo = 3
        end
    
        return y
    end
    
    §analysis.AnalyzeUnreachableCode(analyzer)
    
    attest.equal(return_type<|foo|>[1], {foo = _ as 0 | 1 | 2 | 3})
]]
analyze[[
    local type Instruction = {number, number}
    local type InstructionList = {[number] = Instruction}

    local tbl = {} as InstructionList

    local function foo(x: InstructionList)

    end

    foo(tbl)
]]
analyze(
	[[
    local function foo(out: List<|string|>)
    end
    
    local x = {"", "b", 1}
    foo(x)
]],
	"1 {mismatch} nil | string"
)
analyze[[
    local function fmt(str: string)
        if math.random() > 0.5 then 
            error("!") 
        end
    end
    
    local function StartNode()
        assert(true)
        return 1337
    end
    
    local function ResolvePath()
        local node = StartNode()
        attest.equal(node, 1337)
    end
]]
analyze[[
    local function foo()
        assert(math.random() > 0.5)
        return 1337
    end
    
    local function ReadIdentifier()
        if math.random() > 0.5 then return nil end
        local node = foo()
    
        attest.equal(node, 1337)
    end
]]
analyze[[

    local function foo()
        assert(true)
        return 1337
    end

    local function ReadIdentifier()
        if math.random() > 0.5 then return nil end
        local node = foo()

        attest.equal(node, 1337)
    end
]]
analyze[[
    local type F = function=(foo: number, a: string, b: boolean, c: string)>(nil)

    local function foo(a: string, b: F)
    
    end
    
    foo("hello", function(a,b,c,d) 
        attest.equal(a, _ as number)
        attest.equal(b, _ as string)
        attest.equal(c, _ as boolean)
        attest.equal(d, _ as string)
    end)

    §assert_diagnostic_count(analyzer)
]]
analyze[[
    local type F = function=(foo: number, ...: (string,)*inf)>(nil)

    local function foo(a: string, b: F)
        
    end
    
    foo("hello", function(a,b,c,d) 
        attest.equal(a, _ as number)
        attest.equal(b, _ as string)
        attest.equal(c, _ as string)
        attest.equal(d, _ as string)
    end)
]]
analyze[[
    local type F = function=(foo: number, ...: ...string)>(nil)

    local function foo(a: string, b: F)
        
    end
    
    foo("hello", function(a,b,c,d) 
        attest.equal(a, _ as number)
        attest.equal(b, _ as string)
        attest.equal(c, _ as string)
        attest.equal(d, _ as string)
    end)
]]
analyze[[
    local function foo(n: number): string
        return "hello"
    end
    
    attest.expect_diagnostic<|"error", "{mismatch}"|>
    local x = foo("hello")
    attest.equal(x, _ as string)
]]
analyze[[
do
	local function length_split(str: ref string, len: ref (1 .. inf))
		assert(len > 0)
		local str_len = #str
		attest.equal(str_len, 3)

		if str_len >= len then
			local tbl = {}
			local max = math.floor(str_len / len)
			attest.equal(max, 3)

			for i = 0, max do
				local left = i * len + 1
				local right = left + len - 1
				local res = str:sub(left, right)

				if res == "" then break end

				table.insert(tbl, res)
			end

			return tbl
		end

		return {str}
	end

	attest.equal(length_split("abc", 1), {"a", "b", "c"})
end

do
	local function length_split(str: ref string, len: ref (1 .. inf))
		assert(len > 0)
		local str_len = #str

		if str_len >= len then
			local tbl = {}
			local max = math.floor(str_len / len)
			attest.equal(max, 1)

			for i = 0, max do
				local left = i * len + 1
				local right = left + len - 1
				local res = str:sub(left, right)

				if res == "" then break end

				table.insert(tbl, res)
			end

			return tbl
		end

		return {str}
	end

	attest.equal(length_split("abc", 2), {"ab", "c"})
end

do
	local function length_split(str: ref string, len: ref (1 .. inf))
		assert(len > 0)
		local str_len = #str

		if str_len >= len then
			local tbl = {}
			local max = math.floor(str_len / len)

			for i = 0, max do
				local left = i * len + 1
				local right = left + len - 1
				local res = str:sub(left, right)

				if res == "" then break end

				table.insert(tbl, res)
			end

			return tbl
		end

		return {str}
	end

	attest.equal(length_split("abc", 3), {"abc"})
end

do
	local function length_split(str: string, len: (1 .. max))
		assert(len > 0)
		local str_len = #str
		attest.equal(str_len, _  as 0 .. 0x7fffff00)

		if str_len >= len then
			local tbl = {}
			local max = math.floor(str_len / len)
			attest.equal(str_len, _  as 1 .. 0x7fffff00)

			for i = 0, max do
				attest.equal(i, _  as 0 .. max)
				local left = i * len + 1
				local right = left + len - 1
				attest.equal(left, _  as 1 .. inf)
				attest.equal(right, _  as 1 .. inf)
				local res = str:sub(left, right)
				attest.equal(res, _  as string)

				if res == "" then break end

				table.insert(tbl, res)
			end

			return tbl
		end

		return {str}
	end

	-- the loop can add any number of them
	attest.equal(length_split("abc", 3), _ as { [1 .. 0x7ffffffc] = nil | string } | { [1] = string })
end

]]
analyze(
	[[
local tbl = {}
tbl.test = function()
	local f = tbl[_ as string]
	return f()
end
]],
	"contains uncallable object nil"
)
analyze[[
(math.floor or math.ceil)(_ as number)
]]
analyze[[
	local type f = function=(x: number)>(number)
	attest.expect_diagnostic<|"error", "nil {mismatch} number"|>
	local x = f(nil)
	attest.equal(x, _ as number)
]]
analyze[[
	local analyzer function f(x: number)
		return types.Number()
	end

	attest.expect_diagnostic<|"error", "nil {mismatch} number"|>
	local x = f(nil)
	attest.equal(x, _ as number)
]]
analyze[[
	local function f<|x: number|>
		return number
	end

	attest.expect_diagnostic<|"error", "nil {mismatch} number"|>
	local x = f(nil)
	attest.equal(x, _ as number)
]]
analyze[[
local x = {1, 2}
local type AnyTable = {[any] = any} | {}

local function foo(x: AnyTable)
    attest.equal(x[1], _ as any)
	x[1]= 1
end

foo(x)
attest.equal(x, {1, 2})
attest.equal<|AnyTable, {[any] = any} | {}|>
]]
analyze(
	[[
local function lasterror(): string,number
	return _ as string, _ as number
end

local function blocking(): boolean | nil,string,number
	local ret = _ as number

	if ret < 0 then return nil, lasterror() end

	if _ as boolean then return true end

	return false
end

local a, b, c = blocking()
]],
	"index 2 {does_not_exist}{any}index 3 {does_not_exist}"
)

do
	local a = analyze[[
    local type i = 0
	return function(n: string)
        type i = i + 1
        local function foo(n: number)
            type i = i + 1
        end
    end
]]
	require("nattlua.analyzer.base.analysis").AnalyzeUnreachableCode(a)
	local i = variables.GetLocalOrGlobalValue(a, LString("i"))
	equal(i:GetData(), 2)
end

do -- defining a method on a value that is not a table should not crash
	analyze[[
		local x = _ as any
		function x:Foo() end
	]]
	analyze(
		[[
		local x = 5
		function x:Foo() end
	]],
		"{cannot_index} 5 with \"Foo\""
	)
	analyze(
		[[
		local x = _ as {} | number
		function x:Foo() end
	]],
		"{cannot_index} number with \"Foo\""
	)
end

analyze[[
    -- passing a function that takes any number of arguments where a callback is expected
    local s = _ as string
    local f = load(string.gmatch(s, ".*"))
]]

analyze[[
    -- passing a table to an unknown function makes every key match, so the methods end up calling
    -- themselves through different copies of the same function, with two calls this was exponential
    local unknown = _ as any
    local PANEL = {}

    function PANEL:Init()
        self:A()
        self:B()
    end

    unknown(PANEL)
]]
analyze[[
    -- a key that a table did not have can be anything after an unknown call, also a method
    local unknown = _ as any
    local META = {}
    META.__index = META
    function META:Foo() return 1 end
    local obj = setmetatable({Type = "foo"}, META)
    unknown(obj)
    attest.equal(obj.Foo, _ as any)
    obj:Foo()
]]
analyze[[
    -- a class type (the self argument of its methods) is not changed by an unknown call it is given to
    local unknown = _ as any
    local t = {Type = "foo"}
    § env.runtime.t:SetSelfArgument(env.runtime.t)
    unknown(t)
    attest.equal<|t.Type, "foo"|>
]]

-- a ref argument is what it is given, which it is a subset of, also when it is a table that has a key that is a string and keys that are not
analyze[[
    local t = {a = 1}
    t[_ as string] = "x"

    local function f(x: ref any) return x end

    f(t)
]]
analyze[[
    local t = {a = function(x: number) return x end}
    t[_ as string] = function() return 1 end

    local function f(x: ref any) return x end

    f(t)
    f(t)
]]
-- a function that was analyzed already still checks what it is given
analyze[[
    local function G(n: number) end
    G(1)
    attest.expect_diagnostic("error", "{mismatch} number")
    G("bad")
]]
analyze[[
    local function F(o: {foo = number}) end
    F({foo = 1})
    attest.expect_diagnostic("error", "{mismatch}")
    F({foo = "bad"})
]]
-- what a function that declares what it returns gives is of that type, what is written to it is checked
analyze(
	[[
    local function new(): {x = number}
        return {x = 1}
    end
    local t = new()
    t.x = "hello"
]],
	"\"hello\" {mismatch} number"
)
analyze(
	[[
    local function new(): {x = number}
        return {x = 1}
    end
    local t = new()
    t.y = true
]],
	"y"
)
analyze[[
    -- a function that does not say what it returns gives what it returns, which can be added to
    local function make()
        return {x = 1}
    end
    local u = make()
    u.y = true
    attest.equal(u.y, true)
]]
analyze(
	[[
    -- a function with typed arguments is analyzed once, what the calls after the first give is of the type too
    local function new(a: number): {x = number}
        return {x = a}
    end
    local t1 = new(1)
    local t2 = new(2)
    t2.x = "hello"
]],
	"\"hello\" {mismatch} number"
)
analyze(
	[[
    -- a function that says what it takes keeps it when it is given to a field of a function type, and is checked
    local function two(a: number, b: string): number | nil return nil end
    local x: {after = function=(number, number, boolean)>(number | nil)} = {after = two}
]],
	"does not match"
)
analyze(
	[[
    local function two(a: number, b: string): number | nil return nil end
    local x: {after = function=(number)>(number | nil)} = {after = two}
]],
	"does not match"
)
analyze[[
    -- a function that takes fewer parameters ignores the rest of the arguments it is given
    local type CB = function=(number, string, boolean)>(number | nil)
    local function two(a: number, b: string): number | nil return nil end
    local function none(): number | nil return nil end
    local x: CB = two
    local y: {after = CB} = {after = two}
    local z: {after = CB} = {after = none}
]]

-- a union of functions is a set of overloads, the first that takes the arguments is called
analyze[[
    local f = _ as function=(number)>(1) | function=(string)>(2)
    attest.equal(f(1), 1)
    attest.equal(f("a"), 2)
    -- an argument that is a union is each of its members, which each take their overload
    attest.equal(f(_ as number | string), _ as 1 | 2)
    local g = _ as function=(1)>(2) | function=(number)>(1)
    attest.equal(g(1), 2)
    attest.equal(g(5), 1)
]]
analyze([[
    local f = _ as function=(number)>(1) | function=(string)>(2)
    f(true)
]], "no overload takes")
analyze([[
    local f = _ as function=(number)>(1) | function=(string)>(2)
    f(_ as number | boolean)
]], "no overload takes")
-- analyzer functions are overloads too, they check the arguments against their signature
analyze[[
    local analyzer function a(x: number): number return 1 end
    local analyzer function b(x: string): string return "s" end
    local type f = a | b
    attest.equal(f(1), 1)
    attest.equal(f("x"), "s")
    attest.equal(f(_ as 1 | "x"), _ as 1 | "s")
]]
-- a set of overloads is a function of a type when one of its overloads is
analyze[[
    local f = _ as function=(number)>(number) | function=(string)>(string)
    local function g(cb: function=(number)>(number)) end
    g(f)
    local function h(cb: nil | function=(string)>(string)) end
    h(f)
]]
analyze([[
    local f = _ as function=(number)>(number) | function=(string)>(string)
    local function g(cb: function=(boolean)>(number)) end
    g(f)
]], "does not match")
