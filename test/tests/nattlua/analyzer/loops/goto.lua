-- the ones that only jump forward are in ../analysis/unreachable.lua, break.lua and continue.lua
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
