--[[#local type { TypeObject, TTable } = import("~/nattlua/types/type_object.lua")]]
-- the metatable of a struct (the T of its cdata) that ffi.metatype gave it. Every cdata of the struct and every pointer
-- to it has it, like in luajit. A struct that is declared again is another one, and has none. It is a module of its own
-- so that the language server can read it without what the c declarations need
local setmetatable = _G.setmetatable
local ipairs = _G.ipairs
local metatypes = {}
local map--[[#: Map<|TypeObject, TypeObject|>]] = setmetatable({}, {__mode = "k"})

function metatypes.Set(T--[[#: TypeObject]], meta--[[#: TypeObject]])
	map[T] = meta
end

-- the struct that a pointer (the T of its cdata) points to. An array has a key for the entries it has and is not one
function metatypes.GetPointedTo(T--[[#: TTable]])--[[#: TTable | nil]]
	for _, keyval in ipairs(T:GetData()) do
		if keyval.key.Type == "number" and not keyval.key:IsLiteral() then
			return keyval.val.Type == "table" and keyval.val or nil
		end
	end

	return nil
end

-- the struct that a cdata of T is of (what a pointer points to) and its metatable, nil when it has none
function metatypes.Get(T--[[#: TypeObject]])--[[#: (TypeObject, TypeObject) | (nil, nil)]]
	local meta = map[T]

	if meta then return T, meta end

	if T.Type ~= "table" then return nil, nil end

	local element = metatypes.GetPointedTo(T)

	if element then
		meta = map[element]

		if meta then return element, meta end
	end

	return nil, nil
end

return metatypes
