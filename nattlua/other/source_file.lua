--[[#local type ParserConfig = import("~/nattlua/parser/config.nlua")]]

--[[#local type AnalyzerConfig = import("~/nattlua/analyzer/config.nlua")]]
local io = _G.io
local error = _G.error
local assert = _G.assert
local tostring = _G.tostring
local path_util = require("nattlua.other.path")
local source_file = {}

-- the reader is the parser or the analyzer that the config is of, which the functions of the config are given
function source_file.Read(
	reader--[[#: any]],
	config--[[#: ParserConfig | AnalyzerConfig]],
	path--[[#: string]]
)--[[#: string]]
	path = path_util.Resolve(path, config.root_directory, config.working_directory, config.file_path)

	if config.pre_read_file then
		local code = config.pre_read_file(reader, path)

		if code then return code end
	end

	local f = assert(io.open(path, "rb"))
	-- a directory can be opened and not read
	local code, err = f:read("*a")
	f:close()

	if not code then error(path .. ": " .. tostring(err), 0) end

	if config.on_read_file then config.on_read_file(reader, path, code) end

	return code
end

return source_file
