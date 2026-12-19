local build_lua = require("nattlua.definitions.lua.ffi.binding_gen")
local ffi = require("ffi")
local code = build_lua([[
	typedef struct Grid {
		unsigned char cells[2][3];
		float matrix[3][4];
	} Grid;
	typedef int Row[2][5];
]])
_G.N = ffi.new
local mod = assert(loadstring(code))()
_G.N = nil
-- arrays keep the order of their dimensions: cells[2][3] is 2 rows of 3
local grid = mod.Grid()
assert(ffi.sizeof(grid.cells) == 6)
assert(ffi.sizeof(grid.cells[0]) == 3)
assert(ffi.sizeof(grid.matrix[0]) == 16)
assert(ffi.sizeof(mod.Row) == 40)
assert(ffi.sizeof(ffi.new(mod.Row)[0]) == 20)
