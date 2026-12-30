-- the kinds of types. A value of some kind is a TypeObject, and which kind it is is told by its .Type.
-- This imports all of them, so a file that is used by them can't import this, it uses type_object.lua
--[[#local type { TypeObject } = import("~/nattlua/types/type_object.lua")]]

--[[#local type DeclaredTable = import("~/nattlua/types/type_object.lua").TTable]]

--[[#local type DeclaredUnion = import("~/nattlua/types/type_object.lua").TUnion]]

--[[#local type { TTable } = require("nattlua.types.table")]]

--[[#local type { TUnion } = require("nattlua.types.union")]]

--[[#local type { TTuple } = require("nattlua.types.tuple")]]

--[[#local type { TFunction } = require("nattlua.types.function")]]

--[[#local type { TNumber } = require("nattlua.types.number")]]

--[[#local type { TString } = require("nattlua.types.string")]]

--[[#local type { TAny } = require("nattlua.types.any")]]

--[[#local type { TSymbol } = require("nattlua.types.symbol")]]

--[[#local type { TRange } = require("nattlua.types.range")]]

--[[#local type { TDeferred } = require("nattlua.types.deferred")]]

--[[#local type { TInteger } = require("nattlua.types.integer")]]

local kinds = {}
--[[#type TypeObject = TTable | TUnion | TTuple | TFunction | TNumber | TString | TAny | TSymbol | TRange | TDeferred | TInteger]]
--[[#type DeclaredTable = TTable]]
--[[#type DeclaredUnion = TUnion]]
--[[#type kinds.TypeObject = TypeObject]]
--[[#type kinds.TTable = TTable]]
--[[#type kinds.TUnion = TUnion]]
--[[#type kinds.TTuple = TTuple]]
--[[#type kinds.TFunction = TFunction]]
--[[#type kinds.TNumber = TNumber]]
--[[#type kinds.TString = TString]]
--[[#type kinds.TAny = TAny]]
--[[#type kinds.TSymbol = TSymbol]]
--[[#type kinds.TRange = TRange]]
--[[#type kinds.TDeferred = TDeferred]]
--[[#type kinds.TInteger = TInteger]]
return kinds
