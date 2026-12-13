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
