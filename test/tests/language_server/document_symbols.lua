_G.TEST = true
local EditorHelper = require("language_server.editor_helper")
-- the functions that are written as the field of a table are symbols, the method of a class and the function of a
-- module, with the whole of the name as the name of it. What is in a function is in the symbol of it
local helper = EditorHelper.New()
helper:Initialize()
local text = [[
local META = {}
META.__index = META
function META:Foo() local inner = 1 local function helper() end end
function META.Bar() end
function global_fn() end
function a.b.c:deep() end
]]
local path = "document_symbols.lua"
helper:OpenFile(path, text)
assert(helper:EnsureParsed(path))

local function describe(symbols, depth)
	local list = {}

	for _, symbol in ipairs(symbols) do
		local range = symbol.selectionRange
		local name = text:sub(1, 0)
		local line = text:match(("[^\n]*\n"):rep(range.start.line) .. "([^\n]*)")
		list[#list + 1] = string.rep(" ", depth) ..
			symbol.kind ..
			" " ..
			symbol.name ..
			" = " ..
			line:sub(range.start.character + 1, range["end"].character)

		for _, child in ipairs(describe(symbol.children, depth + 1)) do
			list[#list + 1] = child
		end
	end

	return list
end

equal(
	table.concat(
		{
			"Variable META = META",
			"Variable META.__index = META.__index",
			"Method META:Foo = META:Foo",
			" Variable inner = inner",
			" Function helper = helper",
			"Function META.Bar = META.Bar",
			"Function global_fn = global_fn",
			"Method a.b.c:deep = a.b.c:deep",
		},
		"\n"
	),
	table.concat(describe(helper:GetSymbolTree(path), 0), "\n")
)

-- the functions that a function gives to a table are what the file has, and the locals of it are not. A function that
-- is the field of a table is the function of that name
local wrapped = [[
return {
	Call = function(META)
		function META:Foo() local x = 1 end
		local function private() end
		local y = 2
		META.Value = 1
	end,
	Plain = function(a) local z = 1 return a end,
}
local M = function() function A.b() end end
run(function() function C.d() local inner = function() function E.f() end end end end)
]]
text = wrapped
helper:OpenFile("wrapped.lua", wrapped)
assert(helper:EnsureParsed("wrapped.lua"))
equal(
	table.concat(
		{
			"Method META:Foo = META:Foo",
			" Variable x = x",
			"Function Plain = Plain",
			" Variable z = z",
			"Variable M = M",
			" Function A.b = A.b",
			"Function C.d = C.d",
			" Variable inner = inner",
			"  Function E.f = E.f",
		},
		"\n"
	),
	table.concat(describe(helper:GetSymbolTree("wrapped.lua"), 0), "\n")
)
