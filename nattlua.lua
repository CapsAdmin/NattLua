#!/usr/bin/env luajit
if jit and not (_G.BUNDLE--[[# as boolean | nil]]) then
	-- the definitions are found from where this file is, which is not where it is run from when it is run as
	-- luajit path/to/nattlua.lua
	local nattlua_path = assert(assert(debug.getinfo(1, "S")).source:match("^@(.+)$"))
	local dir = nattlua_path:match("(.*)/nattlua%.lua$")

	if dir and dir:sub(1, 1) ~= "/" and not dir:match("^%a:") then
		local current_path
		local ffi = require("ffi")

		if jit.os ~= "Windows" then
			ffi.cdef("char *getcwd(char *buf, size_t size);")
			local buf = ffi.new("uint8_t[256]")
			ffi.C.getcwd(buf, 256)
			current_path = ffi.string(buf)
		else
			ffi.cdef("unsigned long GetCurrentDirectoryA(unsigned long length, char *buffer);")
			local buf = ffi.new("uint8_t[256]")
			ffi.C.GetCurrentDirectoryA(256, buf)
			current_path = ffi.string(buf):gsub("\\", "/")
		end

		dir = current_path .. "/" .. dir
	end

	if dir then
		local root = dir .. "/"
		_G.ROOT_PATH = root

		if not package.searchpath("nattlua.cli.init", package.path) then
			package.path = package.path .. ";" .. root .. "?.lua;" .. root .. "?/init.lua"
		end
	end
end

require("nattlua.other.jit_options").SetOptimized()
_G.EARLY_STARTUP_TIME = os.clock()

if select(1, ...) == "profile" and select(2, ...) ~= "trace" then
	_G.REUSE_BASE_ENV = true
	local profiler = require("test.helpers.jit_profiler").New{id = select(2, ...)}
	profiler:StartSection("startup")
	_G.STARTUP_PROFILE = true
elseif select(1, ...) == "test" then
	_G.REUSE_BASE_ENV = true
	local profiler = require("test.helpers.jit_profiler").New()
	profiler:StartSection("startup")
	_G.STARTUP_PROFILE = true
end

require("nattlua.other.lua_compat")
local m = require("nattlua.init")
package.loaded.nattlua = m

if (_G.gmod--[[# as boolean | nil]]) then
	local pairs = pairs
	local getfenv = getfenv
	-- module is a function of lua 5.1 and the analyzer doesn't know it
	;(_G.module--[[# as function=(string)>(nil)]])("nattlua")
	local _G = getfenv(1)

	for k, v in pairs(m) do
		_G[k] = v
	end
end

local ARGS = _G.ARGS or {...}

if ARGS[1] and ARGS[1] ~= "nattlua" and ARGS[1] ~= "temp_build_output" then
	require("nattlua.cli.init").main(table.unpack(ARGS))
end

return m
