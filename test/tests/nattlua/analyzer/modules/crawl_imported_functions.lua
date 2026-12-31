local nl = require("nattlua")
local fs = require("nattlua.other.fs")

test("what is imported is analyzed as far as it is called, and all of it unless the config says otherwise", function()
	local path = os.tmpname() .. ".nlua"
	-- the function is not called from the file that imports it
	fs.write(path, "local lib = {}\nfunction lib.unused(n: number) local s: string = n end\nreturn lib\n")

	local function analyze(config)
		local compiler = nl.Compiler("local lib = import(\"" .. path .. "\")\n", "main", config)
		return compiler:Analyze()
	end

	-- what is imported is analyzed as far as it is called, and all of it unless the config says otherwise
	local ok, err = analyze({parser = {skip_import = false}})
	assert(not ok and err:find("does not match", 1, true), tostring(err))
	assert(analyze({parser = {skip_import = false}, analyzer = {crawl_imported_functions = false}}))
	os.remove(path)
end)
