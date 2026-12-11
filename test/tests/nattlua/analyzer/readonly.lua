analyze(
	[[
    local type Obj = {readonly Type = string}

    local function f(o: Obj)
        o.Type = "b"
    end
]],
	"cannot write to the readonly field"
)
-- readonly is only a marker in front of a field name
analyze[[
    local type T = {readonly = number}
    attest.equal<|T.readonly, number|>
]]
