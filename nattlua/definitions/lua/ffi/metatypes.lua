--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
-- the metatable of a struct (the T of its cdata) that ffi.metatype gave it. Every cdata of the struct and every pointer
-- to it has it, like in luajit. A struct that is declared again is another one, and has none. It is a module of its own
-- so that the language server can read it without what the c declarations need
local setmetatable = _G.setmetatable
local Number = require("nattlua.types.number").Number
local metatypes = {}
local map--[[#: Map<|TypeObject, TypeObject|>]] = setmetatable({}, {__mode = "k"})

function metatypes.Set(T--[[#: TypeObject]], meta--[[#: TypeObject]])
	map[T] = meta
end

-- the struct that a cdata of T is of (what a pointer points to) and its metatable, nil when it has none
function metatypes.Get(T--[[#: TypeObject]])--[[#: (TypeObject, TypeObject) | (nil, nil)]]
	local meta = map[T]

	if meta then return T, meta end

	if T.Type ~= "table" then return nil, nil end

	local element = T:Get(Number())

	if element and element.Type == "table" then
		meta = map[element]

		if meta then return element, meta end
	end

	return nil, nil
end

return metatypes
