local META = require("nattlua.types.base")()
-- The analyzer handles values of every kind of type (one of the classes in this directory) and which
-- one it is says its .Type, so what it does depends on that, and the code that is written that way
-- takes and gives TypeObject. It is any because what is known statically is only what the kinds have
-- in common, and the code is about the difference between them. The kinds are in kinds.lua
--[[#type META.TypeObject = any]]
return META
