test("the arguments after the coroutine in the first resume are the parameters of its function", function()
	analyze[[
		local co = coroutine.create(function(a,b,c)
			attest.equal(a, 1)
			attest.equal(b, 2)
			attest.equal(c, 3)
		end)

		coroutine.resume(co,1,2,3)
	]]
end)

test("the arguments of a call of what coroutine.wrap gives are the parameters of its function", function()
	analyze[[
		local func = coroutine.wrap(function(a)
			attest.equal(a, 1)
		end)

		func(1)
	]]
end)

test("what can be any can be a coroutine, resuming it gives a boolean and any", function()
	analyze[[
		local co = _ as any | {}
		local ok, value = coroutine.resume(co)
		attest.equal(ok, _ as boolean)
		attest.equal(value, _ as any)
	]]
end)

test("resuming what is only declared as a thread gives a boolean and any", function()
	analyze[[
		local function f(co: thread)
			local ok, value = coroutine.resume(co)
			attest.equal(ok, _ as boolean)
			attest.equal(value, _ as any)
		end
	]]
end)

test("resuming a table that is not a thread is an error", function()
	analyze([[
		coroutine.resume({})
	]], "is not a thread")
end)

test("each resume or call of a wrap gives the next value that is yielded, and then what the function returns", function()
	analyze[[
		local function foo()
			coroutine.yield(10)
			coroutine.yield(20)
			return 30
		end

		local co = coroutine.create(foo)
		local ok, res = coroutine.resume(co)
		attest.equal(res, 10)
		local ok, res = coroutine.resume(co)
		attest.equal(res, 20)
		local ok, res = coroutine.resume(co)
		attest.equal(res, 30)

		local it = coroutine.wrap(foo)
		attest.equal(it(), 10)
		attest.equal(it(), 20)
		attest.equal(it(), 30)
	]]
end)
