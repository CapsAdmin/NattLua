-- the same function in all of the lua there is, the one that makes a function from the code of it
--[[#type Loadstring = function=(string, nil | string, nil | string, nil | {[string] = any})>(nil | function=(...: ...any)>(...any), nil | string)]]

-- which of these there are is only known when it runs
if _G.load--[[# as any]] then return _G.load--[[# as Loadstring]] end

if _G.loadstring--[[# as any]] then return _G.loadstring--[[# as Loadstring]] end

if _G.CompileString--[[# as any]] then
	local CompileString = _G.CompileString--[[# as any]]

	return function(
		str--[[#: string]],
		name--[[#: nil | string]],
		mode--[[#: nil | string]],
		env--[[#: nil | {[string] = any}]]
	)
		local var = CompileString(str, name or "loadstring", false)

		if type(var) == "string" then return nil, var, 2 end

		return setfenv(var, getfenv(1))
	end--[[# as Loadstring]]
end

error("there is no function that makes a function from code")
