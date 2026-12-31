-- a project that is analyzed from its entry points in the background, by a server that answers meanwhile
local LSP = require("test.helpers.lsp_process")
local A = require("test.helpers.lsp_assert")
local CONFIG = [[
local config = {}
config["get-compiler-config"] = function()
	return {lsp = {project = {"./main.nlua"}}}
end
return config
]]
local LIB = "local lib = {}\nfunction lib.double(n: number): number\n\treturn n * 2\nend\nreturn lib\n"
local MAIN = "local lib = import(\"./lib.nlua\")\nlocal r: number = lib.double(1)\nreturn r\n"

test("a server analyzes the project when there is nothing else to do, and then what is edited", function()
	local client = LSP.New():Start()
	local ok, err = xpcall(function()
		client.workspace:Write("nlconfig.lua", CONFIG)
		-- enough for the analysis of it to go on for a while
		local body = {}

		for i = 1, 6000 do
			body[i] = "local function f" .. i .. "(a: number): number local b = a + " .. i .. " if b > 2 then return b end return a end"

			if i % 150 == 0 then body[i] = "do " .. body[i] .. " end" end
		end

		for i = 1, #body do
			body[i] = "do " .. body[i] .. " end"
		end

		client.workspace:Write("big.nlua", table.concat(body, "\n") .. "\nreturn 1\n")
		client.workspace:Write("lib.nlua", LIB)
		client.workspace:Write("main.nlua", "import(\"./big.nlua\")\n" .. MAIN)
		client:Initialize{trace = "messages"}
		client:WaitForNotification("$/logTrace", nil, 0.2)
		local lib = client:Open("lib.nlua", LIB, {write = false})
		client:Show(lib)
		local asked = 0

		local function is_ready()
			for _, message in ipairs(client:Notifications("$/logTrace", 0)) do
				if message.params.message:find("the project is ready", 1, true) then return true end

				assert(not message.params.message:find("the project is failed", 1, true), message.params.message)
			end

			return false
		end

		for _ = 1, 400 do
			local hover, err = client:Request(
				"textDocument/hover",
				{textDocument = {uri = lib.uri}, position = A.PositionOf(LIB, "lib.|double")},
				5
			)
			assert(hover, "nothing is answered while the project is analyzed")

			if is_ready() then break end

			asked = asked + 1
			client:Wait(0.05)
		end

		assert(is_ready(), "the project was not analyzed")
		assert(asked > 0, "the project was analyzed before anything was answered")
		client:Change(lib, (LIB:gsub("return n %* 2", "return \"a\"")))
		local diagnostics = client:WaitForDiagnostics(lib, function(diagnostics)
			return diagnostics[1] ~= nil
		end, 5)
		assert(diagnostics, "the edit was not analyzed")
		local main_uri = client.workspace:Uri("main.nlua")

		-- main is not open
		local function main_has_error(yes)
			return client:WaitForNotification("textDocument/publishDiagnostics", function(params)
				return params.uri == main_uri and (params.diagnostics[1] ~= nil) == yes
			end, 10)
		end

		client:Change(lib, (LIB:gsub("%): number", "): string"):gsub("return n %* 2", "return \"a\"")))
		assert(main_has_error(true), "the error that the edit makes in another file is not told")
		client:Change(lib, LIB)
		assert(main_has_error(false), "the error in another file is not taken back")
		assert(client:Stop() == 0)
	end, debug.traceback)

	if not ok then
		client:Kill()
		error(err, 0)
	end
end)
