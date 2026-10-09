local META = require("nattlua.types.base")()
-- The analyzer handles values of every kind of type (one of the classes in this directory) and which
-- one it is says its .Type, so what it does depends on that and what is known statically is only
-- what the kinds have in common. TypeObject is what code that is written that way takes and gives,
-- and a place that knows which kind it has after checking .Type says so with a cast to one of the
-- kinds in kinds.lua
--[[#type META.TypeObject = META.TBaseType]]
return META
