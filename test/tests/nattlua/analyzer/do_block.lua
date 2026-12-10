-- a do block always runs, a value set in it is set in the branch of the if that it is in
analyze[[
    local t = {}

    if _ as boolean then
        t.f = 1
    else
        do
            t.f = 2
        end
    end

    attest.equal(t.f, _ as 1 | 2)
]]
analyze[[
    local x

    if _ as boolean then
        x = 1
    else
        do
            x = 2
        end
    end

    attest.equal(x, _ as 1 | 2)
]]
analyze[[
    local x

    if _ as boolean then
        do
            x = 1
        end
    else
        x = 2
    end

    attest.equal(x, _ as 1 | 2)
]]
analyze[[
    local x

    if _ as boolean then
        x = 1
    else
        do
            do
                x = 2
            end
        end
    end

    attest.equal(x, _ as 1 | 2)
]]
-- with no else the value from before is still a way to get past the if
analyze[[
    local x = 1

    if _ as boolean then
        do
            x = 2
        end
    end

    attest.equal(x, _ as 1 | 2)
]]
analyze[[
    local x = 1

    do
        x = 2
    end

    attest.equal(x, 2)
]]
