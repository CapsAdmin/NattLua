local setmetatable = _G.setmetatable
local ipairs = _G.ipairs
local class = {}

function class.CreateTemplate(type_name--[[#: ref string]])--[[#: ref Table]]
	local META = {}
	META.Type = type_name
	META.__index = META

	function META.GetSet(META--[[#: ref META]], name--[[#: ref string]], default--[[#: ref any]])
		META[name] = default--[[# as NonLiteral<|default|>]]
		--[[#type META.@SelfArgument[name] = NonLiteral<|default|>]]
		META["Set" .. name] = function(self--[[#: ref META.@SelfArgument]], val--[[#: NonLiteral<|default|>]])
			self[name] = val
			return self
		end
		-- what the field is where it is read, which a condition before it can have narrowed
		META["Get" .. name] = function(self--[[#: ref META.@SelfArgument]])
			return self[name]
		end
	end

	function META.IsSet(META--[[#: ref META]], name--[[#: ref string]], default--[[#: ref any]])
		META[name] = default--[[# as NonLiteral<|default|>]]
		--[[#type META.@SelfArgument[name] = NonLiteral<|default|>]]
		META["Set" .. name] = function(self--[[#: META.@SelfArgument]], val--[[#: NonLiteral<|default|>]])
			self[name] = val
			return self
		end
		META["Is" .. name] = function(self--[[#: META.@SelfArgument]])--[[#: NonLiteral<|default|>]]
			return self[name]
		end
	end

	local on_initialize = {}--[[# as List<|function=(ref AnyTable)>(nil)|>]]
	local unrolled_keys = nil--[[# as nil | List<|{[1] = string, [2] = Function}|>]]

	function META.NewObject(init--[[#: ref AnyTable]], unroll_functions--[[#: ref (boolean | nil)]])
		for i = 1, #on_initialize do
			on_initialize[i](init)
		end

		if unroll_functions then
			-- the methods are found faster on the object, to the types they are the ones of its metatable
			local obj = init--[[# as any]]

			if not unrolled_keys then
				unrolled_keys = {}

				for k, v in pairs(META) do
					if type(v) == "function" then
						obj[k] = v
						table.insert(unrolled_keys, {k, v})
					end
				end
			else
				for _, entry in ipairs(unrolled_keys) do
					obj[entry[1]] = entry[2]
				end
			end
		end

		local obj = setmetatable(init, META)
		return obj
	end

	function META.AddInitializer(_, func--[[#: ref function=(obj: ref AnyTable)>()]])
		table.insert(on_initialize, func)

		if false--[[# as true]] then
			--[[#local type res = {}]]
			--[[#func<|res|>]]

			for k, v in pairs(res) do
				--[[#type META.@SelfArgument[k] = v]]
			end
		end
	end

	return META
end

return class
