local dir = "test/tests/nattlua/analyzer/file_importing/require_cache/"

test("a function that a required file returns is called with the arguments that it is given", function()
	analyze[[
		attest.equal(require("test.tests.nattlua.analyzer.file_importing.expect_5")(5, nil, nil, nil), 1337)
	]]
end)

test("require of a file whose modules change the tables of each other gives the exact number it returns", function()
	analyze[[
		attest.equal(require("test.tests.nattlua.analyzer.file_importing.complex.adapter"), 14)
	]]
end)

test("require of table.new gives a function that takes two numbers and returns a table with number keys", function()
	analyze[[
		attest.equal(require("table.new"), _ as function=(number, number)>({[number] = any}))
	]]
end)

test("a required file that returns nothing gives true, also in package.loaded and when it is required again", function()
	analyze[[
		local a = require("test.tests.nattlua.analyzer.file_importing.require_cache.returns_nil")
		local b = require("test.tests.nattlua.analyzer.file_importing.require_cache.returns_nil")
		attest.equal(a, true)
		attest.equal(b, true)
		attest.equal(package.loaded["test.tests.nattlua.analyzer.file_importing.require_cache.returns_nil"], true)
	]]
end)

test("a required file that returns false gives false, also in package.loaded and when it is required again", function()
	analyze[[
		local a = require("test.tests.nattlua.analyzer.file_importing.require_cache.returns_false")
		local b = require("test.tests.nattlua.analyzer.file_importing.require_cache.returns_false")
		attest.equal(a, false)
		attest.equal(b, false)
		attest.equal(package.loaded["test.tests.nattlua.analyzer.file_importing.require_cache.returns_false"], false)
	]]
end)

test("require of the name of a standard library gives the global table of it", function()
	analyze[[
		attest.equal(require("string"), string)
		attest.equal(require("io"), io)
	]]
end)

-- TODO: looks off, in LuaJIT there is no module lol, as it is only a type, so this require throws
test("require of the name of a global type gives that type", function()
	analyze[[
		type lol = {}
		attest.equal(require("lol"), lol)
		type lol = nil
	]]
end)

--[=[
    analyze[[
        require("test.tests.nattlua.analyzer.file_importing.env_leak.main")
    ]]
]=]
-- TODO: looks off, the test that is commented out above it, for locals that leak into a required file, has no reason to be disabled
test("a file that is required twice gives the same table", function()
	analyze[[
		loadfile("test/tests/nattlua/analyzer/file_importing/require_cache/main.nlua")()
	]]
end)

test("two module names that are found in the same file are two modules with a table each", function()
	local path_util = require("nattlua.other.path")
	local old_resolve_require = path_util.ResolveRequire
	path_util.ResolveRequire = function(str)
		if str == "alias.one" or str == "alias.two" then
			return "test/tests/nattlua/analyzer/file_importing/require_cache/alias_shared.lua"
		end

		return old_resolve_require(str)
	end
	local ok, err = pcall(function()
		analyze[[
            local a = require("alias.one")
            local b = require("alias.two")
            a.foo = 1
            b.foo = 2
            attest.equal(a.foo, 1)
            attest.equal(b.foo, 2)
            attest.equal(package.loaded["alias.one"].foo, 1)
            attest.equal(package.loaded["alias.two"].foo, 2)
        ]]
	end)
	path_util.ResolveRequire = old_resolve_require
	assert(ok, err)
end)

-- a file that is both required and imported is one module, the type that is imported has the
-- fields that the code which required it added to it
test("a file that is required and then imported as a type is one module", function()
	analyze(
		[[
	    local a = require("]] .. dir .. [[shared_module")
	    local type b = import("~/]] .. dir .. [[shared_module.lua")
	    §assert(env.runtime.a == env.typesystem.b)
	]]
	)
end)

test("a file that is imported as a type and then required is one module", function()
	analyze(
		[[
	    local type b = import("~/]] .. dir .. [[shared_module.lua")
	    local a = require("]] .. dir .. [[shared_module")
	    §assert(env.runtime.a == env.typesystem.b)
	]]
	)
end)
