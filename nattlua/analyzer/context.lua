local class = require("nattlua.other.class")
local META = class.CreateTemplate("analyzer_context")
--[[#type META.@Name = "AnalyzerContext"]]
--[[#type META.@SelfArgument = {}]]
require("nattlua.other.context_mixin")(META)
local push, get, get_offset, pop = META:SetupContextValue("analyzer")

function META:GetCurrentAnalyzer()
	return get(self)
end

function META:PushCurrentAnalyzer(a--[[#: any]])
	push(self, a)
end

function META:PopCurrentAnalyzer()
	pop(self)
end

-- the values of the analyzer are made when it is made, they are here for what it is
return META.NewObject(
	{
		context_values = {},
		context_ref = {},
		context_value_analyzer = {}--[[# as List<|any|>]],
		context_value_analyzer_i = 0--[[# as number]],
	},
	true
)
