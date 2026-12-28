analyze[[
attest.expect_diagnostic<|"error", "{mismatch}"|>
attest.subset_of<|
	string | number | boolean | {[string] = CurrentType<|"union", 1|>},
	{
		foo = {1, 2, 3},
		bar = true,
		faz = {
			asdf = true,
			[2] = false,
			foo = {1, 2, 3},
			lol = {},
		},
	}
|>
attest.subset_of<|ffi.new<|"struct {int foo;}[1]"|>, ffi.new<|"struct {int foo;}*"|>|>
attest.expect_diagnostic<|"error", "{mismatch}"|>
attest.subset_of<|ffi.new<|"struct {int foo;}*"|>, ffi.new<|"struct {int foo;}[1]"|>|>
attest.expect_diagnostic<|"error", "{mismatch}"|>
attest.subset_of<|{foo = true, bar = false, faz = 1}, List<|any|>|>
attest.subset_of<|"4" | 1 | 2 | 3, number | string|>
attest.expect_diagnostic<|"error", "{mismatch}"|>
attest.subset_of<|{foo = number}, {foo = 1337}|>
attest.subset_of<|{type = "lol"}, {type = any, kind = any}|>
attest.subset_of<|{}, {}|>
attest.subset_of<|{}, {foo = nil}|>
attest.subset_of<|{}, {foo = any}|>
attest.subset_of<|{}, {foo = any | number}|>
attest.subset_of<|{}, {foo = nil | number}|>
-- TODO: this was expected to be an error ("has no key string"), but it is not. A table can have more keys than
-- the one it is a subset of ({foo = true, bar = true} is a subset of {foo = true}), is 777 one of them?
attest.subset_of<|{[777] = 777}, {[string] = any}|>
attest.subset_of<|{a = 2}, {["a" | "b" | "c"] = 1 | 2 | 3}|>
attest.subset_of<|{foo = 1337}, {foo = number}|>
attest.subset_of<|1 | 2 | 3, number|>
attest.subset_of<|1 | 2 | 3, 1 .. 5|>
attest.subset_of<|{foo = true}, {foo = true}|>
attest.subset_of<|{foo = true, bar = true}, {[any] = any}|>
attest.subset_of<|{[string] = any}, {[string] = number}|>
attest.subset_of<|{foo = true, bar = true}, {foo = true}|>
attest.expect_diagnostic<|"error", "{mismatch}"|>
attest.subset_of<|{foo = true}, {foo = true, faz = true}|>
attest.expect_diagnostic<|"error", "{mismatch}"|>
attest.subset_of<|{foo = true}, number | {foo = true, faz = true}|>
attest.expect_diagnostic<|"error", "{mismatch}"|>
attest.subset_of<|({foo = true}, 1), (number | {foo = true, faz = true}, number)|>

-- verify tuple optionality (untyped/any/nilable are optional)
attest.subset_of<|(1), (1, any)|>
attest.subset_of<|(1), (1, number | nil)|>
attest.subset_of<|(1), (1, 2 | 3 | nil)|>

-- TODO: verify it fails if it's NOT nilable. It does not, there is no error ("nil {mismatch} number" was
-- expected, which was never checked)
attest.subset_of<|(1), (1, number)|>
]]

-- every entry is of the type a key like number or string gives, not only the first that has such a key
analyze([[local x: List<|string | number|> = {"a", true}]], "{mismatch}")
analyze([[local x: List<|string | number|> = {true, "a"}]], "{mismatch}")
analyze([[local x: {[string] = number} = {a = 1, b = 2, c = "x"}]], "{mismatch}")
analyze([[local x: {["a" | "b"] = number} = {a = 1, b = "x"}]], "{mismatch}")
analyze([[table.concat({"a", {}, 1})]], "{mismatch}")
analyze[[
	local a: List<|string | number|> = {"a", 1, "b"}
	-- an entry that has a key of its own in the type is what that says
	local b: {[string] = number, name = string} = {x = 1, name = "a", y = 2}
	local c: {[number] = string, [string] = number} = {"a", "b", x = 1, y = 2}
	local d: List<|string|> = {"a", nil, "b"}
]]
