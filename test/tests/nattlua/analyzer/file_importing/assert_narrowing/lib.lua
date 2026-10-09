local lib = {}

function lib.only(x--[[#: nil | string]])
	assert(x)
	return x:upper()
end

function lib.sometimes(condition--[[#: boolean]], x--[[#: nil | string]])
	if condition then
		assert(x)
		return x:upper()
	end

	return ""
end

return lib
