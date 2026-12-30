--ANALYZE
local table_new = require("nattlua.other.tablex").new
return function(META--[[#: ref any]])
	--[[#type META.@SelfArgument.context_ref = Map<|string, number|>]]

	META:AddInitializer(function(self--[[#: ref any]])
		self.context_ref = {}--[[# as META.@SelfArgument.context_ref]]
	end)

	do
		function META.SetupContextValue(META--[[#: ref any]], name--[[#: ref string]])
			local key = "context_value_" .. name
			local key_i = key .. "_i"
			--[[#type META.@SelfArgument[key] = List<|any|>]]
			--[[#type META.@SelfArgument[key_i] = number]]

			META:AddInitializer(function(self--[[#: ref any]])
				self[key] = table_new(100, 0)--[[# as META.@SelfArgument[key] ]]
				self[key_i] = 0--[[# as META.@SelfArgument[key_i] ]]
			end)

			local function push(self--[[#: ref any]], value--[[#: any]])--[[#: nil]]
				self[key_i] = self[key_i] + 1
				self[key][self[key_i]] = value
			end

			-- what is pushed is whatever the one that uses the stack wants, and nothing if nothing was
			local function get(self--[[#: ref any]])--[[#: any]]
				local val = self[key][self[key_i]]
				return val
			end

			local function get_offset(self--[[#: ref any]], offset--[[#: number | nil]])--[[#: any]]
				local val = self[key][self[key_i] - (offset or 1) + 1]
				return val
			end

			local function pop(self--[[#: ref any]])--[[#: nil]]
				self[key][self[key_i]] = nil
				self[key_i] = self[key_i] - 1
			end

			return push, get, get_offset, pop
		end
	end

	do
		function META:PushContextRef(key--[[#: string]])
			self.context_ref[key] = (self.context_ref[key] or 0) + 1
		end

		function META:GetContextRef(key--[[#: string]])
			return self.context_ref[key] and self.context_ref[key] ~= 0
		end

		function META:PopContextRef(key--[[#: string]])
			self.context_ref[key] = (self.context_ref[key] or 0) - 1
		end
	end
end
