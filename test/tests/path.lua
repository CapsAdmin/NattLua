local path_util = require("nattlua.other.path")
local path = "file:///home/foo/bar/lsp.lua"
local fs_path = path_util.UrlSchemeToPath(path)
equal(fs_path, "/home/foo/bar/lsp.lua")
local lsp_path = path_util.PathToUrlScheme(fs_path)
equal(lsp_path, path)
local path = "file:///home/foo/./bar/lsp.lua"
local fs_path = path_util.UrlSchemeToPath(path)
equal(fs_path, "/home/foo/bar/lsp.lua")
local path = "file:///home/foo/../bar/lsp.lua"
local fs_path = path_util.UrlSchemeToPath(path)
equal(fs_path, "/home/bar/lsp.lua")
local path = "file:///home/foo/bar/../../lsp.lua"
local fs_path = path_util.UrlSchemeToPath(path)
equal(fs_path, "/home/lsp.lua")
equal(path_util.Normalize("src/platforms/../walk.nlua"), "src/walk.nlua")
equal(path_util.Normalize("./src/./a//b.lua"), "src/a/b.lua")
equal(path_util.Normalize("../../nattlua/x.lua"), "../../nattlua/x.lua")
equal(path_util.Normalize("a/../../x.lua"), "../x.lua")
equal(path_util.Normalize("/a/../../x.lua"), "/x.lua")
equal(path_util.Normalize("a\\b\\"), "a/b/")

test("a file is the one in the root also when there is one of the same name where it is run", function()
	local root = assert(io.popen("pwd")):read("*l") .. "/"
	equal(
		path_util.Resolve("./cli/init.lua", root, "", "nattlua/base_environment.lua"),
		root .. "nattlua/cli/init.lua"
	)
	equal(
		path_util.Resolve("./cli/init.lua", nil, "", "nattlua/base_environment.lua"),
		"nattlua/cli/init.lua"
	)
end)
