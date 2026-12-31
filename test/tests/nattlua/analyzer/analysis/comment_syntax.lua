test("operators, types of parameters and local types in --[[# ]] comments are analyzed as code", function()
	analyze[=[
        local a = --[[# 1 ^ ]] --[[# -1]] * 3 + 1 --[[# * 1]]
        local b = 1 ^ -1 * 3 + 1 * 1
        attest.equal(a, b)
    ]=]
	analyze([=[
        local function foo(
            a --[[#: string]], 
            b --[[#: number]], 
            c --[[#: string]]) 
        end
        attest.equal<|argument_type<|foo, 1|>[1], string|>
        attest.equal<|argument_type<|foo, 2|>[1], number|>
        attest.equal<|argument_type<|foo, 3|>[1], string|>
    ]=])
	analyze[=[
        --[[# local type a = 1 ]]
        attest.equal(a, 1)
    ]=]
end)
