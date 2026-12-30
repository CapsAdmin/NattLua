analyze(
	[[
    local function func(): number, number
        if math.random() > 0.5 then
            return 1, "" -- HERE
        end
    
        return 1,2
    end
]],
	"return 1, \"\" %-%- HERE"
)
analyze(
	[[
    local function func(): number, number
        if math.random() > 0.5 then
            return 1, 2
        end
    
        return 3 -- HERE
    end
]],
	"{because} index 2 {does_not_exist}"
)
analyze(
	[[
    local function func(): number, number
        return 1
    end
]],
	"index 2 {does_not_exist}"
)
analyze(
	[[
    local function func(): number, number
        if Any() then
            return 1, 2
        end

        return 3
    end
]],
	"index 2 {does_not_exist}"
)
analyze[[
    local maybe: boolean

    local function ReadLiteralString(multiline_comment : boolean): (true,) | (false, string)
        if maybe then
            if multiline_comment then return false, "multiline comment not allowed" end
            return false, "a string"
        end
    
        if maybe then
            return true
        end
    
        return false, "another string"
    end
]]

-- a return type that is a union of a value and a tuple
analyze[[
    local function func(x: number): true | (nil, string, number)
        if x == 0 then return true end

        return nil, "error", 1
    end

    local ok, err, num = func(1)
    attest.equal(ok, _ as true | nil)
]]
analyze(
	[[
    local function func(x: number): true | (nil, string, number)
        return nil, 1, 1 -- HERE
    end
]],
	"HERE"
)
-- a value that can be nil is checked for what else it can be
analyze(
	[[
    local function f(x: string | nil): number | nil
        return x
    end
]],
	"string.-does not match.-number"
)
analyze(
	[[
    local type A = {type = "a"}
    local type B = {type = "b"}

    local function f(x: A | nil): B | nil
        return x
    end
]],
	"does not match"
)
analyze[[
    local function same(x: string | nil): string | nil
        return x
    end

    local declared: function=(number | nil)>(nil)
    attest.expect_diagnostic("error", "argument #1.-does not match")
    declared(_ as string | nil)
    declared(_ as number | nil)
    declared()
]]
-- return types in parentheses are checked like the ones without
for _, return_type in ipairs({"number, string", "(number, string)"}) do
	analyze(
		"local function f(): " .. return_type .. " return 1 end",
		"return #2.-nil does not match string"
	)
	analyze(
		"local function f(): " .. return_type .. " end",
		"return #1.-nil does not match number"
	)
	analyze("local function f(): " .. return_type .. " return 1, 'x' end f()")
end

analyze(
	"local function f(): number, (string, boolean) return 1, 'x' end",
	"return #3.-nil does not match"
)
analyze[[
    local function a(): (number, string | nil) return 1, nil end
    local function b(): (number, ...string) return 1 end
    local function c(): (number, any) return 1 end
    local function d(): number, (string, boolean) return 1, "x", true end
]]
-- and so are the function types that have them
for _, signature in ipairs({"number, string", "(number, string)"}) do
	analyze(
		"local f: function=()>(" .. signature .. ") = function(): number return 1 end",
		"does not match"
	)
	analyze(
		"local f: function=(" .. signature .. ")>() = function(x: number, y: boolean) end",
		"does not match"
	)
	analyze("local f: function=()>(" .. signature .. ") = function(): " .. signature .. " return 1, 'x' end")
	-- a function that takes less ignores the rest
	analyze("local f: function=(" .. signature .. ")>() = function(x: number) end")
end

analyze(
	"local f: function=()>(number) = function(): (number, string) return 1, 'x' end",
	"does not match"
)
analyze(
	[[
    local function f<|a: any, b: any|>: ((number, number), (number, string))
        return a, b
    end

    local type a, b = f<|("x", 2), (1, "y")|>
]],
	"return #1: %(\"x\", 2%) does not match %(number, number%)"
)

-- an if in a branch that might not be run, whose branches all return, only ends that branch
for _, body in ipairs({
	"if a then if b then return 1 else return 2 end end",
	"if a then do if b then return 1 else return 2 end end end",
	"if a then if b then return 1 else error('x') end end",
	"if a then if b then return 1 elseif c then return 2 else return 3 end end",
	"if a then if b then return 1 else if c then return 2 else return 3 end end end",
	"for i = 1, 10 do if a then if b then return 1 else return 2 end end end",
}) do
	analyze(
		"local function f(a: boolean, b: boolean, c: boolean): number " .. body .. " return nil + 1 end",
		"nil %+ 1 is not a valid binary operation"
	)
end

-- when every way through the if returns, what is after it is not run
for _, body in ipairs({
	"if a then return 1 else if b then return 2 else return 3 end end",
	"if a then if b then return 1 else return 2 end else return 3 end",
	"if a then if b then return 1 else return 2 end else if c then return 3 else return 4 end end",
	"if a then do if b then return 1 else return 2 end end else return 3 end",
}) do
	analyze(
		"local function f(a: boolean, b: boolean, c: boolean): number " .. body .. " return nil + 1 end"
	)
end
