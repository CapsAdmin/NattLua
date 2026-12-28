analyze[[
        local function test(): ErrorReturn<|{foo = number}|>
            if math.random() > 0.5 then return {foo = 2} end
        
            return nil, "uh oh"
        end
        
        local x, y = test()
        
        attest.equal(x, _ as nil | {foo = number})
        attest.equal(y, _ as nil | string)
    ]]
analyze[[

    local function last_error()
        if math.random() > 0.5 then
            return "strerror returns null"
        end

        if math.random() > 0.5 then
            return _ as string
        end

        return "no error"
    end

    local function test(): ErrorReturn<|{foo = number}|>
        if math.random() > 0.5 then
            return {foo = _ as number}
        end
        return nil, last_error()
    end    

]]
analyze[[
    local function test(): (1,"lol1") | (2,"lol2")
        return 2, "lol2"
    end    
]]
analyze[[
    local foo: function=()>(true | false, string | nil)
    local ok, err = foo()
    attest.equal(ok, _ as true | false)
    attest.equal(err, _ as nil | string)
]]
analyze[[
    local foo: function=()>((true, 1) | (false, string, 2))
    local x,y,z = foo() 
    attest.equal(x, _ as true | false)
    attest.equal(y, _ as 1 | string)
    attest.equal(z, _ as 2 | nil)
]]
analyze(
	[[
    local function test(): (1,"lol1") | (2,"lol2")
        return "", "lol2"
    end
]],
	"\"\"{any}{mismatch}{any}1"
)
analyze[[
    local function foo()
        return _ as true | (nil, string, number)
    end
    local x,y,z = foo()
    attest.equal(x, _ as true | nil)
    attest.equal(y, _ as string | nil)
    attest.equal(z, _ as number | nil)
]]
analyze[[
    local function foo()
        return _ as true | (nil, (string, number))
    end
    local x,y,z = foo()
    attest.equal(x, _ as true | nil)
    attest.equal(y, _ as string | nil)
    attest.equal(z, _ as number | nil)
]]
analyze[[
    local function foo()
        return _ as (true | (nil, string, number))
    end
    local x,y,z = foo()
    attest.equal(x, _ as true | nil)
    attest.equal(y, _ as string | nil)
    attest.equal(z, _ as number | nil)
]]
-- what an early return with a part that is not tracked says is nothing, the values of a tuple stay correlated
analyze[[
    local function inner(x: number): (true, nil) | (false, {[number] = string})
        if x > 1 then return true end
        return false, {"no"}
    end
    local function f(): boolean return math.random() > 0.5 end
    local function need(r: {[number] = string}) end

    local function A(x: number)
        local ok, reason = inner(x)
        if f() and not ok then return end
        if not ok then need(reason) end
    end
    A(_ as number)

    local function B(x: number)
        local ok, reason = inner(x)
        if not ok and f() then return end
        if not ok then need(reason) end
    end
    B(_ as number)
]]
-- what was taken apart from a tuple union and returned as it was is the tuple union
analyze[[
    local function inner(x: number): (true, nil) | (false, {[number] = string})
        if x > 1 then return true end
        return false, {"no"}
    end
    local function outer(x: number): (true, nil) | (false, {[number] = string})
        local ok, err = inner(x)
        if ok and x > 2 then print(1) end
        return ok, err
    end
    local a, b = outer(_ as number)
    if not a then attest.equal(b, _ as {[number] = string}) end
]]
-- a call that returns a tuple union and is not the last argument passes its first value
analyze[[
    local function get(): (string, nil) | (false, number)
        return _ as any
    end
    local function f(s: number, a: string | false, b: number, c: number)
        attest.equal(a, _ as string | false)
    end
    f(1, get(), 2, 3)
]]
-- a call that returns a tuple union and is the last of several arguments gives its values to the parameters from there
analyze[[
    local function get(): (number, nil) | (false, string)
        return _ as any
    end
    local function f(s: string, ok: number | false, err: string | nil) end
    f("a", get())
]]
analyze[[
    -- a call that is not the last value returned gives its first value, and ... too
    local function two(): string | nil, number | nil
        return "a", 1
    end

    local function f(): string | nil, number | nil
        return two(), 2
    end

    local function g(...: ...number): number, string
        return ..., "x"
    end

    attest.equal(f(), _ as string | nil)
    attest.equal(select(2, f()), _ as number | nil)
    attest.equal(select(2, g(1, 2)), _ as string)
]]
analyze[[
    -- a type of one name keeps the tuples of a union, so it can be a return type
    local type Result = (string, nil) | (nil, string)
    attest.equal<|Result, (string, nil) | (nil, string)|>

    local function f(x: number): Result
        if x > 1 then return nil, "err" end
        return "ok"
    end

    local a, b = f(_ as number)
    if not a then attest.equal(b, _ as string) end
]]

-- a call after the first gives what the first one returned, also the values at the end that can be nil
analyze[[
	local function optional(x: number)
		return 1, _ as nil | string, _ as any
	end

	for _ = 1, 2 do
		local a, b, c = optional(1)
		attest.equal(a, 1)
		attest.equal(b, _ as nil | string)
		attest.equal(c, _ as any)
	end

	local a, b, c = optional(1)
	attest.equal(a, 1)
	attest.equal(b, _ as nil | string)
	attest.equal(c, _ as any)
]]
