local error_handling = require("nattlua.analyzer.base.error_handling")

test("require of a module that is not found is an error", function()
	_G.TEST_DISABLE_ERROR_PRINT = true
	local a = analyze([[require("adawdawddwaldwadwadawol")]])
	assert(error_handling.GetDiagnostics(a)[1].msg:find("not found"))
	_G.TEST_DISABLE_ERROR_PRINT = false
end)

test("rawset does not call __newindex, and rawget gives the literal that it set", function()
	analyze[[
		local meta = {}
		meta.__index = meta

		local called = false
		function meta:__newindex(key: string, val: any)
			called = true
		end

		local self = setmetatable({}, meta)
		rawset(self, "lol", "LOL")
		attest.equal(rawget(self, "lol"), "LOL")
		attest.equal(called, false)
	]]
end)

test("select with # gives how many values there are", function()
	analyze[[
		attest.equal(select("#", 1,2,3), 3)
	]]
end)

test("select gives the value at the index as the first one, also in parentheses", function()
	analyze[[
		local a = select(2, 1,2,3)
		attest.equal(a, 2)
		attest.equal((select(2, 1,2,3)), 2)
	]]
end)

test("code that is put together with table.insert and table.concat can be loaded and called", function()
	analyze[[
		local function build_numeric_for(tbl)
			local lua = {}
			table.insert(lua, "local sum = 0")
			table.insert(lua, "for i = " .. tbl.init .. ", " .. tbl.max .. " do")
			table.insert(lua, tbl.body)
			table.insert(lua, "end")
			table.insert(lua, "return sum")
			return load(table.concat(lua, "\n"), tbl.name)
		end

		local func = build_numeric_for({
			name = "myfunc",
			init = 1,
			max = 10,
			body = "sum = sum + i"
		})

		attest.equal(func(), 55)
	]]
end)

test("a syntax error in code that is put together and given to load is reported", function()
	analyze(
		[[
	    local function build_summary_function(tbl)
	        local lua = {}
	        table.insert(lua, "local sum = 0")
	        table.insert(lua, "for i = " .. tbl.init .. ", " .. tbl.max .. " do")
	        table.insert(lua, tbl.body)
	        table.insert(lua, "end")
	        table.insert(lua, "return sum")
	        return load(table.concat(lua, "\n"), tbl.name)
	    end

	    local func = build_summary_function({
	        name = "myfunc",
	        init = 1,
	        max = 10,
	        body = "sum = sum + i CHECKME"
	    })
	]],
		"CHECKME"
	)
end)

test("type of a cdata is cdata", function()
	analyze[[
		local x: cdata

		attest.equal(type(x), "cdata")
	]]
end)

test("load of a string that is not known gives a function or nil, and nil or a string", function()
	analyze[[
		local a, b = load("" as string)
		attest.equal(a, _ as nil | Function)
		attest.equal(b, _ as nil | string)
	]]
end)

test("assert of any or nil gives any", function()
	analyze[[
		local ok, err = _ as any | nil, _ as any | nil | string
		attest.equal(assert(ok, err), _ as any)
	]]
end)

test("read of a file takes the formats for a number with and without *, and another format is an error", function()
	analyze[[
			local f = assert(io.open("test", "r"))

		attest.equal(f:read("*no"), _ as nil | number)
		attest.equal(f:read("n"), _ as nil | number)
		attest.equal(f:read("number"), _ as nil | number)

		attest.expect_diagnostic("error", "NOPE{any}{mismatch}")
		f:read("NOPE")
	]]
end)

test("assert of a true value gives all of its arguments", function()
	analyze[[
		local a, b, c = assert(1, 2, 3)
		attest.equal(a, 1)
		attest.equal(b, 2)
		attest.equal(c, 3)
	]]
end)

test("assert of any boolean gives true and the other arguments", function()
	analyze[[
		local a, b, c = assert(_ as boolean, 2, 3)
		attest.equal(a, true)
		attest.equal(b, 2)
		attest.equal(c, 3)
	]]
end)

-- TODO: might be a duplicate of "assert of any boolean gives true and the other arguments"
test("assert of a boolean that is not known gives true and the arguments after it", function()
	analyze[[
		local a, b, c = assert(_ as boolean, 2, 3)
		attest.equal(a, true)
		attest.equal(b, 2)
		attest.equal(c, 3)
	]]
end)

-- digits in a base are a number that is never inf
test("tonumber with a base never gives inf, and without one gives any number", function()
	analyze[[
		local x = assert(tonumber(_ as string, 16))
		attest.equal(x, _ as -max .. max)
		local y = assert(tonumber(_ as string))
		attest.equal(y, _ as number)
	]]
end)

test("what io.popen gives can be nil, so reading from it without a check is an error, and gives a string or nil", function()
	analyze[[
		local x = io.popen("")
		attest.expect_diagnostic("error", "{cannot_index} nil with")
		local y = x:read("*all")
		attest.equal(y, _ as nil | string)
	]]
end)

test("the first parameter of a callback for jit.attach is one of the names of the trace events", function()
	analyze[[
		local jit = _G.jit as jit
		local f: jit_attach_trace = function(what, tr, func, pc, otr, oex)
			attest.equal(what, _ as "abort" | "flush" | "start" | "stop")
		end
		jit.attach(f, "trace")
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("jit.vmdef can be read after a condition that checks it", function()
	analyze[[
		if jit and jit.vmdef then
			local x = jit.vmdef
		end
	]]
end)

-- TODO: looks off, what select gives for a negative index is not checked
test("select accepts negative indices, and gives the count for # and the value at a positive index", function()
	analyze[[
		local a = select(-1, 1, 2)
		local function f(...)
			return select(-1, ...)
		end
		attest.equal(select("#", 1, 2), 2)
		attest.equal(select(2, "a", "b", "c"), "b")
	]]
end)

test("os.exit can be called without an exit code, and with a number or booleans", function()
	analyze[[
		if _ as boolean then os.exit() end
		if _ as boolean then os.exit(0) end
		if _ as boolean then os.exit(true, true) end
	]]
end)

test("jit.on, jit.off and jit.flush can be called without arguments to change the global state", function()
	analyze[[
		jit.on()
		jit.off()
		jit.flush()
		jit.off(true)
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("package.loadlib gives a function from a C library that can be called after a check", function()
	analyze[[
		local func, err, where = package.loadlib("lib.so", "luaopen_lib")

		if func then func() end

		package.loadlib("lib.so", "*")
	]]
end)

-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("gcinfo and newproxy can be called, newproxy with a boolean, another proxy or nothing", function()
	analyze[[
		local kb = gcinfo()
		local proxy = newproxy(true)
		local other = newproxy(proxy)
		local plain = newproxy()
	]]
end)

-- the types of the lua standard library should accept what lua accepts
test("debug.getinfo, debug.getlocal and debug.setlocal take a stack level that is 0", function()
	analyze[[
		-- level 0 is getinfo itself
		local info = debug.getinfo(0)
		local info2 = debug.getinfo(1, "S")
		local name = debug.getlocal(0, 1)
		debug.setlocal(0, 1, 1)
	]]
end)

-- TODO: looks off, what the read gives first (code) is not checked
test("a read of a file that fails gives a message and an error number, which are nil when it does not", function()
	analyze[[
		local fd = assert(io.open("x", "rb"))
		local code, err, errno = fd:read("*a")
		attest.equal(err, _ as string | nil)
		attest.equal(errno, _ as number | nil)
	]]
end)

-- TODO: looks off, what os.remove gives first (ok) and the code points of utf8.codes (c) are not checked
test("functions of io, os, debug, coroutine and utf8 take what lua takes and give the types that lua gives", function()
	analyze[[
		local function f(s: string, n: number, co: thread, fn: function=()>(), v: any)
			attest.equal(table.concat({1, 2, "x"}, ","), "1,2,x")
			attest.equal(io.type(v), _ as "file" | "closed file" | nil)
			local file, err = io.write("x")
			attest.equal(file, _ as File | nil)
			attest.equal(err, _ as string | nil)
			attest.equal(os.date(), _ as string)
			attest.equal(os.date("*t"), _ as OsDateTable)
			attest.equal(os.time({year = 2020, month = 1, day = 1}), _ as number)
			local ok, msg = os.remove("x")
			attest.equal(msg, _ as string | nil)
			attest.equal(debug.setupvalue(fn, 1, 1), _ as string | nil)
			attest.equal(debug.traceback(co, "x", 1), _ as string)
			attest.equal(debug.getinfo(co, 1, "n"), _ as DebugGetInfo | nil)
			local name = debug.getlocal(1, -1)
			attest.equal(name, _ as string | nil)
			attest.equal(coroutine.status(co), _ as "running" | "suspended" | "normal" | "dead")
			attest.equal(collectgarbage("count"), _ as number)
			attest.equal(collectgarbage("step"), _ as boolean)
			local cp = utf8.codepoint(s, 1, 3)
			attest.equal(cp, _ as number)
			local len, invalid = utf8.len(s)
			attest.equal(len, _ as number | nil)
			attest.equal(invalid, _ as number | nil)
			attest.equal(utf8.offset(s, 1), _ as number | nil)

			for p, c in utf8.codes(s) do
				attest.equal(p, _ as number)
			end
		end
	]]
end)

test("the message of io.open is nil when it gave a file, and can be returned as a string when it did not", function()
	analyze[[
		local function f(path: string): (true, nil) | (nil, string)
			local file, err = io.open(path, "wb")
			if not file then return nil, err end
			attest.equal(err, nil)
			file:write("x")
			file:close()
			return true
		end
		assert(f("x"))
	]]
end)
