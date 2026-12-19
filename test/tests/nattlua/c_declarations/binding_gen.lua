local build_lua = require("nattlua.definitions.lua.ffi.binding_gen")
local ffi = require("ffi")
local code = build_lua([[
	typedef unsigned int Flags;
	typedef struct Grid {
		unsigned char cells[2][3];
		float matrix[3][4];
	} Grid;
	typedef int Row[2][5];
	typedef struct Instance {
		unsigned int index : 24;
		unsigned int mask : 8;
		Flags flags : 8;
		unsigned int : 0;
		unsigned int last;
	} Instance;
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
-- bitfields keep their widths, so the struct has the layout of the header
assert(ffi.sizeof(mod.Instance) == 12, ffi.sizeof(mod.Instance))
assert(ffi.offsetof(mod.Instance, "last") == 8)
local instance = mod.Instance()
instance.mask = 0x1ff
assert(instance.mask == 0xff)
