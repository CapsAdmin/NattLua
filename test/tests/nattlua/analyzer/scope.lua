analyze[[
    local lol
    do
        lol = 1
    end

    do
        attest.equal(lol, 1)
    end
]]
analyze([[
    -- test shadow upvalues
    local foo = 1337

    local function test()
        attest.equal(foo, 1337)
    end
    
    local foo = 666
]])
analyze[[
    local foo = 1337

    local function test()
        if math.random() > 0.5 then
            attest.equal(foo, 1337)
        end
    end

    local foo = 666
]]
analyze[[
    local x = 0

    local function lol()
        attest.equal(x, _ as number)
    end
    
    local function foo()
        x = x + 1
    end
    
    local function bar()
        x = x + 1
    end
]]
analyze[[
	local x = {foo = true}
	local lol
	do
		function lol()
			attest.equal<|x, {foo = true}|>
		end
	end

	local x = {foo = false}
	attest.equal<|x, {foo = false}|>
	lol()
]]
-- a function that nothing calls can run after any other, so a variable that they assign to is not what it was last
-- given, whichever of them is first in the code
analyze[[
    local on, depth, name, cur, lim, typed, max = false, 0, "a", nil, nil, 1, 10
    local declared: 1 | 2 = 1
    local obj = {x = 1}
    local shadow = 1
    local m = {}
    function m.set(x: string)
        on = true
        depth = depth + 1
        name = "b"
        cur = x:upper()
        lim = 5
        declared = 2
        obj = {x = 2}
        local shadow = 2
        shadow = 3
    end
    function m.get()
        attest.equal(on, _ as boolean)
        attest.equal(depth, _ as number)
        attest.equal(name, _ as string)
        attest.equal(cur, _ as nil | string)
        attest.equal(lim, _ as nil | number)
        attest.equal(declared, _ as 1 | 2)
        attest.equal(obj.x, _ as 1 | 2)
        attest.equal(shadow, 1)
        attest.equal(max, 10)
        on = true
        attest.equal(on, true)
        if depth == 0 then attest.equal(depth, 0) end
    end
    attest.equal(on, false)
    return m
]]
analyze[[
    local function make()
        local open = false
        local count = 0
        return {
            toggle = function() open = not open count = count + 1 end,
            is_open = function() attest.equal(open, _ as boolean) attest.equal(count, _ as number) end,
        }
    end
    return make
]]
analyze[[
    local m = {}
    local cur, x
    function m.get() attest.equal(cur, _ as nil | string) end
    function m.lazy() if not cur then cur = ("a"):upper() end return cur end
    function m.nested() return function() x = 1 end end
    function m.getx() if x then attest.equal(x, _ as number) end end
    return m
]]
-- what is called is known
analyze[[
    local on = false
    local function set() on = true end
    local function get() return on end
    attest.equal(get(), false)
    set()
    attest.equal(get(), true)
    for i = 1, 2 do local x = 1; x = 2 end
    return get
]]
for _, code in ipairs({
	"function m.set() on = true end function m.get() if on then local x: number = 'analyzed' end end",
	"function m.get() if on then local x: number = 'analyzed' end end function m.set() on = true end",
}) do
	analyze("local on = false local m = {} " .. code, "analyzed.-does not match.-number")
end
