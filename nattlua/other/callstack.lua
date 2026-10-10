--ANALYZE
local callstack = {}
local debug = _G.debug
local ok, prof = pcall(require, "jit.profile")
local NATTLUA_MARKDOWN_OUTPUT = _G.NATTLUA_MARKDOWN_OUTPUT--[[# as boolean | nil]]

if ok--[[# as boolean]] then
	function callstack.traceback(msg--[[#: string | nil]], level--[[#: 1 .. inf | nil]])
		level = level or 1
		msg = msg or "stack traceback:\n"
		local str = prof.dumpstack("pl\n", 50)
		local count = 0
		local pos = 1

		for _ = 1, level + 1 do
			local _, stop = str:find("\n", pos, true)

			if not stop then
				pos = #str + 1

				break
			end

			pos = stop + 1
		end

		local out = msg .. str:sub(pos)

		if NATTLUA_MARKDOWN_OUTPUT then
			out = out:gsub("([%w%._%-%/]+):(%d+)", function(path--[[#: string]], line--[[#: string]])
				if path:find("/") or path:find("%.lua") or path:find("%.nlua") then
					return "[" .. path .. ":" .. line .. "](" .. path .. "#L" .. line .. ")"
				end
			end)
		end

		return out
	end

	function callstack.get_line(level--[[#: number]])
		level = level + 2
		local str = prof.dumpstack("pl\n", level)--[[# as string]]
		local pos = 1

		for i = 1, level do
			local start, stop = str:find("\n", pos, true)

			if not start or not stop then break end

			if i == level then return str:sub(pos, start - 1) end

			pos = stop + 1
		end

		return nil
	end

	function callstack.get_path_line(level--[[#: number]])--[[#: string | nil, string | nil, string | nil]]
		local line = callstack.get_line(level + 1)

		if not line then return nil end

		local colon = line:find(":", nil, true)

		if not colon then return line end

		return line:sub(1, colon - 1), line:sub(colon + 1), line
	end
else
	function callstack.traceback()
		local out = debug.traceback()

		if NATTLUA_MARKDOWN_OUTPUT then
			out = out:gsub("([%w%._%-%/]+):(%d+)", function(path, line)
				if
					(
						path:find("/") or
						path:find("%.lua") or
						path:find("%.nlua")
					) and
					not path:find("%[")
				then
					return "[" .. path .. ":" .. line .. "](" .. path .. "#L" .. line .. ")"
				end
			end)
		end

		return out
	end

	function callstack.get_line(level--[[#: number]])
		local info = debug.getinfo((level + 1)--[[# as 0 .. inf]], "Sl")

		if not info then return nil end

		return string.format("%s:%d", info.source, info.currentline)
	end

	function callstack.get_path_line(level--[[#: number]])--[[#: string | nil, string | nil, string | nil]]
		local info = debug.getinfo((level + 1)--[[# as 0 .. inf]], "Sl")

		if not info then return nil end

		return info.source,
		tostring(info.currentline),
		info.source .. ":" .. tostring(info.currentline)
	end
end

local ok, util = pcall(require, "jit.util")

if ok--[[# as boolean]] then
	function callstack.get_func_path_line(func--[[#: AnyFunction]])--[[#: string | nil, number | nil]]
		local info = util.funcinfo(func)
		return info.source, info.linedefined
	end
else
	function callstack.get_func_path_line(func--[[#: AnyFunction]])--[[#: string | nil, number | nil]]
		local info = debug.getinfo(func, "Sl")

		if not info then return end

		return info.source, info.linedefined
	end
end

return callstack
