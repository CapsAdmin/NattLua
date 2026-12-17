analyze[=[
    -- without literal event_name


    local type declared = {}

    local events = {}

    local analyzer function FunctionFromTuples(arg: any, ret: any)
        if arg.Type ~= "tuple" then arg = types.Tuple({arg})  end -- TODO
        if ret.Type ~= "tuple" then ret = types.Tuple({ret})  end -- TODO
        return types.Function(arg, ret)
    end

    function events.Declare<|event_name: string, arguments: any, return_types: any|>
        declared[event_name] = FunctionFromTuples<|arguments, return_types|>
    end

    events.Declare<|"message", (string,), (boolean, string) | (number,)|>
    events.Declare<|"update", (number,), (boolean,)|>

    function events.AddListener(event_name: keysof<|declared|>, listener: declared[event_name])
        attest.equal(event_name, _ as "message" | "update")
        attest.equal(listener, _ as (function=(number | string)>((false | true | (false | true, string) | (number,)))))
    end

    events.AddListener("message", function(data) 
        attest.equal(data, _ as number | string)
        return 1337 
    end)
]=]
analyze[=[
    -- with literal event_name, causing it to choose the specific function

    local type declared = {}

    local events = {}

    local analyzer function FunctionFromTuples(arg: any, ret: any)
        if arg.Type ~= "tuple" then arg = types.Tuple({arg})  end -- TODO
        if ret.Type ~= "tuple" then ret = types.Tuple({ret})  end -- TODO
        return types.Function(arg, ret)
    end

    function events.Declare<|event_name: string, arguments: any, return_types: any|>
        declared[event_name] = FunctionFromTuples<|arguments, return_types|>
    end

    events.Declare<|"message", (string,), (boolean, string) | (number,)|>
    events.Declare<|"update", (number,), (boolean,)|>

    function events.AddListener(event_name: ref (keysof<|declared|>), listener: declared[event_name])
        attest.equal(event_name, _ as "message")
        attest.equal(listener, _ as (function=(string)>((boolean, string) | (number,))))
    end

    events.AddListener("message", function(data) attest.equal(data, _ as string) return 1337 end)
]=]
analyze[[
    local type tbl = {}
    tbl.foo = 1337
    local function test(key: ref keysof<|tbl|>)
        return tbl[key]
    end
    attest.equal(test("foo"), 1337)
]]
analyze(
	[[
    local type tbl = {}
    tbl.foo = 1337
    local function test(key: ref keysof<|tbl|>)
        return tbl[key]
    end
    attest.equal(test("bar"), 1337)
]],
	"bar{any}{mismatch}{any}foo"
)
analyze[[
    local function TypeToString<|T: any|>
        if T supersetof number then
            return "number"
        end
        return "other"
    end
    
    local type a = TypeToString<|number|>
    attest.equal<|a, "number"|>
    
    local type b = TypeToString<|string|>
    attest.equal<|b, "other"|>
]]
analyze[[
    local function foo<|A: any, B: any|>(a: A, b: B)
        -- the body sees what A and B are declared as, the call is what decides what they are
        attest.equal(a, _ as any)
        attest.equal(b, _ as any)
        return a, b
     end
     
     -- without a return type what is returned is what the body sees
     local x,y = foo<|number, number|>(1, 2)
     attest.equal(x, _ as any)
     attest.equal(y, _ as any)
]]
analyze[[
    local function foo<|A: any, B: any|>(a: A, b: B): (A, B)
        attest.equal(a, _ as any)
        return a, b
    end

    -- the return type says what the call gives
    local x, y = foo<|number, number|>(1, 2)
    attest.equal(x, _ as number)
    attest.equal(y, _ as number)
    local i, j = foo(1, "a")
    attest.equal(i, _ as number)
    attest.equal(j, _ as string)
]]
analyze[[
    local function Array<|T: any, Size: number|>(init: nil | {[Size] = T})
        attest.equal<|T, string|>
        attest.equal<|Size, 1..10|>
        attest.subset_of(init, _ as nil | {[Size] = T})
        return init
    end
    
    local arr = Array<|string, 1..10|>({"hello", "world"})
    attest.subset_of(arr, _ as nil | {[1..10] = string})
]]
analyze[[
    local function Array<|T: any, Size: number|>(init: nil | {[Size] = T})
        attest.equal<|T, string|>
        attest.equal<|Size, 1..10|>
        attest.subset_of(init, _ as nil | {[Size] = T})
        return init
    end
    
    do
        local arr = Array<|string, 1..10|>({"hello", "world"})
        attest.subset_of(arr, _ as nil | {[1..10] = string})
    end
]]
analyze[[
    local function sorted_keys<|A: any, B: any|>(m: {[A] = B}): ({[number] = A})
        local keys = {}
    
        for k, _ in pairs(m) do
            table.insert(keys, k)
        end
    
        table.sort(keys)
        return keys
    end
    
    local keys = sorted_keys<|string, string|>({foo = "123", bar = "123", faz = "123"})
    attest.equal<|keys, {[number] = string}|>
]]
analyze[[
    -- the type parameters of a call that does not give them are what the arguments are
    local function id<|T: any|>(x: T): T return x end
    attest.equal(id(1), _ as number)
    attest.equal(id("a"), _ as string)
    attest.equal(id(true), _ as boolean)
    attest.equal(id<|1|>(1), _ as 1)
]]
analyze[[
    local function id<|T: ref any|>(x: T): T return x end
    attest.equal(id(1), _ as 1)
]]
analyze[[
    local function keys<|K: any, V: any|>(xs: {[K] = V}): List<|K|>
        local ks = {}
        for k in pairs(xs) do table.insert(ks, k) end
        return ks
    end
    attest.equal(keys(_ as {[string] = number}), _ as List<|string|>)
    attest.equal(keys({a = 1, b = 2}), _ as List<|string|>)

    local function first<|T: any|>(xs: List<|T|>): T | nil return xs[1] end
    attest.equal(first(_ as List<|number|>), _ as number | nil)
    attest.equal(first({"a", "b"}), _ as string | nil)
]]
analyze[[
    local function or_default<|T: any|>(x: T | nil, d: T): T return x or d end
    attest.equal(or_default(_ as number | nil, 2), _ as number)
]]
analyze[[
    local function map<|A: any, B: any|>(xs: List<|A|>, f: function=(A)>(B)): List<|B|> return {} end
    attest.equal(map(_ as List<|number|>, function(x: number): string return tostring(x) end), _ as List<|string|>)
]]
analyze[[
    local function sum<|T: any|>(...: T): T return (...) end
    attest.equal(sum(1, 2, 3), _ as number)

    local M = {}
    function M.id<|T: any|>(x: T): T return x end
    attest.equal(M.id(1), _ as number)
]]
analyze[[
    -- type arguments are those of the call, not of a call it is in
    local function id<|T: any|>(x: T): T return x end
    local function wrap(y: number) return id(y) end
    attest.equal(wrap(1), _ as number)
    local function outer<|U: any|>(u: U) return id<|string|>("s") end
    attest.equal(outer<|number|>(1), _ as string)
]]
analyze[[
    -- the body is code like that of other functions
    local function unwrap<|T: any|>(x: T | nil): T
        if x then return x end
        error("nil")
    end
    attest.equal(unwrap(_ as number | nil), _ as number)
]]
analyze[[
    local type Circle = {area = number, r = number}
    local function largest<|S: {area = number}|>(shapes: List<|S|>): S | nil
        local max = 0
        local largest: S | nil = nil
        for _, s in ipairs(shapes) do
            if s.area >= max then
                max = s.area
                largest = s
            end
        end
        return largest
    end
    attest.equal(largest(_ as List<|Circle|>), _ as Circle | nil)
]]
analyze(
	[[
    local function largest<|S: {area = number}|>(s: S): S return s end
    largest(_ as {r = number})
]],
	"{no_key}"
)
analyze(
	[[
    local function largest<|S: {area = number}|>(s: S): S return s end
    largest<|{r = number}|>(_ as {r = number})
]],
	"{no_key}"
)
analyze[[
    -- a generic function with no body is the type of a function that is generic
    local type Id = function<|T: any|>(x: T): T end
    local f = _ as Id
    attest.equal(f(1), _ as number)
    attest.equal(f("a"), _ as string)
    local r = {cb = f}
    attest.equal(r.cb(true), _ as boolean)

    local type Cmp = function<|T: any|>(a: T, b: T): boolean end
    local c = _ as Cmp
    attest.equal(c(1, 2), _ as boolean)
]]
analyze[[
    -- f<|T|>(x) is a call in the code, x is code too
    local function unwrap<|T: any|>(x: T | nil): T
        if x then return x end
        error("nil")
    end
    attest.equal(unwrap<|number|>(_ as number | nil), _ as number)
    local t = {a = unwrap<|string|>(_ as string | nil), [2] = unwrap<|number|>(tonumber("1") or 0)}
    attest.equal(t.a, _ as string)
    attest.equal(t[2], _ as number)
]]
analyze[[
    -- function<|T|>(x: T) is a generic function too, as is function M.f<|T|>
    local id = function<|T: any|>(x: T): T return x end
    attest.equal(id(1), _ as number)
    attest.equal(id("a"), _ as string)
    local M = {}
    function M.id<|T: any|>(x: T): T return x end
    attest.equal(M.id(true), _ as boolean)
]]
analyze[[
    -- x: T of T: Type is a Type in the body, like x: Type, and is a T to what it returns
    local type Type = {typename = string, typeid = number}

    local function a_type<|T: Type|>(t: T): T
        attest.equal(t.typename, _ as string)
        t.typeid = 5
        return t
    end

    local v = a_type({typename = "x", typeid = 1, args = {}})
    attest.equal<|typeof v.args, {}|>
]]
analyze(
	[[
    local type Type = {typename = string, typeid = number}
    local function a_type<|T: Type|>(t: T): T return t.args end
    a_type({typename = "x", typeid = 1, args = {}})
]],
	"has no key \"args\""
)
analyze(
	[[
    local type Type = {typename = string, typeid = number}
    local function a_type<|T: Type|>(t: T): T return {typename = "a", typeid = 1} end
    a_type({typename = "x", typeid = 1, args = {}})
]],
	"return #1"
)
analyze[[
    -- x: ref T is the table that is given, like x: ref Type, what the body writes to it is what the caller has
    local type Type = {typename = string, typeid = number}

    local function a_type<|T: Type|>(t: ref T): T
        attest.equal(t.typename, "x")
        t.typeid = 5
        return t
    end

    local x = {typename = "x", typeid = 1, args = {}}
    local v = a_type(x)
    attest.equal(x.typeid, 5)
    attest.equal(v.typeid, 5)
]]
