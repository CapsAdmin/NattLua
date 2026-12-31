--[[#local type { Analyzer } = import("~/nattlua/analyzer/forward.lua")]]

local class = require("nattlua.other.class")
local META = class.CreateTemplate("analyzer_context")
--[[#type META.@Name = "AnalyzerContext"]]
--[[#type META.@SelfArgument = {}]]
require("nattlua.other.context_mixin")(META)
local push, get, get_offset, pop = META:SetupContextValue("analyzer")

function META:GetCurrentAnalyzer()--[[#: Analyzer | nil]]
	return get(self)
end

function META:PushCurrentAnalyzer(a--[[#: Analyzer]])
	push(self, a)
end

function META:PopCurrentAnalyzer()
	pop(self)
end

function META:GetAnalyzerDepth()--[[#: number]]
	return self.context_value_analyzer_i
end

-- an analysis that is stopped by an error does not pop what it pushed, which would keep all of it alive
function META:PopToAnalyzerDepth(depth--[[#: number]])
	while self.context_value_analyzer_i > depth do
		pop(self)
	end
end

-- the analyzers that are at work, for something else to be analyzed while they wait
function META:TakeAnalyzers()--[[#: List<|Analyzer|>]]
	local analyzers = {}--[[# as List<|Analyzer|>]]

	for i = 1, self.context_value_analyzer_i do
		analyzers[i] = self.context_value_analyzer[i]
	end

	self:PopToAnalyzerDepth(0)
	return analyzers
end

function META:GiveAnalyzers(analyzers--[[#: List<|Analyzer|>]])
	for _, analyzer in ipairs(analyzers) do
		push(self, analyzer)
	end
end

-- the values of the analyzer are made when it is made, they are here for what it is
return META.NewObject(
	{
		context_ref = {},
		context_value_analyzer = {}--[[# as List<|Analyzer|>]],
		context_value_analyzer_i = 0--[[# as number]],
	},
	true
)
