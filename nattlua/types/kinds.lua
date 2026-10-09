-- the kinds of types, for the places that know which one they have after checking .Type. This imports
-- all of them, so a file that is used by them can't import this
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]

--[[#local type { TTable } = require("nattlua.types.table")]]

--[[#local type { TUnion } = require("nattlua.types.union")]]

--[[#local type { TTuple } = require("nattlua.types.tuple")]]

--[[#local type { TFunction } = require("nattlua.types.function")]]

--[[#local type { TNumber } = require("nattlua.types.number")]]

--[[#local type { TString } = require("nattlua.types.string")]]

--[[#local type { TAny } = require("nattlua.types.any")]]

--[[#local type { TSymbol } = require("nattlua.types.symbol")]]

--[[#local type { TRange } = require("nattlua.types.range")]]

local kinds = {}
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
return kinds
