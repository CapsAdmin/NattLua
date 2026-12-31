local stringx = require("nattlua.other.string")
local fs = require("nattlua.other.fs")
local string_gsub = _G.string.gsub
local ipairs = _G.ipairs
local package = _G.package
local table_concat = _G.table.concat
local path = {}

function path.RemoveProtocol(str--[[#: string]])
	return (string_gsub(str, "^.+://", ""))
end

function path.UrlSchemeToPath(url--[[#: string]], wdir--[[#: string]])
	url = path.RemoveProtocol(url)

	if url:sub(1, 1) ~= "/" then
		local start, stop = url:find(wdir, 1, true)

		if start == 1 and stop then url = url:sub(stop + 1, #url) end

		if url:sub(1, #wdir) ~= wdir then
			if wdir:sub(#wdir) ~= "/" then
				if url:sub(1, 1) ~= "/" then url = "/" .. url end
			end

			url = wdir .. url
		end
	end

	url = path.Normalize(url)
	return url
end

function path.PathToUrlScheme(path--[[#: string]])
	if path:sub(1, 1) == "@" then path = path:sub(2) end

	if path:sub(1, 7) ~= "file://" then path = "file://" .. path end

	return path
end

-- forward slashes, without "." and the directories a ".." goes back out of. A ".." at the start of a relative
-- path is kept, a trailing slash too
function path.Normalize(str--[[#: string]])
	str = stringx.replace(str, "\\", "/")
	local absolute = str:sub(1, 1) == "/"
	local new = {}

	for _, v in ipairs(stringx.split(str, "/")) do
		if v == ".." then
			if new[1] and new[#new] ~= ".." then
				new[#new] = nil
			elseif not absolute then
				new[#new + 1] = v
			end
		elseif v ~= "." and v ~= "" then
			new[#new + 1] = v
		end
	end

	local out = table_concat(new, "/")

	if absolute then out = "/" .. out end

	if out ~= "" and out ~= "/" and str:sub(-1) == "/" then out = out .. "/" end

	return out
end

function path.MakeAbsolute(str--[[#: string]])--[[#: string]]
	if str:sub(1, 1) ~= "/" then str = fs.get_current_directory() .. "/" .. str end

	return path.Normalize(str)
end

function path.Exists(path--[[#: string]])
	return fs.is_file(path)
end

local exists = path.Exists
local path_normalize = path.Normalize

local function directory_from_path(path--[[#: string]])
	for i = #path, 1, -1 do
		if path:sub(i, i) == "/" then return path:sub(1, i) end
	end

	return nil
end

function path.Resolve(
	path--[[#: string]],
	root_directory--[[#: string | nil]],
	working_directory--[[#: string | nil]],
	file_path--[[#: string | nil]]
)--[[#: string]]
	root_directory = root_directory or ""
	working_directory = working_directory or ""

	if exists(path) then return path end

	if path:sub(1, 1) == "/" then
		return path
	elseif path:sub(1, 1) == "~" then
		path = path:sub(2)

		if path:sub(1, 1) == "/" then path = path:sub(2) end

		return root_directory .. working_directory .. path
	else
		if root_directory ~= "" and path:sub(1, #root_directory) == root_directory then
			return path
		end

		if working_directory ~= "" and path:sub(1, #working_directory) == working_directory then
			return path
		end

		do
			local file_directory = file_path and directory_from_path(file_path)

			if file_directory and path:sub(1, #file_directory) == file_directory then
				return path
			end
		end

		if path:sub(1, 2) == "./" then path = path:sub(3) end

		do
			working_directory = file_path and directory_from_path(file_path) or working_directory

			-- the same file is one path however it is reached, like a/../b.lua and b.lua
			-- what is in the root is what is wanted when there is one, also when it is run where there is a file of the
			-- same name
			if exists(root_directory .. working_directory .. path) then
				return path_normalize(root_directory .. working_directory .. path)
			end

			if exists(working_directory .. path) then
				return path_normalize(working_directory .. path)
			end

			return root_directory .. path
		end
	end

	return path
end

function path.ResolveRequire(str--[[#: string]])
	local paths = package.path .. ";"
	paths = paths .. "./?/init.lua;"
	local require_path = stringx.replace(str, ".", "/")

	for _, package_path in ipairs(stringx.split(paths, ";")) do
		local lua_path = stringx.replace(package_path, "?", require_path)

		if exists(lua_path) then return lua_path end
	end

	return nil
end

function path.Join(...--[[#: ...string]])
	local segments = {...}
	local result = ""

	for i, segment in ipairs(segments) do
		if i > 1 and result:sub(-1) ~= "/" and segment:sub(1, 1) ~= "/" then
			result = result .. "/"
		end

		result = result .. segment
	end

	return path.Normalize(result)
end

function path.GetDirectory(path--[[#: string]])
	local last_slash = path:find("/[^/]*$")

	if last_slash then return path:sub(1, last_slash - 1) else return "" end
end

function path.GetFileName(path--[[#: string]], no_extension--[[#: boolean | nil]])
	local last_slash = path:find("/[^/]*$")

	if last_slash then path = path:sub(last_slash + 1) else path = path end

	if no_extension then
		local last_dot = path:find("%.[^%.]*$")

		if last_dot then return path:sub(1, last_dot - 1) else return path end
	end

	return path
end

return path
