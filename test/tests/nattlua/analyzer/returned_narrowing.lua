-- a function that returns a condition says what that condition says of the tables it is given:
-- if x:IsLiteral() then is if x.Data ~= false then
analyze[[
    local META = {}
    META.__index = META
    type META.@SelfArgument = {Data = string | false}

    function META:IsLiteral()
        return self.Data ~= false
    end

    local function f(s: META.@SelfArgument)
        if s:IsLiteral() then
            attest.equal(s.Data, _ as string)
        else
            attest.equal(s.Data, false)
        end
    end
]]
analyze[[
    -- not inverts it
    local META = {}
    META.__index = META
    type META.@SelfArgument = {Data = string | false}

    function META:IsLiteral()
        return self.Data ~= false
    end

    local function f(s: META.@SelfArgument)
        if not s:IsLiteral() then
            attest.equal(s.Data, false)
        else
            attest.equal(s.Data, _ as string)
        end
    end
]]
analyze[[
    -- when an and is false, either side can be, so nothing is known of them
    local META = {}
    META.__index = META
    type META.@SelfArgument = {Data = string | false, Other = number | nil}

    function META:IsBoth()
        return self.Data ~= false and self.Other ~= nil
    end

    local function f(s: META.@SelfArgument)
        if s:IsBoth() then
            attest.equal(s.Data, _ as string)
            attest.equal(s.Other, _ as number)
        else
            attest.equal(s.Data, _ as string | false)
            attest.equal(s.Other, _ as number | nil)
        end
    end
]]
analyze[[
    -- a function that can return something else first is not what its last return says
    local META = {}
    META.__index = META
    type META.@SelfArgument = {Data = string | false, Other = number | nil}

    function META:EarlyOut()
        if self.Other then return false end
        return self.Data ~= false
    end

    local function f(s: META.@SelfArgument)
        if s:EarlyOut() then
            attest.equal(s.Data, _ as string | false)
        end
    end
]]
analyze[[
    -- a call that is not a condition narrows nothing
    local META = {}
    META.__index = META
    type META.@SelfArgument = {Data = string | false}

    function META:IsLiteral()
        return self.Data ~= false
    end

    local function f(s: META.@SelfArgument)
        local x = s:IsLiteral()
        attest.equal(s.Data, _ as string | false)
    end
]]
analyze[[
    -- a function with a declared signature is analyzed once, the calls after it narrow too, and what the
    -- caller knows of the field is kept
    local type T = {Data = string | false}

    local function is_literal(t: T)
        return t.Data ~= false
    end

    local function f(s: T)
        local x = is_literal(s)

        if is_literal(s) then
            attest.equal(s.Data, _ as string)
        end
    end

    local function g(s: {Data = "a" | "b" | false})
        if is_literal(s) then
            attest.equal(s.Data, _ as "a" | "b")
        end
    end
]]
analyze[[
    -- returning the field is the field being true
    local type T = {Data = string | false}

    local function get_data(t: T)
        return t.Data
    end

    local function f(s: T)
        if get_data(s) then
            attest.equal(s.Data, _ as string)
        end
    end
]]
analyze[[
    -- what is known where a function is called holds in its body when it is analyzed for that call
    local META = {}
    META.__index = META
    type META.@SelfArgument = {Data = string | false}

    function META:IsLiteral()
        return self.Data ~= false
    end

    function META:GetData()
        return self.Data
    end

    local function f(s: META.@SelfArgument)
        if s:IsLiteral() then
            attest.equal(s:GetData(), _ as string)
        end
    end
]]
analyze[[
    -- a function with a declared signature is analyzed once for all of its calls, which can't know what the first
    -- of them knew
    local type T = {x = string | false}

    local function g(t: T)
        return t.x
    end

    local function f(t: T)
        if t.x then
            local a = g(t)
        end

        attest.equal(g(t), _ as string | false)
    end
]]
analyze[[
    -- the right side of an and knows what the call on the left side says, also in a function it calls
    local META = {}
    META.__index = META
    type META.@SelfArgument = {Data = string | false}

    function META:IsLiteral()
        return self.Data ~= false
    end

    function META:GetData()
        return self.Data
    end

    local function f(s: META.@SelfArgument)
        if s:IsLiteral() and s.Data:sub(1, 1) == "@" then end

        if s:IsLiteral() and s:GetData():sub(1, 1) == "@" then end
    end
]]
-- a function without a declared signature that is called many times is not analyzed again, it still narrows
analyze([[
    local META = {}
    META.__index = META
    type META.@SelfArgument = {Data = string | false}

    function META:IsLiteral()
        return self.Data ~= false
    end

    local function f(s: META.@SelfArgument)
]] .. string.rep("        local _ = s:IsLiteral()\n", 55) .. [[
        if s:IsLiteral() then
            attest.equal(s.Data, _ as string)
        end
    end
]])
analyze[[
    -- a function that returns an and says nothing of the parts of it when it is false
    local type T = {Type = "a" | "b", lit = boolean}

    local function is_a_lit(t: T)
        return t.Type == "a" and t.lit
    end

    local function f(t: T)
        if not is_a_lit(t) then
            attest.equal(t.Type, _ as "a" | "b")
        end
    end
]]

-- a function that is made after an early return is analyzed later, and still reads what the variable is there
analyze[[
	local function get(): {foo = number} | nil end
	local function test()
		local a = get()
		if not a then return end
		return function(n: number)
			attest.equal(a, _ as {foo = number})
			return a.foo
		end
	end
	test()
]]

-- what a variable from outside of the function was given is known after it, and not what it was narrowed to
analyze[[
	local function get(): {foo = number} | nil end
	local x: nil | number | {foo = number}
	local y: nil | number
	local function test()
		do
			y = _ as nil | number
			if not y then return end
			attest.equal(y, _ as number)
		end
		x = get()
		if not x then return end
		attest.equal(x, _ as {foo = number})
	end
	test()
	attest.equal(x, _ as nil | {foo = number})
	attest.equal(y, _ as nil | number)
]]

-- what a call gives is still a value of its type after a field of it is narrowed, whose other fields are narrowed as before
analyze[[
	local META = {}
	META.__index = META
	type META.@SelfArgument = {@MetaTable = META, kind = "a", parent = nil | {foo = number}} | {@MetaTable = META, kind = "b", parent = nil | {foo = number}}
	local type Hover = {obj = 1 | nil, token = META.@SelfArgument}
	local function get(): Hover | nil end
	local function test()
		local data = get()
		if not data or not data.obj then return end
		attest.equal(data.token.parent and data.token.parent.foo, _ as nil | number)
	end
]]
