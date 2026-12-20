local parameter_inference = require("nattlua.analyzer.parameter_inference")

-- what each untyped parameter is inferred as, by name, "?" when there is nothing
local function infer(code)
	local analyzer, root = analyze(code)
	local out = {}

	for _, inference in ipairs(parameter_inference.New(analyzer):InferFile(root)) do
		out[inference.name] = inference.type and parameter_inference.TypeToString(inference.type) or "?"
	end

	return out
end

test("a parameter is what the operators and functions it is used with take", function()
	local types = infer[[
		local function f(num, name, list, count)
			for i = 1, count do end
			return math.floor(num + 5), name:upper(), #list
		end
	]]
	equal(types.num, "number")
	equal(types.name, "string")
	equal(types.list, "string | {[any] = any}")
	equal(types.count, "number")
end)

test("the uses of a parameter in the body narrow each other", function()
	local types = infer[[
		local function f(t)
			for _, v in ipairs(t) do end
			return #t
		end
	]]
	equal(types.t, "{[number] = any}")
end)

test("a parameter that is given to an untyped parameter is what that one is inferred as", function()
	local types = infer[[
		local function inner(n)
			return n * 2
		end

		local function outer(x)
			return inner(x)
		end
	]]
	equal(types.n, "number")
	equal(types.x, "number")
end)

test("a parameter that is compared with nil or given a default is optional", function()
	local types = infer[[
		local function f(greeting, name)
			greeting = greeting or "hello"
			if name == nil then return end
			return greeting .. name
		end
	]]
	equal(types.greeting, "string | nil")
	equal(types.name, "string | number | nil")
end)

test("a parameter that is only indexed is a table with the keys", function()
	local types = infer[[
		local function area(shape)
			return shape.width * shape.height
		end
	]]
	equal(types.shape, "{height = any, width = any}")
end)

test("type() checks say which types a parameter can be", function()
	local types = infer[[
		local function f(x)
			if type(x) == "number" then
				return x + 1
			elseif type(x) == "string" then
				return x:upper()
			end
		end
	]]
	equal(types.x, "number | string")
end)

test("a parameter that is called is a function", function()
	local types = infer[[
		local function f(cb)
			cb()
		end
	]]
	equal(types.cb, "function=(...any)>(...any)")
end)

test("a local that is a parameter is used as the parameter", function()
	local types = infer[[
		local function f(v)
			local w = v
			return string.rep(w, 2)
		end
	]]
	equal(types.v, "string")
end)

test("where the body says nothing the calls say what the parameter is", function()
	local types = infer[[
		local function f(a, b)
			print(a, b)
		end

		f(1, "x")
		f(2, "y")
	]]
	equal(types.a, "number")
	equal(types.b, "string")
end)

test("a parameter that is returned as it is, typed, or a callback given a contract is not inferred", function()
	local types = infer[[
		local function id(x)
			return x
		end

		local function typed(a: number, _, self) end

		local function apply(f: function=(number)>(number))
			return f(1)
		end

		apply(function(given) return given end)
	]]
	equal(types.x, "?")
	equal(types.a, nil)
	equal(types._, nil)
	equal(types.self, nil)
	equal(types.given, nil)
end)

test("annotations are written after the parameters", function()
	local code = [[local function f(num, name) return num + #name:upper() end]]
	local analyzer, root = analyze(code)
	local inferences = parameter_inference.New(analyzer):InferFile(root)
	equal(
		parameter_inference.Annotate(code, inferences, true),
		[=[local function f(num--[[#: number]], name--[[#: string]]) return num + #name:upper() end]=]
	)
	equal(
		parameter_inference.Annotate(code, inferences, false),
		[[local function f(num: number, name: string) return num + #name:upper() end]]
	)
end)
