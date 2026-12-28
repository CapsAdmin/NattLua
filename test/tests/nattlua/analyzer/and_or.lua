analyze[[
        -- order of 'and' expression
        local res = 0
        local a = function(x) 
            if res == 0 then
                attest.equal(x, 1)
            elseif res == 1 then
                attest.equal(x, 2)
            end
            res = x
            return true 
        end
        local b = a(1) and a(2)
    ]]

do
	_G.TEST_DISABLE_ERROR_PRINT = true
	analyze[[
        local a: false | {foo = true}
        
        -- if left side is false or something, return a union of the left and right side
        local b = a and a.foo

        attest.equal(b, _ as false | true)
    ]]
	_G.TEST_DISABLE_ERROR_PRINT = false
end

analyze[[        
        local a = function(arg) 
            attest.equal(arg, 1)
            return false
        end
        
        -- if left side of 'and' is false, don't analyze the right side
        local b = a(1) and a(2)
    ]]
analyze[[
        local a = function(arg) 
            attest.equal(arg, 1)
            return 1337
        end
        
        -- if left side of 'or' is true, don't analyze the right side
        local b = a(1) or a(2)
        attest.equal(b, 1337)
    ]]
analyze[[
        local a = function(arg) 
            if arg == 1 then return false end
            return 1337
        end
        
        -- right side of or
        local b = a(1) or a(2)
        attest.equal(b, 1337)
    ]]
analyze[[
        local maybe: false | true
        local b = maybe or 1
        attest.equal(b, _ as true | 1)
    ]]
analyze[[
        local maybe: false | true
        local b = maybe or maybe
        attest.equal(b, _ as true | false)
    ]]
analyze[[
        local maybe: false | true
        local maybe2: nil | 1337
        local b = maybe or maybe2
        attest.equal(b, _ as 1337 | nil | true)
    ]]
analyze[[
        local maybe: false | true
        local maybe2: nil | 1337
        local b = maybe2 or maybe
        attest.equal(b, _ as 1337 | false | true)
    ]]
-- an arithmetic expression in the left side of or does not narrow what it is made of on the right side
analyze[[
    local function T(s: string, o: number): boolean return math.random() > 0.5 end
    local function F(offset: number | nil)
        offset = offset or 0
        return (T("{", offset + 0) and T("x", offset + 1)) or (T("y", offset + 0) and T(",", offset + 1))
    end
    F()
    F(1)
]]
analyze[[
    local function need(n: number) end
    local function F(offset: number | nil)
        offset = offset or 0
        need(offset)
    end
    F()
]]
-- what the right side of an and says of a variable is what it is when the and is true
analyze[[
    local function F(x: number | string | nil)
        if x and type(x) == "number" then attest.equal(x, _ as number) end
    end
    F(_ as number | string | nil)

    local function G(x: 1 | 2 | 3 | nil)
        if x and x == 1 then attest.equal(x, 1) end
    end
    G(_ as 1 | 2 | 3 | nil)

    local function H(x: 1 | 2 | 3)
        if x == 1 or x == 2 then attest.equal(x, _ as 1 | 2) end
    end
    H(_ as 1 | 2 | 3)

    local type A = {Type = "a", a = number}
    local type B = {Type = "b", b = string}
    local function I(x: A | B | nil)
        if x and x.Type == "a" then attest.equal(x.a, _ as number) end
    end
    I(_ as A | B | nil)
]]
-- what one side of an or says of a variable is not what it is when the other side is what is true
analyze[[
    local type A = {Type = "a"}
    local type B = {Type = "b"}
    local function f(l: A | B, r: A | B)
        if l.Type == "a" or r.Type == "a" then
            attest.equal(l, _ as A | B)
        else
            attest.equal(l, _ as B)
        end
    end
    f(_ as A | B, _ as A | B)
]]
analyze[[
    -- an and gives the left side only when it is nil or false, so any and x is nil, false or x
    local a = _ as any
    local v = _ as {x = number}
    attest.equal(a and v, _ as nil | false | {x = number})
    attest.equal(a and 1, _ as nil | false | 1)
    attest.equal(a and a.b, _ as any)
    attest.equal(a or v, _ as any)
    local r = a and v

    if r then attest.equal(r, _ as {x = number}) end
]]
analyze[[
    -- the right side of a and b or a is only reached when a is false if b is always true, whatever kind of expression it is
    local type R = {[number] = any}
    local declared: function=(string)>(R)
    local function plain(s: string): R return {s} end
    local function maybe(s: string | nil) return s end

    local function f(a: string | R, r: R)
        attest.equal(type(a) == "string" and declared(a) or a, _ as R)
        attest.equal(type(a) == "string" and plain(a) or a, _ as R)
        attest.equal(type(a) == "string" and r or a, _ as R)
        attest.equal(type(a) == "string" and {1} or a, _ as R | {1})
        attest.equal(type(a) == "string" and (a .. "a") or a, _ as R | string)
    end

    local function g(a: string | nil)
        attest.equal(a and maybe(a) or a, _ as string | nil)
        attest.superset_of(_ as number | nil, a and #a or a)
    end
]]
