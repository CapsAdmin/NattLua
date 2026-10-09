-- the types of the lua standard library should accept what lua accepts
analyze[[
    -- level 0 is getinfo itself
    local info = debug.getinfo(0)
    local info2 = debug.getinfo(1, "S")
    local name = debug.getlocal(0, 1)
    debug.setlocal(0, 1, 1)
]]
