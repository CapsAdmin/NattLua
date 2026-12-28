local fs = require("nattlua.other.fs")
local root = os.tmpname()
os.remove(root)
root = root:gsub("\\", "/") .. "_nattlua_fs"
assert(fs.create_directory_recursive(root .. "/a/b/c"))
assert(fs.create_directory_recursive(root .. "/a/b/c/"))
assert(fs.is_directory(root .. "/a/b/c"))
assert(not fs.is_file(root .. "/a/b/c"))
local content = "line\r\n\0" .. ("x"):rep(100000)
assert(fs.write(root .. "/a/b/two.txt", content))
assert(fs.write(root .. "/a/one.txt", ""))
assert(fs.write(root .. "/a/z.txt", "z"))
equal(fs.read(root .. "/a/b/two.txt"), content)
equal(fs.read(root .. "/a/one.txt"), "")
local attributes = assert(fs.get_attributes(root .. "/a/b/two.txt"))
equal(attributes.type, "file")
equal(attributes.size, #content)
assert(math.abs(attributes.last_modified - os.time()) < 60)
equal(table.concat(assert(fs.get_files(root .. "/a")), " "), "b one.txt z.txt")

do -- the files of a directory come where its name is, with or without a slash after the root
	local expect = table.concat({root .. "/a/b/two.txt", root .. "/a/one.txt", root .. "/a/z.txt"}, "\n")
	equal(table.concat(assert(fs.get_files_recursive(root)), "\n"), expect)
	equal(table.concat(assert(fs.get_files_recursive(root .. "/")), "\n"), expect)
end

do
	local entered = {}
	local files = assert(
		fs.get_files_recursive(root, function(path)
			table.insert(entered, path)
			return path:sub(-2) ~= "/b"
		end)
	)
	equal(table.concat(files, "\n"), root .. "/a/one.txt\n" .. root .. "/a/z.txt")
	equal(table.concat(entered, "\n"), root .. "/a\n" .. root .. "/a/b")
end

if jit.os ~= "Windows" then -- a link to a directory is not walked into, which could go on forever
	-- true when luajit is built with the 5.2 compatibility
	local ok = os.execute("ln -s .. '" .. root .. "/a/b/up'")
	assert(ok == 0 or ok == true)
	assert(fs.is_directory(root .. "/a/b/up"))
	equal(#assert(fs.get_files_recursive(root)), 4)
	assert(fs.remove_file(root .. "/a/b/up"))
	assert(fs.is_file("/dev/null"))
end

for _, func in ipairs({
	fs.read,
	fs.get_attributes,
	fs.get_files,
	fs.get_files_recursive,
	fs.remove_file,
	fs.remove_directory,
}) do
	local ok, err = func(root .. "/missing")
	equal(ok, nil)
	equal(type(err), "string")
end

assert(not fs.read(root .. "/a"))
assert(not fs.write(root .. "/missing/x.txt", "x"))
assert(not fs.create_directory_recursive(root .. "/a/one.txt/d"))
assert(not fs.is_file(root .. "/missing") and not fs.is_directory(root .. "/missing"))
equal(fs.get_parent_directory("a/b/c.txt"), "a/b")
equal(fs.get_parent_directory("a/b/"), "a")
equal(fs.get_parent_directory("a\\b.txt"), "a")
equal(fs.get_parent_directory("c.txt"), ".")
equal(fs.get_parent_directory("/c.txt"), "/")
assert(fs.is_file(fs.get_current_directory() .. "/nattlua.lua"))

for _, path in ipairs({"/a/b/two.txt", "/a/one.txt", "/a/z.txt"}) do
	assert(fs.remove_file(root .. path))
end

for _, path in ipairs({"/a/b/c", "/a/b", "/a", ""}) do
	assert(fs.remove_directory(root .. path))
end

assert(not fs.is_directory(root))
