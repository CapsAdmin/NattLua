--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]

--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]

local ipairs = ipairs
local Union = require("nattlua.types.union").Union
local type_values = {}

-- a value of a type, and not the type itself, which what is written to the value would change
-- what is read of a field declared as a type is a value of it: a type that is declared before what it is (local type
-- T = deferred) is what it is, and a class type is a value of the class, not the type others are of too
function type_values.ValueOfDeclaredType(self--[[#: Analyzer]], val--[[#: TypeObject]])--[[#: TypeObject]]
	local from_deferred = false

	if val.Type == "deferred" then
		if not val:IsResolved() then return val end

		val = val:Unwrap()
		from_deferred = true
	end

	if val.Type == "table" then
		return val:IsClassType() and val:NewInstance() or val
	end

	if val.Type ~= "union" then return val end

	local members = val:GetResolvedData()
	local has_class = false

	for _, member in ipairs(members) do
		if member.Type == "table" and member:IsClassType() then
			has_class = true

			break
		end
	end

	if not has_class then return from_deferred and val:Copy() or val end

	local union = Union()

	for _, member in ipairs(members) do
		union:AddType(
			member.Type == "table" and
				member:IsClassType() and
				member:NewInstance() or
				member
		)
	end

	return union
end

function type_values.NewValueOfType(self--[[#: Analyzer]], obj--[[#: TypeObject]])--[[#: TypeObject]]
	if obj.Type == "deferred" and obj:IsResolved() then obj = obj:Unwrap() end

	if obj.Type == "table" then return obj:NewInstance() end

	if obj.Type == "union" then
		local members = obj:GetResolvedData()
		local has_table = false

		for _, member in ipairs(members) do
			if member.Type == "table" then
				has_table = true

				break
			end
		end

		if has_table then
			local union = Union()

			for _, member in ipairs(members) do
				union:AddType(member.Type == "table" and member:NewInstance() or member)
			end

			return union
		end
	end

	return obj
end

return type_values
