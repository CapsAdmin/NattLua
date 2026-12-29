-- Test that for i = 1, #arr; arr[i] does NOT include nil
-- when the index is bounded by the same array's length
test("bounded index should not include nil", function()
	analyze[[
		local arr: {[number] = string} = {"a", "b", "c"}
		for i = 1, #arr do
			local val = arr[i]
			attest.equal(val, _ as string)
		end
	]]
end)

test("unbounded index should still include nil", function()
	analyze[[
		local arr: {[number] = string} = {"a", "b", "c"}
		local other: {[number] = string} = {"x"}
		for i = 1, #other do
			local val = arr[i]
			attest.equal(val, _ as nil | string)
		end
	]]
end)

test("bounded src[i] push to dst should work", function()
	analyze[[
		local type T = {x = number}
		local dst: {[number] = T} = {{x = 0} as T}
		local src: {[number] = T} = {{x = 1} as T}
		for i = 1, #src do
			dst[#dst + 1] = src[i]
			attest.equal(src[i], _ as T)
		end
	]]
end)

test("a write to a bounded index is checked against what the table is declared as", function()
	analyze[[
		local type List = {[number] = string | nil}

		local function clear(t: List)
			for i = 1, #t do
				t[i] = nil
			end
		end

		local function clear_from_end(t: List)
			for i = #t, 1, -1 do
				t[i] = nil
			end
		end
	]]
	analyze(
		[[
		local type List = {[number] = string}

		local function clear(t: List)
			for i = 1, #t do
				t[i] = nil
			end
		end
	]],
		"nil does not match string"
	)
end)
analyze[[
    -- t[#t] is nil when the list can be empty, which it can't be when it has a first entry
    local type L = List<|string|>
    local type N = nil | string
    local function plain(t: L) attest.equal(t[#t], _ as N) end
    local function local_length(t: L) local n = #t attest.equal(t[n], _ as N) end
    local function first(t: L) if t[1] then attest.equal(t[#t], _ as string) end attest.equal(t[#t], _ as N) end
    local function first_and(t: L) local x = t[1] and t[#t] attest.equal(x, _ as N) if t[1] and t[#t] == "a" then attest.equal(t[#t], _ as string) end end
    local function more(t: L) if #t > 0 then attest.equal(t[#t], _ as string) else attest.equal(t[#t], _ as N) end end
    local function more_swapped(t: L) if 0 < #t then attest.equal(t[#t], _ as string) end end
    local function at_least(t: L) if #t >= 1 then attest.equal(t[#t], _ as string) end end
    local function two(t: L) if #t == 2 then attest.equal(t[#t], _ as string) else attest.equal(t[#t], _ as N) end end
    local function at_least_two(t: L) if #t > 1 then attest.equal(t[#t], _ as string) else attest.equal(t[#t], _ as N) end end
    local function not_zero(t: L) if #t ~= 0 then attest.equal(t[#t], _ as string) end end
    local function returned(t: L) if #t == 0 then return end attest.equal(t[#t], _ as string) end
    local function asserted(t: L) assert(#t > 0) attest.equal(t[#t], _ as string) end
    local function known_length(t: L) local n = #t if n > 0 then attest.equal(t[n], _ as string) end if n ~= 0 then attest.equal(t[n], _ as string) end if n == 0 then return end attest.equal(t[n], _ as string) end
    local function read_before(t: L) local n = #t local x = t[n] if n > 0 then attest.equal(t[n], _ as string) end end
    local function up(t: L) for i = 1, #t do attest.equal(t[i], _ as string) attest.equal(t[#t], _ as N) end end
    local function down(t: L) for i = #t, 1, -1 do attest.equal(t[i], _ as string) end end
    local function down_too_far(t: L) for i = #t, 0, -1 do attest.equal(t[i], _ as N) end end
    local function up_from_zero(t: L) for i = 0, #t do attest.equal(t[i], _ as N) end end
    local function pushed(t: L) t[#t + 1] = "a" attest.equal(t[#t], _ as string) attest.equal(t[1], _ as string) end
    local function pushed_local(t: L) local n = #t + 1 t[n] = "a" attest.equal(t[#t], _ as string) end
    local function inserted(t: L) table.insert(t, "a") attest.equal(t[#t], _ as string) end
    local function pushed_maybe(t: L, q: boolean) if q then t[#t + 1] = "a" end attest.equal(t[#t], _ as N) end
    local function popped(t: L) if #t > 0 then t[#t] = nil attest.equal(t[#t], _ as N) end end
    local function removed(t: L) if #t > 0 then table.remove(t) attest.equal(t[#t], _ as N) end end
    local function field(o: {l = L}) if #o.l > 0 then attest.equal(o.l[#o.l], _ as string) end attest.equal(o.l[#o.l], _ as N) end
    local function while_more(t: L) while #t > 0 do attest.equal(t[#t], _ as string) t[#t] = nil end end
    local function whole(t: {[number] = string}) attest.equal(t[#t], _ as string) end
    local function known(t: {"a", "b"}) attest.equal(t[#t], _ as "b") end
    local function either(t: L, q: boolean) if #t > 0 and q then attest.equal(t[#t], _ as string) end if q or #t > 0 then attest.equal(t[#t], _ as N) end end
    local function table_values(t: List<|{x = number}|>) if #t > 0 then attest.equal(t[#t].x, _ as number) end end
    local own = {}
    own[#own + 1] = "a"
    attest.equal(own[#own], "a")
    local function filled(n: number) local t = {} for i = 1, n do t[#t + 1] = "x" end attest.equal(t[#t], _ as nil | "x") if #t > 0 then attest.equal(t[#t], _ as "x") end end
    local function last(t: L) if t[#t] then attest.equal(t[#t], _ as string) end end
    local function no_last(t: L) if not t[#t] then return end attest.equal(t[#t], _ as string) end
    local function or_no_last(t: L, q: boolean) if q or not t[#t] then local x = 1 else attest.equal(t[#t], _ as string) end end
    local function last_nil(t: L) if t[#t] ~= nil then attest.equal(t[#t], _ as string) end if t[#t] == nil then return end attest.equal(t[#t], _ as string) end
    local function last_false(t: List<|boolean|>) if not t[#t] then attest.equal(t[#t], _ as nil | boolean) end end
    local function last_and(t: List<|{x = number}|>) return t[#t] and t[#t].x == 1 end
    local function other_last(t: L, o: L) if t[#o] then attest.equal(t[#t], _ as N) end end
    local function changed_in_loop(t: List<|{x = number}|>, f: function=(ref any)>(nil)) for i = #t, 1, -1 do if t[i].x == 1 then f(t) end end for i = #t, 1, -1 do if t[i].x == 2 then f(t[i]) end end end
]]
analyze[[
    -- the length of one of several lists is one number
    local type A = {[1 .. inf] = string | nil}
    local function one(u: A | {[1 .. inf] = number | nil})
        for i = #u, 1, -1 do attest.equal(u[i], _ as nil | number | string) end
    end
]]
