local error_handling = require("nattlua.analyzer.base.error_handling")

-- a global the typesystem declares is not one the code makes by assigning it
local function diagnostics(analyzer)
	local out = {}

	for _, d in ipairs(error_handling.GetDiagnostics(analyzer)) do
		table.insert(out, d.severity .. ": " .. d.msg)
	end

	return table.concat(out, "\n")
end

do
	local analyzer = analyze[[
        type _G.is_num = function=(number)>(boolean)
        function is_num(n: number) return n > 0 end
        is_num = function(n: number) return n < 0 end
        type _G.is_num = nil
    ]]
	equal(diagnostics(analyzer), "")
end

analyze(
	[[
        type _G.count = number
        count = "a"
        type _G.count = nil
    ]],
	"{mismatch}"
)

analyze(
	[[
        type _G.count = number
        count = 1
        count = "a"
        type _G.count = nil
    ]],
	"{mismatch}"
)

analyze(
	[[
        type _G.is_num = function=(number)>(boolean)
        function is_num(n: string) return true end
        type _G.is_num = nil
    ]],
	"{mismatch}"
)

-- one that is not declared is still reported
analyze([[
    undeclared_global = 1
]], nil, "undeclared_global")

-- what is assigned is checked against what the typesystem declares, also after a first value that does not match it
do
	local analyzer = analyze(
		[[
        type _G.count = number
        count = "a"
        count = "b"
        type _G.count = nil
    ]],
		"{mismatch}"
	)
	local _, mismatches = diagnostics(analyzer):gsub("error:", "")
	equal(mismatches, 2)
end

-- a global of the language is declared by it
analyze([[
    print = 1
]], "1 {mismatch}")
analyze([[
    string = nil
]], "nil {mismatch}")
