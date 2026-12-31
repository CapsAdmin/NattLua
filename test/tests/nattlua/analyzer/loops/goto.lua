-- the ones that only jump forward are in ../analysis/unreachable.lua, break.lua and continue.lua
test("what comes after an if is not run when every branch of it jumps", function()
	analyze[[
		local u = _ as function=()>(boolean)

		local x = 1
		if u() then x = 2 goto a else x = 3 goto a end
		x = 4
		::a::
		attest.equal(x, _ as 2 | 3)
		local y = 0
		for i = 1, 3 do
			if u() then break else goto continue end
			y = 1
			::continue::
		end
		attest.equal(y, 0)
	]]
end)

test("a goto out of a do leaves what comes after the do", function()
	analyze[[
		local u = _ as function=()>(boolean)

		local y = 0
		do
			if u() then goto a end
		end
		y = 4
		::a::
		attest.equal(y, _ as 0 | 4)
	]]
end)
