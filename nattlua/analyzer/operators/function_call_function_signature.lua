--[[#local type { Reason } = import("~/nattlua/error_messages.lua")]]
--[[#local type { TFunction } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
--[[#local type { TTuple } = import("~/nattlua/types/kinds.lua")]]
local ipairs = ipairs
local Error = require("nattlua.analyzer.base.error_handling").Error
local GetArgumentNode = require("nattlua.analyzer.base.error_handling").GetArgumentNode
local Warning = require("nattlua.analyzer.base.error_handling").Warning
local error_messages = require("nattlua.error_messages")
local table_unpack = _G.table.unpack or _G.unpack
local values_of_return_type = require("nattlua.analyzer.operators.function_call_body").ValuesOfReturnType
return function(analyzer--[[#: Analyzer]], obj--[[#: TypeObject]], input--[[#: TTuple]])--[[#: (TTuple, nil) | (false, Reason)]]
	do
		local new_tup, errors = input:SubsetOrFallbackWithTuple((obj--[[# as TFunction]]):GetInputSignature())

		for _, error in ipairs(errors) do
			local reason, a, b, i = error[1], error[2], error[3], error[4]
			Error(analyzer, error_messages.argument(i, error_messages.because(error_messages.subset(a, b), reason)), GetArgumentNode(analyzer, i))
		end

		input = new_tup
	end

	for i, arg in ipairs(input:GetData()) do
		if arg.Type == "table" and arg:GetAnalyzerEnvironment() == "runtime" then
			if analyzer.config.external_mutation then
				Warning(analyzer, error_messages.argument_mutation(i, arg))
			end
		end
	end

	return values_of_return_type(obj--[[# as TFunction]], (obj--[[# as TFunction]]):GetOutputSignature())
end
