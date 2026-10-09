-- the analyzer handles values of every kind of type, one of the classes in this directory, and
-- what is known of them is what they have in common. A place that needs more than that checks .Type
-- and says which one it is with a cast
--[[#local type { TTable } = require("nattlua.types.table")]]

--[[#local type { TUnion } = require("nattlua.types.union")]]

--[[#local type { TTuple } = require("nattlua.types.tuple")]]

--[[#local type { TFunction } = require("nattlua.types.function")]]

--[[#local type { TNumber } = require("nattlua.types.number")]]

--[[#local type { TString } = require("nattlua.types.string")]]

--[[#local type { TAny } = require("nattlua.types.any")]]

--[[#local type { TSymbol } = require("nattlua.types.symbol")]]

--[[#local type { TRange } = require("nattlua.types.range")]]

local META = require("nattlua.types.base")()
--[[#type META.TypeObject = META.TBaseType]]
--[[#type META.TTable = TTable]]
--[[#type META.TUnion = TUnion]]
--[[#type META.TTuple = TTuple]]
--[[#type META.TFunction = TFunction]]
--[[#type META.TNumber = TNumber]]
--[[#type META.TString = TString]]
--[[#type META.TAny = TAny]]
--[[#type META.TSymbol = TSymbol]]
--[[#type META.TRange = TRange]]
return META
