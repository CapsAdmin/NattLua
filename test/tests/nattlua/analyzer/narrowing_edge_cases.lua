--[[
    Edge case tests for mutation tracking, narrowing through stored conditions,
    and/or scope unification, and LeftRightSource chain traversal.
    
    Created after unifying:
      - upvalue and table tracking into shared tracked_objects
      - expression-level and/or with statement-level if/else scopes
      - LeftRightSource chain traversal for stored conditions
]]
-- ==========================================================================
-- Stored condition narrowing (single variable)
-- ==========================================================================
-- simple stored ~= nil
analyze[[
    local x = 1 as number | nil
    local check = x ~= nil
    if check then
        attest.equal(x, 1 as number)
    end
]]
-- stored == nil with negated if (inverted stored condition)
analyze[[
    local x = 1 as number | nil
    local check = x == nil
    if not check then
        attest.equal(x, 1 as number)
    end
]]
-- stored truthy check
analyze[[
    local x = 1 as number | nil
    local check = x
    if check then
        attest.equal(check, 1 as number)
    end
]]
-- ==========================================================================
-- Compound stored conditions (and)
-- ==========================================================================
-- two variables via and
analyze[[
    local a = 1 as number | nil
    local b = 1 as string | nil
    local check = (a ~= nil) and (b ~= nil)
    if check then
        attest.equal(a, 1 as number)
        attest.equal(b, 1 as string)
    end
]]
-- three variables via and chain
analyze[[
    local a = 1 as number | nil
    local b = 1 as string | nil
    local c = 1 as boolean | nil
    local check = (a ~= nil) and (b ~= nil) and (c ~= nil)
    if check then
        attest.equal(a, 1 as number)
        attest.equal(b, 1 as string)
        attest.equal(c, 1 as boolean)
    end
]]
-- ==========================================================================
-- and/or narrowing inside function calls (expression scope unification)
-- ==========================================================================
-- function called in and branch sees narrowed upvalue
analyze[[
    local x: number | nil
    local function check_x()
        attest.equal(x, _ as number)
    end
    local res = x and check_x()
]]
-- function called in or branch sees narrowed (falsy) upvalue
analyze[[
    local x: number | false
    local function check_x()
        attest.equal(x, false)
    end
    local res = x or check_x()
]]
-- nested and with function call
analyze[[
    local a: number | nil
    local b: string | nil
    local function check()
        attest.equal(a, _ as number)
        attest.equal(b, _ as string)
    end
    local res = a and b and check()
]]
-- ==========================================================================
-- and/or inside condition expressions (should NOT create extra scopes)
-- ==========================================================================
-- and inside if condition
analyze[[
    local x: number | nil
    local y: string | nil
    if x and y then
        attest.equal(x, _ as number)
        attest.equal(y, _ as string)
    end
]]
-- or inside if condition preserves narrowing
analyze[[
    local x: 1 | 2 | 3
    if x == 1 or x == 2 then
        attest.equal(x, _ as 1 | 2)
    else
        attest.equal(x, _ as 3)
    end
]]
-- nested and/or inside if condition
analyze[[
    local a: nil | 1
    if a or true and a or false then
        attest.equal(a, _ as 1)
    end
    attest.equal(a, _ as 1 | nil)
]]
-- ==========================================================================
-- Dependent type narrowing (discriminated unions)
-- should NOT be broken by LeftRightSource traversal
-- ==========================================================================
-- basic discriminant narrowing
analyze([[
    local type A = {Type = "human", name = string}
    local type B = {Type = "cat", lives = number}
    local x: A | B
    if x.Type == "cat" then
        attest.equal(x.Type, "cat")
    end
    if x.Type == "human" then
        attest.equal(x.Type, "human")
    end
]])
-- discriminant with else
analyze([[
    local type A = {kind = "a", val = number}
    local type B = {kind = "b", val = string}
    local x: A | B
    if x.kind == "a" then
        attest.equal(x.kind, "a")
    else
        attest.equal(x.kind, "b")
    end
]])
-- ==========================================================================
-- Local alias narrowing
-- ==========================================================================
-- alias narrows the local, original union is unchanged
analyze[[
    local x: number | nil
    local val = x
    if val then
        attest.equal(val, _ as number)
    end
    attest.equal(x, _ as number | nil)
]]
-- ==========================================================================
-- Table field narrowing (direct, not through stored checks)
-- ==========================================================================
-- direct truthiness check on table field
analyze[[
    local t: {foo = nil | number}
    if t.foo then
        attest.equal(t.foo, _ as number)
    end
]]
-- direct ~= nil check on table field
analyze[[
    local t: {foo = nil | number}
    if t.foo ~= nil then
        attest.equal(t.foo, _ as number)
    end
]]
-- early return narrows remainder
analyze[[
    local t: {foo = nil | number}
    if not t.foo then return end
    attest.equal(t.foo, _ as number)
]]
-- ==========================================================================
-- Combined expression and statement narrowing
-- ==========================================================================
-- and expression assigns narrowed value
analyze[[
    local x: nil | number
    local y: nil | string
    local result = x and y
    attest.equal(result, _ as nil | string)
]]
-- or expression assigns narrowed value
analyze[[
    local x: false | number
    local result = x or "fallback"
    attest.equal(result, _ as number | "fallback")
]]
-- and/or with literals
analyze[[
    local a: 1, b: 2
    local result = a and b
    attest.equal(result, 2)
]]
analyze[[
    local a = false
    local result = a or 42
    attest.equal(result, 42)
]]
-- ==========================================================================
-- Edge cases: multiple narrowing in sequence
-- ==========================================================================
-- sequential if blocks don't interfere
analyze[[
    local x: number | nil
    local y: string | nil
    if x then
        attest.equal(x, _ as number)
    end
    if y then
        attest.equal(y, _ as string)
    end
    attest.equal(x, _ as number | nil)
    attest.equal(y, _ as string | nil)
]]
-- narrowing same variable in nested ifs
analyze[[
    local x: 1 | 2 | 3
    if x == 1 then
        attest.equal(x, 1)
    else
        attest.equal(x, _ as 2 | 3)
        if x == 2 then
            attest.equal(x, 2)
        else
            attest.equal(x, 3)
        end
    end
]]
-- ==========================================================================
-- Edge cases: not operator interactions
-- ==========================================================================
-- not with stored condition
analyze[[
    local x: number | nil
    local is_nil = x == nil
    if is_nil then
        attest.equal(x, nil)
    end
]]
-- double negation narrowing
analyze[[
    local x: number | nil
    if not not x then
        attest.equal(x, _ as number)
    end
]]
-- ==========================================================================
-- while loop condition narrowing
-- ==========================================================================
analyze[[
    local x: number | nil
    while x do
        attest.equal(x, _ as number)
        break
    end
]]
-- ==========================================================================
-- and/or result type combinations
-- ==========================================================================
-- or with certainly-false left
analyze[[
    local result = false or 42
    attest.equal(result, 42)
]]
-- and with certainly-true left
analyze[[
    local result = true and "hello"
    attest.equal(result, "hello")
]]
-- and with certainly-false left
analyze[[
    local result = nil and "hello"
    attest.equal(result, nil)
]]
-- chained or with mixed types (a and b are always falsy, so result is c)
analyze[[
    local a: nil | false
    local b: nil | false
    local c: number
    local result = a or b or c
    attest.equal(result, _ as number)
]]
-- ==========================================================================
-- Future / harder edge cases (pending)
-- ==========================================================================
-- narrowing table fields through stored checks
analyze[[
    local t = {x = 1 as number | nil}
    local check = t.x ~= nil
    if check then
        attest.equal(t.x, 1 as number)
    end
]]
-- narrowing table field via local alias back-propagation
analyze[[
    local t = {foo = 1 as number | nil}
    local val = t.foo
    if val then
        attest.equal(t.foo, 1 as number)
    end
]]
-- TODO: and/or in else branches of stored conditions
pending[[
    local a: number | nil
    local b: string | nil
    local check = (a ~= nil) and (b ~= nil)
    if not check then
        -- at least one is nil, but we can't know which
        attest.equal(a, _ as number | nil)
        attest.equal(b, _ as string | nil)
    end
]]
-- stored condition with type() check
analyze[[
    local x: number | string
    local is_num = type(x) == "number"
    if is_num then
        attest.equal(x, _ as number)
    end
]]
-- stored condition reused in multiple branches
analyze[[
    local x: number | nil
    local ok = x ~= nil
    if ok then
        attest.equal(x, _ as number)
    end
    -- later, same check reused
    if ok then
        attest.equal(x, _ as number)
    end
]]
-- triple negation: not not not x → same as not x
analyze[[
    local x: number | nil
    if not not not x then
        attest.equal(x, nil)
    end
]]
-- quadruple negation: not not not not x → same as x
analyze[[
    local x: number | nil
    if not not not not x then
        attest.equal(x, _ as number)
    end
]]
-- not with stored condition and triple negation
analyze[[
    local x: number | nil
    local check = x ~= nil
    if not not not check then
        attest.equal(x, nil)
    end
]]
-- not with table field narrowing
analyze[[
    local t: {foo = nil | 1}
    if not t.foo then return end
    attest.equal(t.foo, 1)
]]
-- not not with table field narrowing
analyze[[
    local t: {foo = nil | 1}
    if not not t.foo then return end
    attest.equal(t.foo, nil)
]]
-- nested not in or expression
analyze[[
    local a: nil | 1
    local b: nil | 2
    local result = (not a) or b
    -- not a is true when a is nil, false when a is 1
    -- so result is: (a is nil) or (b when a is 1)
    attest.equal(result, _ as 2 | nil | true)
]]

-- narrowing by truthiness in a branch where the variable was compared with another variable
analyze[[
    local function f(x: string | nil, y: string | nil)
        if x == y then
            if x then attest.equal(x, _ as string) end
            if y then attest.equal(y, _ as string) end
        end
    end
]]
analyze[[
    local function f(a: {[number] = string}, b: {[number] = string}, i: number, j: number)
        local x = a[i]
        local y = b[j]

        if x == y then
            if x then local s: string = x end
        end
    end
]]

-- a union of tables is narrowed by the field that tells them apart, also for what is after an
-- early return
analyze[[
    local type A = {Type = "a", x = number}
    local type B = {Type = "b", y = string}

    local function equal(o: A | B)
        if o.Type == "a" then return 1 end

        attest.equal(o.Type, "b")
        attest.equal(o, B)
    end

    local function not_equal(o: A | B)
        if o.Type ~= "a" then return 1 end

        attest.equal(o.Type, "a")
        attest.equal(o, A)
    end

    local function chain(o: A | B)
        if o.Type == "a" then return o.x end

        if o.Type == "b" then return o.y end

        return 3
    end
]]

-- when a condition with an and is false only one of its parts has to be, so after an early return
-- on it nothing is known of the parts
analyze[[
    local function f(ok: boolean, y: boolean)
        if not ok and y then return 1 end

        attest.equal(ok, _ as boolean)

        if not ok then return 2 end

        attest.equal(ok, true)
        return 3
    end
]]
analyze[[
    local function f(ok: boolean, a: {IsCalled = function=(self)>(boolean)})
        if not ok and not a:IsCalled() then return 1 end

        attest.equal(ok, _ as boolean)
    end
]]
analyze[[
    local function f(ok: boolean, y: boolean)
        if not ok and y then
            return 1
        else
            attest.equal(ok, _ as boolean)
        end
    end
]]

-- the right side of an and is analyzed knowing the left side is true, also when the and is negated
analyze[[
    local function f(info: {a = number} | nil, p: number)
        if not (info and info.a > p) then return 1 end

        return 2
    end

    local function g(info: {a = number} | nil, p: number)
        local ok = not (info and info.a > p)
        return ok
    end

    local function h(info: {a = number} | nil, p: number)
        for _ = 1, 10 do
            if not (info and info.a > p) then break end
        end
    end
]]
analyze[[
    local function f(a: string | nil, b: string | nil)
        local ok = not (a == nil or #a > 5)
        return ok
    end
]]

-- what the condition of an if says about a variable is only so where the if is reached, so it is not
-- when the if is in a block that might not be run
analyze(
	[[
    local m: number | nil

    if _ as boolean then
        if not m then m = 1 end
    end

    local x: number = m
]],
	"nil is not a subset of number"
)
analyze(
	[[
    local t: {x = number | nil} = {x = nil}

    if _ as boolean then
        if not t.x then t.x = 1 end
    end

    local x: number = t.x
]],
	"nil is not a subset of number"
)
analyze[[
    local m: number | nil

    if _ as boolean then
        if not m then m = 1 end

        local x: number = m
    end
]]

-- a function that might throw an error does not say anything about the condition it was called under,
-- the code after it is reached when it did not throw
analyze[[
    local function check(x: boolean)
        if x then error("boom") end
    end

    local function f(a: string | nil)
        if a then
            check(_ as boolean)
            attest.equal(a, _ as string)
        end
    end
]]
-- one that does throw does say it, the code after it is not reached
analyze[[
    local function fail()
        error("boom")
    end

    local function f(a: string | nil)
        if not a then fail() end

        attest.equal(a, _ as string)
    end
]]

-- the condition of an elseif is only looked at when the ones before it were not true
analyze[[
    local function a(arg: {x = string} | nil)
        if not arg then
            return 2
        elseif arg.x == "table" then
            return 3
        end
    end
]]
analyze[[
    local function a(arg: {x = string} | nil, c: boolean)
        if not arg and c then
            return 1
        elseif not arg then
            return 2
        elseif arg.x == "table" then
            return 3
        elseif arg.x == "function" then
            return 4
        end
    end
]]
analyze[[
    -- in a and (b or c), a is true in c and b is false in it
    local type A = {Type = "a", x = number}
    local type B = {Type = "b", y = string}

    local function f(raw: boolean, key: A | B)
        if not raw and (key.Type ~= "a" or attest.equal(key, _ as A)) then end
    end

    local function g(path: string | nil, key: A | B)
        if path and (key.Type ~= "a" or attest.equal(path, _ as string)) then end
    end
]]
analyze[[
    -- a side of an or that is never true can't be what made it true
    local a: nil | 1

    if a or false then
        attest.equal(a, _ as 1)
    end
]]
analyze[[
    -- a field that is one of several tables is narrowed by a field of it
    local type A = {Type = "a", a = number}
    local type B = {Type = "b", b = string}

    local function f(t: {x = A | B})
        if t.x.Type == "a" then
            attest.equal(t.x.a, _ as number)
        end
    end
]]
analyze[[
    -- a field of a field is compared, the value that has the field is still what it is when the comparison is false
    local type A = {Type = "a"}
    local type B = {Type = "b"}
    local type T = {x = A | B}

    local function f(t: T | false)
        if not t or t.x.Type ~= "a" then return end

        attest.equal(t, _ as T)
    end
]]
analyze[[
    -- the same when the table is one of several tables, each of which has the field
    local type A = {Type = "a", a = number}
    local type B = {Type = "b", b = string}
    local type C = {Type = "c", x = A | B}
    local type D = {Type = "d", x = false | A | B}

    local function f(t: C | D)
        if t.x and t.x.Type == "a" then
            attest.equal(t.x.a, _ as number)
        end

        if t.x and t.x.Type ~= "a" then
            attest.equal(t.x.b, _ as string)
        end
    end
]]
analyze[[
    -- what a branch that returned wrote is not what comes after it in the function
    local function f(c: boolean)
        local d: number | nil = 1

        if c then
            d = nil
            return
        end

        attest.equal(d, _ as number)
    end
]]
analyze[[
    -- what a branch that broke out of a loop wrote is not what comes after it in the loop
    local function f(list: List<|number|>)
        for _, v in ipairs(list) do
            local d: number | nil = 1

            if v > 1 then
                d = nil
                break
            end

            attest.equal(d, _ as number)
        end
    end
]]
analyze[[
    -- what is written to a variable that is declared without a value is not written to what it is declared as
    local type A = {a = number}
    local m: A | {b = number}
    m.x = 1
    attest.equal<|A, {a = number}|>
]]
analyze[[
    -- any assigned to a variable that can be any stays what it is, it is not all of what the variable can be
    local function f(config: nil | any)
        config = config or {}
        local x = config.file_path
    end
]]
analyze[[
    -- type(x) of any is any type name, and what it is compared to says what x is
    local a = _ as any

    if type(a) == "number" then attest.equal(a, _ as number) end

    local b = _ as any | nil

    if type(b) == "number" then attest.equal(b, _ as number) end
]]
analyze[[
    -- two variables that are given the same any are narrowed each on their own
    local function f(...: ...any)
        local a, b = ...

        if type(a) == "string" then
            attest.equal(a, _ as string)
            attest.equal(b, _ as any)
        end
    end
]]
analyze[[
    -- a method that all of them have is called, not what it gives does not say which of them it is
    local type A = {Type = "a", IsNil = function=(self: any)>(boolean)}
    local type B = {Type = "b", IsNil = function=(self: any)>(boolean)}

    local function f(kv: {val = A | B})
        if not kv.val:IsNil() then
            attest.equal(kv.val.Type, _ as "a" | "b")
        end
    end
]]
analyze[[
    -- a string that is not "x" is still a string
    local function f(s: false | string)
        if s == "x" then
            attest.equal(s, _ as string)
        elseif s == "y" then
            attest.equal(s, _ as string)
        else
            attest.equal(s, _ as false | string)
        end
    end
]]
analyze[[
    -- what x or y says of x is not what a later value that x is part of says of it
    local function f(v: string | number | false, c: boolean)
        local val = v
        val = val or true
        local lens = c and val

        if not lens then
            attest.equal(val, _ as string | number | true)
        end
    end
]]
