analyze([[
    local type i = 0
    for k,v in ipairs(_ as any) do 
        attest.equal(k, _ as any)
        attest.equal(v, _ as any)
    
        type i = i + 1
    end
    
    attest.equal<|i, 2|>
]])
analyze[[
    local tbl: {[number] = {
        foo = nil | {[number] = boolean}
    }}
    
    for k,v in ipairs(tbl) do
        if v.foo then
            attest.equal(v.foo,  _ as {[number] = boolean})
        end
    end
]]
analyze[[
    local function test(): number
        local foo = 1
        return 1
    end
    
    for _, token in ipairs({1}) do
        break
    end

    -- make sure break does not leak onto deferred analysis of test()
]]
analyze[[
    local sum = 0

    for i, num in ipairs({10, 20}) do
        sum = sum + i + num
    end
    
    attest.equal(sum, 33)
]]
analyze[[
    local sum = 0

    for i, num in ipairs({10, 20}) do
        sum = sum + i + num
        if math.random() > 0.5 then
            break
        end
    end

    attest.equal(sum, _ as number)
]]
analyze[[
    local e = {
        SOCK_SEQPACKET = 5,
        SOCK_DCCP = 6,
    }
    local what = "SOCK_"
    
    for k, v in pairs(e) do
        if k:sub(0, #what) == what then
            local lol = k:sub(#what + 1)    
            lol:lower()
        end
    end
]]
analyze[[
local function find_real_path_from_ld_script(err: string)
	local header = "/* GNU ld script"
	local path

	for _, _ in pairs(_ as {[string] = string}) do
		--for i = _ as number, _ as number do
		local line = _ as string
		path = line:match("GROUP %( (.-) ") or line:match("INPUT %( (.-) ")

		if path then break end
	end

	attest.equal(path, _ as nil | string)
	return path
end

]]
analyze[[
   local function sort(a: ref any, b: ref any)
	return assert(a.key) > assert(b.key)
end

local function to_list(map: ref Table)
	local list = {}

	for k, v in pairs(map) do
		table.insert(list, {key = k, val = v})
	end

	table.sort(list, sort)
	return list
end

local function sorted_pairs(map: ref Table)
	local list = to_list(map)
	local i = 0
	return function()
		i = i + 1

		if not list[i] then return end

		return list[i].key, list[i].val
	end
end

local t = _ as {
	["PixelVisHandle"] = {["functions"] = {}, ["members"] = {}},
	[string] = {["members"] = {}, ["functions"] = {}},
}

for k, v in sorted_pairs(t) do
	attest.equal(k, _ as string | "PixelVisHandle")
	attest.equal(v, _ as {["functions"] = {}, ["members"] = {}})
end
]]

analyze[[
    -- every return path of the iterator is nil at the second index
    local function it()
        if _ as boolean then return nil, nil end

        return nil
    end

    for x, y in it do end
]]
-- a field that was narrowed is iterated as the table it is, not as what the field could be
analyze[[
    local function d(config: {messages = nil | List<|string|>})
        if config.messages then
            for i, msg in ipairs(config.messages) do attest.equal(msg, _ as string) end
        end
    end
    d({messages = {"x"}})
]]
analyze[[
    -- a function that returns the iterator, its state and the first control value gives the loop all three
    local type Block = {[number] = Block | nil}

    local function children_iter(b: Block, at: integer): integer | nil, Block | nil
        at = at + 1
        local c = b[at]

        if c then return at, c end

        return nil
    end

    local function children(b: Block): function=(Block, integer)>(integer | nil, Block | nil), Block, integer
        return children_iter, b, 0
    end

    local function walk(b: Block)
        for idx, child in children(b) do
            attest.equal(idx, _ as number)
        end
    end
]]
analyze[[
    -- a list that is one of several gives what is in any of them
    local function empty(q: boolean, l: List<|string|>)
        local r = {}
        for _, v in ipairs(q and l or {}) do r[1] = v end
        attest.equal(r[1], _ as nil | string)
    end
    local function known(q: boolean, l: {"a", "b"})
        local n = 0
        for _, v in ipairs(q and l or {"c"}) do n = v end
        attest.equal(n, _ as "a" | "b" | "c")
    end
]]
analyze[[
    -- each entry of a list whose type says them, up to the first nil
    local function all(l: {"a", "b"})
        local s = ""
        for i, v in ipairs(l) do s = s .. v end
        attest.equal(s, "ab")
    end
    local function maybe(l: {string, number | nil})
        local n = 0
        for i, v in ipairs(l) do n = i end
        attest.equal(n, _ as 1 | 2)
    end
    local l = {"a", "b", "c"}
    l[2] = nil
    local n = 0
    for i, v in ipairs(l) do n = i end
    attest.equal(n, 1)
]]

-- a key that is a table is a value of its type and not the type, which what is known of the key would be written to
do
	local code = [[
		local type Path = {parent = false | self, name = string}
		local function f(paths: Map<|Path, true|>)
			for path in pairs(paths) do
				if path.parent then attest.equal(path.parent.parent, _ as typeof Path.parent) end

				local root = path

				while root.parent do
					root = root.parent
				end

				attest.equal(paths[path], _ as nil | true)
			end
		end
	]]
	equal(#diagnose(code), 0)
end
