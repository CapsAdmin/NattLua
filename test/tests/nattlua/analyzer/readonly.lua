-- a readonly field is not widened by a call, nothing can write to it after the table is made
analyze[[
    local type Obj = {readonly Type = string, value = number}
    local function f(o: Obj) end

    local a = {Type = "a", value = 1}
    f(a)
    attest.equal(a.Type, "a")
    attest.equal(a.value, _ as number)
]]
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
