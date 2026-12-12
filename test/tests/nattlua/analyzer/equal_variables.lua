analyze[[
    -- what x == y says of two variables holds where it is true, and x ~= y where it is false
    local function g1(a: "a" | "b", b: "a" | "b")
    	if a == b then
    		if a == "a" then attest.equal(b, _ as "a") end
    	end
    end
    local function g2(a: "a" | "b", b: "a" | "b")
    	if a ~= b then return end
    	if a == "a" then attest.equal(b, _ as "a") end
    end
    local function g3(a: "a" | "b", b: "a" | "b")
    	if a ~= b then return end
    	attest.equal(b, _ as "a" | "b")
    end
]]
analyze[[
    -- also for a field of each, and after an or that returns when either part of it is true, and not when one of them
    -- is given another value or after an if they are the same in
    local type AB = "a" | "b"
    local function reassigned(a: AB, b: AB, c: AB)
    	if a ~= b then return end
    	a = c
    	if a == "a" then attest.equal(b, _ as AB) end
    end
    local function after_eq(a: AB, b: AB)
    	if a == b then end
    	if a == "a" then attest.equal(b, _ as AB) end
    end
    local function no_return(a: AB, b: AB)
    	if a ~= b then local x = 1 end
    	if a == "a" then attest.equal(b, _ as AB) end
    end
    local function in_else(a: AB, b: AB)
    	if a ~= b then
    		if a == "a" then attest.equal(b, _ as "b") end
    	else
    		if a == "a" then attest.equal(b, _ as "a") else attest.equal(b, _ as "b") end
    	end
    end
    local function with_or(a: AB, b: AB, c: boolean)
    	if a ~= b or c then return end
    	if a == "a" then attest.equal(b, _ as "a") end
    end
    local function nested_return(a: AB, b: AB, c: boolean)
    	if a ~= b then
    		if c then return end
    	end
    	if a == "a" then attest.equal(b, _ as AB) end
    end
    local type A = {Type = "a", x = number}
    local type B = {Type = "b", y = string}
    local function fields(a: A | B, b: A | B)
    	if a.Type ~= b.Type then return end
    	if a.Type == "a" then
    		attest.equal(a, _ as A)
    		attest.equal(b, _ as A)
    		attest.equal(b.x, _ as number)
    	else
    		attest.equal(b, _ as B)
    	end
    end
    local function in_branch(a: A | B, b: A | B)
    	if a.Type == b.Type then
    		if b.Type == "b" then attest.equal(a, _ as B) end
    	end
    end

]]
