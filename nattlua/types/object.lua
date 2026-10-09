local META = require("nattlua.types.base")()
-- The analyzer handles values of every kind of type (one of the classes in this directory) and which
-- one it is says its .Type, so what it does depends on that and what is known statically is only
-- what the kinds have in common. TypeObject is what code that is written that way takes and gives,
-- TBaseType is that common part for the places that stick to it, and kinds.lua has the kinds for the
-- places that know which one they have.
--[[#type META.TypeObject = any]]
--[[#type META.TBaseType = META.TBaseType]]
return META
