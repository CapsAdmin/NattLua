-- a type of any kind, and the ones that are a table or a union, declared before the kinds are, as they are made with them. kinds.lua
-- says what they are once it has all of them, and what was made with them is that from then on
local type_object = {}
--[[#local type TypeObject = deferred]]
--[[#local type TTable = deferred]]
--[[#local type TUnion = deferred]]
--[[#type type_object.TypeObject = TypeObject]]
--[[#type type_object.TTable = TTable]]
--[[#type type_object.TUnion = TUnion]]
-- the copies that were made of what is copied together, which refers to itself
--[[#type type_object.CopyMap = Map<|TypeObject, TypeObject|>]]
-- the integer types of C, by how wide they are
--[[#type type_object.CIntegerType = "int8" | "uint8" | "int16" | "uint16" | "int32" | "uint32" | "int64" | "uint64"]]
return type_object
