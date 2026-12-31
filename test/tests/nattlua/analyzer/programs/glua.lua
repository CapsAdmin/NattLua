test("string.Split of a literal string gives a list of its literal parts", function()
	analyze[[
		import("~/nattlua/definitions/glua.nlua")
		attest.equal(string.Split("1|2|3", "|"), {"1","2","3"})
	]]
end)

test("WorldToLocal gives a Vector and an Angle", function()
	analyze[[
		local type { WorldToLocal, Vector, Angle } = import("~/nattlua/definitions/glua.nlua")
		local pos, ang = WorldToLocal(Vector(1,2,3), Angle(1,5,2), Vector(5,6,2), Angle(10235,123,123))

		attest.equal(pos, _ as Vector)
		attest.equal(ang, _ as Angle)
	]]
end)

-- TODO: looks off, the third argument, which OnStop declares as a string, is not checked
test("hook.Add gives the parameters of the callback the types that the event is declared with", function()
	analyze[[
		local type { hook } = import("~/nattlua/definitions/glua.nlua")

		hook.Add("OnStart", "mytest", function(a,b,c, d)
			attest.equal(a, _ as string)
			attest.equal(b, _ as boolean)
		end)

		hook.Add("OnStop", "mytest", function(a,b,c, d)
			attest.equal(a, _ as string)
			attest.equal(b, _ as string)
			return 1
		end)
	]]
end)
