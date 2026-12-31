test("a variable written to under two unrelated conditions has both values when the first condition holds again", function()
	analyze[[
		local x = 0
		local MAYBE: true | false
		local MAYBE2 = Any()

		if MAYBE then
			x = 1
		end

		if MAYBE2 then
			attest.equal<|x, 0 | 1|>
			x = 2
		end

		if MAYBE then
			attest.equal<|x, 1 | 2|>
		end
	]]
end)

test("assigning a value inside an uncertain branch keeps the old value as a possibility after it", function()
	analyze([[
		local a = false

		if _ as any then
			attest.equal(a, false)
			a = true
			attest.equal(a, true)
		end
		attest.equal(a, _ as false | true)
	]])
end)

test("assigning in an uncertain branch and in its else part leaves only the two assigned values", function()
	analyze([[
		local a = false

		if _ as any then
			attest.equal(a, false)
			a = true
			attest.equal(a, true)
		else
			attest.equal(a, false)
			a = 1
			attest.equal(a, 1)
		end

		attest.equal(a, _ as true | 1)
	]])
end)

-- TODO: might be a duplicate of "a number is the old one before and the new one after an assignment in a branch, and either after the if"
test("a number assigned from a call that is not known to be true is the old or the new number", function()
	analyze([[
		local a = 0

		if Any() then
			a = 1
		end
		attest.equal(a, _ as 0 | 1)
	]])
end)

-- TODO: might be a duplicate of "assigning a value inside an uncertain branch keeps the old value as a possibility after it"
test("false that is set to true in an uncertain branch is true or false after it", function()
	analyze[[
		local a = false

		attest.equal(a, false)

		if Any() then
			a = true
			attest.equal(a, true)
		end

		attest.equal(a, _ as true | false)
	]]
end)

test("a counter that is added to in the if and subtracted from in the else has either result", function()
	analyze[[
		local c = 0

		if Any() then
			c = c + 1
		else
			c = c - 1
		end

		attest.equal(c, _ as -1 | 1)
	]]
end)

test("adding and then subtracting under two calls that are not known gives every combination", function()
	analyze[[
		local maybe: function=()>(boolean)
		local x = 0
		if maybe() then x = x + 1 end -- 1
		if maybe() then x = x - 1 end -- -1 | 0
		attest.equal(x, _ as -1 | 0 | 1)
	]]
end)

-- TODO: might be a duplicate of "the else does not see what the if assigned, and the old value is gone when both assign"
test("a number assigned in both the if and the else does not keep its old value", function()
	analyze[[
		local x = 0
		if Any() then
			x = 1
		else
			x = -1
		end
		attest.equal(x, _ as -1 | 1)
	]]
end)

-- TODO: might be a duplicate of "a number assigned from a call that is not known to be true is the old or the new number"
test("a number assigned in an uncertain branch is the old or the new number", function()
	analyze[[
		local x = 0
		if Any() then
			x = 1
		end
		attest.equal(x, _ as 0 | 1)
	]]
end)

test("a global assigned in two uncertain branches has the old and both new values", function()
	analyze[[
		x = 1

		if Any() then
			x = 2
		end

		if Any() then
			x = 3
		end

		attest.equal(x, _ as 1|2|3)

		x = nil
	]]
end)

test("a certain assignment after an uncertain one leaves only the assigned value", function()
	analyze[[
		local foo = false

		if Any() then
			foo = true
		end

		if true then
			foo = true
		end

		attest.equal(foo, true)
	]]
end)

test("an assignment in a certain if inside an uncertain one is still uncertain", function()
	analyze[[
		local x = 1

		if Any() then
			if true then
				x = 2
			end
		end

		attest.equal(x, _ as 1 | 2)
	]]
end)

test("an assignment in the else of a condition that is false is certain", function()
	analyze[[
		local x = 1

		if false then

		else
			x = 2
		end

		attest.equal(x, _ as 2)
	]]
end)

test("a local assigned in two uncertain branches has the old and both new values", function()
	analyze[[
		local x = 1

		if Any() then
			x = 2
		end

		if Any() then
			x = 3
		end

		attest.equal(x, _ as 1 | 2 | 3)
	]]
end)

test("each branch of an elseif chain starts from the old value, which remains possible without an else", function()
	analyze[[
		--DISABLE_CODE_RESULT

		local x = 1

		if Any() then
			attest.equal<|x, 1|>
			x = 2
			attest.equal<|x, 2|>
		elseif Any() then
			attest.equal<|x, 1|>
			x = 3
			attest.equal<|x, 3|>
		elseif Any() then
			attest.equal<|x, 1|>
			x = 4
			attest.equal<|x, 4|>
		end

		attest.equal<|x, 1 | 2 | 3 | 4|>
	]]
end)

test("an assignment in an if on true is certain", function()
	analyze[[
		local x = 1
		if true then
			x = 2
		end
		attest.equal<|x, 2|>
	]]
end)

-- TODO: might be a duplicate of "a number is the old one before and the new one after an assignment in a branch, and either after the if"
test("a literal type assigned in an uncertain branch is added to the old one", function()
	analyze[[
		local x = 1
		if Any() then
			x = 2
		end
		attest.equal<|x, 1 | 2|>
	]]
end)

test("a number is the old one before and the new one after an assignment in a branch, and either after the if", function()
	analyze[[
		local x = 1
		if Any() then
			attest.equal<|x, 1|>
			x = 2
			attest.equal<|x, 2|>
		end
		attest.equal<|x, 1|2|>
	]]
end)

test("the else does not see what the if assigned, and the old value is gone when both assign", function()
	analyze[[
		local x = 1

		if math.random() > 0.5 then
			x = 2
			attest.equal<|x, 2|>
		else
			attest.equal<|x, 1|>
			x = 3
		end
		attest.equal<|x, 2 | 3|>
	]]
end)

-- TODO: might be a duplicate of "each branch of an elseif chain starts from the old value, which remains possible without an else"
test("an elseif chain without an else has the old value and that of every branch", function()
	analyze[[
		local x = 1

		if math.random() > 0.5 then
			x = 2
		elseif math.random() > 0.5 then
			x = 3
		elseif math.random() > 0.5 then
			x = 4
		end

		attest.equal<|x, 1|2|3|4|>
	]]
end)

test("an elseif chain with an else has the values of all branches but not the old one", function()
	analyze[[
		local x = 1

		if Any() then
			x = 2
		elseif Any() then
			x = 3
		elseif Any() then
			x = 4
		else
			x = 5
		end

		attest.equal<|x, 5|2|3|4|>
	]]
end)

test("a field added to a table in an uncertain branch can be nil after it", function()
	analyze[[
		local a = {}
		if Any() then
			a.lol = true
			attest.equal(a.lol, true)
		end
		attest.equal(a.lol, _ as nil | true)
	]]
end)

test("a field overwritten in an uncertain branch has the old or the new value", function()
	analyze[[
		local tbl = {foo = 1}

		if Any() then
			tbl.foo = 2
			attest.equal(tbl.foo, 2)
		end

		attest.equal(tbl.foo, _ as 1 | 2)
	]]
end)

test("a field of a nested table overwritten in an uncertain branch has the old or the new value", function()
	analyze[[
		local tbl = {foo = {bar = 1}}

		if Any() then
			tbl.foo.bar = 2
			attest.equal(tbl.foo.bar, 2)
		end

		attest.equal(tbl.foo.bar, _ as 1 | 2)
	]]
end)

test("an optional field of a declared type set to nil in an uncertain branch is nil in it and optional after it", function()
	analyze[[
		local x: {
			field = number | nil,
		} = {}

		if Any() then
			x.field = nil
			attest.equal(x.field, nil)
		end
		attest.equal(x.field, _ as number | nil)
	]]
end)

test("a field that is false or 1 is still either after 1 is assigned in an uncertain branch where it is falsy", function()
	analyze[[
		local x = { lol = _ as false | 1 }
		if not x.lol then
			if Any() then
				x.lol = 1
			end
		end
		attest.equal(x.lol, _ as false | 1)
	]]
end)

test("an optional field assigned an optional value when it is falsy is optional in the else of an if on another field", function()
	analyze[[
		--DISABLE_CODE_RESULT

		local type HeadPos = {
			findheadpos_head_bone = number | false,
			findheadpos_head_attachment = number | nil,
			findheadpos_last_mdl = string | nil,
			@Name = "BlackBox",
		}

		local function FindHeadPosition(ent: HeadPos)

			if Any() then
				ent.findheadpos_head_bone = false
			end

			if ent.findheadpos_head_bone then

			else
				if not ent.findheadpos_head_attachment then
					ent.findheadpos_head_attachment = _ as nil | number
				end

				attest.equal<|ent.findheadpos_head_attachment, nil | number|>
			end
		end
	]]
end)

test("an if inside an else has the values of all three branches and not the old one", function()
	analyze[[
		local MAYBE1: boolean
		local MAYBE2: boolean

		local x =  1

		if MAYBE1 then
			x = 2
		else
			if MAYBE2 then
				x = 3
			else
				x = 4
			end
		end

		attest.equal(x, _ as 2 | 3 | 4)
	]]
end)

test("a function assigned in three nested branches returns the result of any of them when called", function()
	analyze[[
		local MAYBE1: boolean
		local MAYBE2: boolean

		local x

		if MAYBE1 then
			x = function() return 1 end
		else
			if MAYBE2 then
				x = function() return 2 end
			else
				x = function() return 3 end
			end
		end

		-- none of the functions are called anywhere when looking x up, so x becomes just "function()" from the union's point of view
		-- this ensures that they are inferred before being added
		attest.equal(x(), _ as 1 | 2 | 3)
	]]
end)

test("a variable without a value assigned in both branches has either value, also in a closure called after", function()
	analyze[[
		local x

		if _ as boolean then
			x = 1
		else
			x = 2
		end

		attest.equal(x, _ as 1 | 2)

		local function lol()
			attest.equal(x, _ as 1 | 2)
		end

		lol()
	]]
end)

-- TODO: looks off, the global FOO is never cleared
test("a global assigned in an uncertain branch has its value in the rest of the branch and in a do block in it", function()
	analyze[[
		if math.random() > 0.5 then
			FOO = 1

			attest.equal(FOO, 1)

			do
				attest.equal(FOO, 1)
			end
		end
	]]
end)

-- TODO: looks off, the global LOL is never cleared
test("a global written after an assert of an unknown condition is still certain after an empty if", function()
	analyze[[
		assert(math.random() > 0.5)

		LOL = true

		if math.random() > 0.5 then end

		attest.equal(LOL, true)
	]]
end)

test("a field written after an assert of an unknown condition is still certain after an empty if", function()
	analyze[[
		local foo = {}
		assert(math.random() > 0.5)

		foo.bar = 1

		if math.random() > 0.5 then end

		attest.equal(foo.bar, 1)
	]]
end)

test("what a branch wrote is certain in the rest of it after a nested if that writes something else", function()
	analyze[[
		local foo = 1

		assert(_ as boolean)

		if _ as boolean then
			foo = 2

			if _ as boolean then
				local a = 1
			end

			attest.equal(foo, 2)
		end
	]]
end)

test("what a branch wrote is certain in the rest of it after a nested if and else that do not write to it", function()
	analyze[[
		local foo = 1

		assert(_ as boolean)

		if _ as boolean then
			foo = 2

			if _ as boolean then
				local a = 1
			else

			end

			attest.equal(foo, 2)
		end
	]]
end)

test("a global written in two ifs of the same condition can be what it was before or what either of them wrote", function()
	analyze[[
		local maybe: boolean

		x = 1

		if maybe then
			x = 2
		end

		if maybe then
			x = 3
		end

		-- anything can happen in a global environment
		attest.equal(x, _ as 1|2|3)

		x = nil
	]]
end)

test("a field written in both an if and its else is one of the two values in a function after it", function()
	analyze[[
		local lol
		if true then
			lol = {}
		end

		do
			if _ as boolean then
				lol.x = 1
			else
				lol.x = 2
			end

			local function get_files()
				attest.equal(lol.x, _ as 1 | 2)
			end
		end
	]]
end)

test("the branches of an elseif chain of type checks are not certain from the first branch", function()
	analyze[[
		local function foo(x: any)
			if type(x) == "string" then
				§ SCOPE1 = scopes.GetScope(analyzer)
				x = 1
			elseif type(x) == "number" then
				§ assert(not scopes.GetScope(analyzer):IsCertainFromScope(SCOPE1))
				x = 2
			elseif type(x) == "table" then
				§ assert(not scopes.GetScope(analyzer):IsCertainFromScope(SCOPE1))
				x = 3
			end

			§ SCOPE1 = nil
		end
	]]
end)

test("an any that some branches of type checks replace with cdata is any or that cdata after them", function()
	analyze[[
		local ffi = require("ffi")
		local val: any

		if type(val) == "boolean" then
			val = ffi.new("int[1]", val and 1 or 0)
		elseif type(val) == "number" then
			val = ffi.new("int[1]", val)
		elseif type(val) ~= "cdata" then
			error("uh oh")
		end

		-- any, or the cdata one of the branches made
		local c = ffi.new("int[1]", 0)
		attest.equal(val, _ as any | typeof c)
	]]
end)

test("a table written to a field in a branch, and then written to in a block, is nil or that whole table after the if", function()
	analyze[[
		local x = {}

		if math.random() > 0.5 then
			x.foo = true
			x.bar = {}

			do
				x.bar.lol = true
			end
		end

		attest.equal(x.bar, _  as nil | {lol = true})
	]]
end)

test("a field written in an if of a random number may be nil in an if of another random number", function()
	analyze[[
		local x = {}

		if math.random() > 0.5 then x.foo = "no!" end

		if math.random() > 0.4 then attest.equal(x.foo, _ as nil | "no!") end
	]]
end)

test("a field written in an if may be nil in an if that compares the same number with another limit", function()
	analyze[[
		local x = {lol = math.random()}
		if x.lol > 0.5 then x.foo = "no!" end
		if x.lol > 0.4 then attest.equal(x.foo, _ as nil | "no!") end
	]]
end)

test("fields written in ifs nested in each other may each be nil in the table they were written to", function()
	analyze[[
		local x = {lol = math.random()}

		if x.lol > 0.5 then
			x.foo = "no!"

			do
				x.bar = "true"
				x.tbl = {}

				if math.random() > 0.5 then
					x.tbl.bar = true

					if math.random() > 0.5 then
						x.tbl.foo = {}

						if math.random() > 0.5 then
							x.tbl.foo.test = 1337
							x.tbl.foo.test2 = x
						end
					end
				end
			end
		end

		local analyzer function GetMutatedFromScope(x: Table)
			return x:GetMutatedFromScope(scopes.GetScope(analyzer))
		end

		attest.equal<|GetMutatedFromScope<|x|>, {
			["tbl"] = nil | {
					["foo"] = nil | {
							["test2"] = CurrentType<|"table"|> | nil,
							["test"] = 1337 | nil
					},
					["bar"] = nil | true
			},
			["foo"] = "no!" | nil,
			["lol"] = number,
			["bar"] = "true" | nil
		}|>
	]]
end)

test("a variable written to in an if of itself is what was written or its falsy value after the if", function()
	analyze[[
		local x: true | false | 2 | 1

		if x then
			attest.equal(x, _  as true | 2 | 1)
			x = 1
		end

		attest.equal(x, _  as false | 1)
	]]
end)

test("ifs of the same condition nested in each other are certain, and the last write in them is what counts", function()
	analyze[[
		local x = 1
		local maybe = math.random() > 0.5

		if maybe then
			attest.equal<|x, 1|>
			x = 1.5
			attest.equal<|x, 1.5|>
			x = 1.75
			attest.equal<|x, 1.75|>

			if maybe then
				x = 2

				if maybe then x = 2.5 end

				attest.equal<|x, 2.5|>
			end

			x = 3
			attest.equal<|x, 3|>
		end

		attest.equal<|x, 1 | 3|>
	]]
end)

test("what is written after a nested if replaces what the nested if wrote", function()
	analyze[[
		local x = 1

		if math.random() > 0.5 then
			if math.random() > 0.5 then x = 3 end

			x = 4
		end

		attest.equal(x, _  as 1 | 4)
	]]
end)

test("a write in an if true inside a branch is certain in that branch, and the last write of each branch counts", function()
	analyze[[
		local x = 1

		if math.random() > 0.5 then
			if true then
				do
					x = 1337
				end
			end
			attest.equal<|x, 1337|>
			x = 2
			attest.equal<|x, 2|>
		else
			attest.equal<|x, 1|>
			x = 66
		end

		attest.equal<|x, 2 | 66|>
	]]
end)

test("after an elseif chain without an else a variable is what it was or the last write of one of the branches", function()
	analyze[[
		local x = 1

		if Any() then
			x = 2

			if Any() then x = 1337 end

			x = 0 -- the last one counts
		elseif Any() then
			x = 3
		elseif Any() then
			x = 4
		end

		attest.equal<|x, 0 | 1 | 3 | 4|>
	]]
end)

-- TODO: looks off, "2" is not possible in the second if on the same condition
test("what an elseif chain wrote is any of the values it wrote in a later if of the first condition", function()
	analyze[[
		local value
		local x = _ as 1 | 2 | 3

		if x == 1 then value = "1" elseif x == 2 then value = "2" end

		if x == 1 then attest.equal(value, _ as "1" | "2") end
	]]
end)

-- a table that was not made in the code (here by an analyzer function) had what it has before a write in a branch
test("a table that was not made in the code had what it has before a write in a branch", function()
	analyze[[
		analyzer function make()
			local t = types.Table()
			t:Set(types.LString("flag"), types.False())
			return t
		end

		local s = make()

		if math.random() > 0.5 then
			s.flag = true
		end

		attest.equal(s.flag, _ as boolean)
	]]
end)

test("a block in an if of the same condition is in the branch too", function()
	analyze[[
		local c: boolean
		local x: 1 | nil = nil
		if c then do do x = 1 end end end
		if c then
			do attest.equal(x, 1) end
		end
	]]
end)

test("a write in a loop that may not run is not certain in another if of the same condition", function()
	analyze[[
		local c: boolean
		local x: 1 | nil = nil
		if c then for i = 1, _ as number do x = 1 end end
		if c then do attest.equal(x, _ as 1 | nil) end end
	]]
end)

test("a write in a function that is not called is not seen in another if of the same condition", function()
	analyze[[
		local c: boolean
		local x: 1 | nil = nil
		if c then local function f() x = 1 end end
		if c then do attest.equal(x, nil) end end
	]]
end)

test("an if of the same variable is of another condition when it is given another value", function()
	analyze[[
		local c: boolean
		local x: 1 | nil = nil
		if c then x = 1 end
		c = _ as boolean
		if c then attest.equal(x, _ as 1 | nil) end
	]]
end)

test("what an if of the same variable wrote stays known when the variable is written to inside the second if", function()
	analyze[[
		local c: boolean
		local x: 1 | nil = nil
		if c then x = 1 end
		if c then
			c = _ as boolean
			attest.equal(x, 1)
		end
	]]
end)

test("a branch is not run for every value its condition allows when it also asks for something else", function()
	analyze[[
		local type S = "error" | "warning"
		local function also(s: S, r: boolean) if s == "error" and r then s = "warning" end attest.equal(s, _ as S) end
		local function earlier(s: S, r: boolean) if r then elseif s == "error" then s = "warning" end attest.equal(s, _ as S) end
		local function earlier_returns(s: S, r: boolean) if r then return elseif s == "error" then s = "warning" end attest.equal(s, _ as "warning") end
		local function each(s: S, r: boolean) if s == "error" and r then s = "warning" elseif s == "error" then s = "warning" end attest.equal(s, _ as "warning") end
		local function with_else(s: S, r: boolean) if s == "error" and r then s = "warning" else local x = 1 end attest.equal(s, _ as S) end
		local function diagnose_one(s: S, r: boolean) if s == "error" then s = "warning" elseif r then local x = 1 end attest.equal(s, _ as "warning") end
		local function missing(x: number | nil, r: boolean) if not x and r then x = 1 end attest.equal(x, _ as number | nil) end
		local function missing_or(x: number | nil, r: boolean) if not x or r then x = 1 end attest.equal(x, _ as number) end
		local function is_table(x: {a = 1} | nil, r: boolean) if x and r then x = nil end attest.equal(x, _ as {a = 1} | nil) end
		local function field(t: {f = number | nil}, r: boolean) if not t.f and r then t.f = 1 end attest.equal(t.f, _ as number | nil) end
		local function field_only(t: {f = number | nil}) if not t.f then t.f = 1 end attest.equal(t.f, _ as number) end
	]]
end)

test("what an if assigned is known in another one when all of what the first asks for is so in it", function()
	analyze[[
		local type S = string | nil
		local type O = {p = boolean, q = boolean}
		local function same(x: S) local y: S if x then y = "a" as string end if x then attest.equal(y, _ as string) end end
		local function both(x: S, r: S) local y: S if x and r then y = "a" as string end if x and r then attest.equal(y, _ as string) end end
		local function one_of_two(x: S, r: S) local y: S if x and r then y = "a" as string end if x then attest.equal(y, _ as S) end end
		local function more(x: S, r: S) local y: S if x then y = "a" as string end if x and r then attest.equal(y, _ as string) end end
		local function other_value(x: string) local y: S if x ~= "a" then y = "a" as string end if x ~= "b" then attest.equal(y, _ as S) end end
		local function call(x: S, f: function=()>(boolean)) local y: S if x and f() then y = "a" as string end if x then attest.equal(y, _ as S) end end
		local function either(x: S, p: S, q: S) local y: S if x and (p or q) then y = "a" as string end if x then attest.equal(y, _ as S) end end
		local function after_another(x: S, r: S) local y: S if r then elseif x then y = "a" as string end if x then attest.equal(y, _ as S) end end
		local function in_another(x: S, q: boolean) local y: S if q then if x then y = "a" as string end end if x then attest.equal(y, _ as S) end end
		local function field(o: O) local y: S if o.p then y = "a" as string end if o.p then attest.equal(y, _ as string) end end
		local function one_of_two_fields(o: O) local y: S if o.p and o.q then y = "a" as string end if o.p then attest.equal(y, _ as S) end end
		local function written_field(o: O, b: boolean)
			local y: S
			o.p = b
			if o.p then y = "a" as string end
			o.p = b == false
			if o.p then attest.equal(y, _ as S) end
		end
		local function any_field(o: Map<|string, any|>) local y: S if o.p then y = "a" as string end if o.p then attest.equal(y, _ as string) end end
	]]
end)

-- TODO: looks off, the two conditions are independent, so x can be -1 and 1 too
test("adding and then subtracting in two ifs that are not known gives the number it started as", function()
	pending[[
		local Any(): boolean
		local x = 0
		if Any() then x = x + 1 end -- 1
		if Any() then x = x - 1 end -- 0
		attest.equal(x, 0)
	]]
end)

-- what the condition of an if says about a variable is only so where the if is reached, so it is not
-- when the if is in a block that might not be run
test("a variable that is given a value if it is nil can still be nil when that if might not be reached", function()
	analyze(
		[[
	    local m: number | nil

	    if _ as boolean then
	        if not m then m = 1 end
	    end

	    local x: number = m
	]],
		"nil {mismatch} number"
	)
end)

test("a field that is given a value if it is nil can still be nil when that if might not be reached", function()
	analyze(
		[[
	    local t: {x = number | nil} = {x = nil}

	    if _ as boolean then
	        if not t.x then t.x = 1 end
	    end

	    local x: number = t.x
	]],
		"nil {mismatch} number"
	)
end)

test("a variable that is given a value if it is nil is not nil after it in the same block", function()
	analyze[[
		local m: number | nil

		if _ as boolean then
			if not m then m = 1 end

			local x: number = m
		end
	]]
end)

test("a variable that a branch that does not return assigns is what it assigns after the if", function()
	analyze[[
		local function f(x: string | nil, c: boolean)
			if not x then return end

			if c then x = nil else return end

			attest.equal(x, nil)
		end
	]]
end)

test("a false field that is given the result of a call in a branch is either that or what was true before", function()
	analyze[[
		local function test()
			if Any() then
				return nil
			end
			return 2
		end

		local x = { lol = _ as false | 1 }
		if not x.lol then
			x.lol = test()
			attest.equal(x.lol, _ as 2 | nil)
		end

		attest.equal(x.lol, _ as 1 | 2 | nil)
	]]
end)

test("a value that is replaced in a branch that narrowed it is not what it was narrowed to after the if", function()
	analyze[[
		local x = _ as nil | 1 | false
		if x then x = false end
		attest.equal<|x, nil | false|>

		local x = _ as nil | 1
		if not x then x = 1 end
		attest.equal<|x, 1|>

		local x = _ as nil | 1
		if x then x = nil end
		attest.equal<|x, nil|>
	]]
end)

test("a field that is given a function when it is nil can be called after the if", function()
	analyze[[
		local type config_get_time = (nil | function=()>(number))
		local self = {_get_time = config_get_time}

		if not self._get_time then self._get_time = _ as function=()>(number) end

		local get_time = self._get_time
		attest.equal(get_time, _ as function=()>(number))
		local _time_start = get_time()
		attest.equal(type(_time_start), "number")
	]]
end)

test("a field that is any is still any or what a branch writes to it after the if", function()
	analyze[[
		local t = {x = _ as any}

		if math.random() > 0.5 then t.x = nil end

		attest.equal(t.x, _ as any | nil)
	]]
end)

test("a value that is written in a branch, and that the value before it has, does not replace it", function()
	analyze[[
		local t = {i = _ as number}

		if math.random() > 0.5 then t.i = 5 end

		attest.equal(t.i, _ as number | 5)
	]]
end)

test("the old value is gone when every way through nested ifs gives a new one", function()
	analyze[[
		local x

		if _ as boolean then
			if _ as boolean then
				x = 1
			else
				x = 2
			end
		else
			x = 3
		end

		attest.equal(x, _ as 1 | 2 | 3)
	]]
end)

test("the old value is gone when every way through a nested elseif chain gives a new one", function()
	analyze[[
		local x

		if _ as boolean then
			if _ as boolean then
				x = 1
			elseif _ as boolean then
				x = 2
			else
				x = 4
			end
		else
			x = 3
		end

		attest.equal(x, _ as 1 | 2 | 3 | 4)
	]]
end)

test("the old value of a field is gone when every way through nested ifs gives a new one", function()
	analyze[[
		local t = {}

		if _ as boolean then
			if _ as boolean then
				t.f = 1
			else
				t.f = 2
			end
		else
			t.f = 3
		end

		attest.equal(t.f, _ as 1 | 2 | 3)
	]]
end)

test("the old value is gone when every way through ifs nested three deep gives a new one", function()
	analyze[[
		local x

		if _ as boolean then
			if _ as boolean then
				if _ as boolean then
					x = 1
				else
					x = 2
				end
			else
				x = 3
			end
		else
			x = 4
		end

		attest.equal(x, _ as 1 | 2 | 3 | 4)
	]]
end)

test("the old value is still possible when a nested if has no else", function()
	analyze[[
		local x = 0

		if _ as boolean then
			if _ as boolean then
				x = 1
			end
		else
			x = 3
		end

		attest.equal(x, _ as 0 | 1 | 3)
	]]
end)

test("the old value is still possible when a nested elseif chain has no else", function()
	analyze[[
		local x = 0

		if _ as boolean then
			if _ as boolean then
				x = 1
			elseif _ as boolean then
				x = 2
			end
		else
			x = 3
		end

		attest.equal(x, _ as 0 | 1 | 2 | 3)
	]]
end)

test("what is set in nested ifs in a branch is not known in the else", function()
	analyze[[
		local function f(val: boolean | number, c: boolean, d: boolean)
			if c then
				if d then val = 1 else val = 2 end
			else
				attest.equal(val, _ as boolean | number)
			end
		end
	]]
end)

test("what is set in an if in a branch is not known in an if on the same condition in the else", function()
	analyze[[
		local function f(val: boolean | number, c: boolean, d: boolean)
			if c then
				if d then val = 1 else val = 2 end
			else
				if d then
					attest.equal(val, _ as boolean | number)
				end
			end
		end
	]]
end)

test("what is set in an if in a branch is not known in the else of an or of method calls", function()
	analyze[[
		local function f(val: boolean | number, key: string)
			if key:lower() == "a" or key:lower() == "b" then
				if key == "x" then val = 1 else val = 2 end
			else
				attest.equal(val, _ as boolean | number)
			end
		end
	]]
end)

test("a branch that returns or throws does not get past the if, the value before it is not what it is after it", function()
	analyze[[
		local function returns(x: "a" | "b" | "c")
			local f

			if x == "a" then f = 1 else return end

			attest.equal(f, 1)
		end

		local function throws(x: "a" | "b" | "c")
			local f

			if x == "a" then f = 1 elseif x == "b" then f = 2 else error("no") end

			attest.equal(f, _ as 1 | 2)
		end

		local function loops(x: "a" | "b" | "c")
			local f

			if x == "a" then f = 1 else while true do end end

			attest.equal(f, 1)
		end
	]]
end)

test("a branch that does not write keeps the value from before the if", function()
	analyze[[
		local x = _ as "a" | "b" | "c"
		local f

		if x == "a" then f = 1 elseif x == "b" then  else f = 2 end

		attest.equal(f, _ as 1 | 2 | nil)
	]]
end)

test("a value that is given by every branch of an if in a branch is not what the condition of the outer one says any more", function()
	analyze[[
		local function both(a: 1 | false, b: boolean)
			if not a then if b then a = 1 else a = 1 end end
			attest.equal(a, 1)
		end

		local function leaves(a: 1 | false, b: boolean)
			if not a then if b then a = 1 else return end end
			attest.equal(a, 1)
		end

		local function deeper(a: 1 | 2 | false, b: boolean, c: boolean)
			if not a then
				if b then if c then a = 1 else return end else a = 2 end
			end
			attest.equal(a, _ as 1 | 2)
		end

		local function field(t: {f = 1 | false}, b: boolean)
			if not t.f then if b then t.f = 1 else return end end
			attest.equal(t.f, 1)
		end

		-- what one of the branches writes stays, in any order
		local function writes_false_first(a: 1 | false, b: boolean)
			if not a then if b then a = false else a = 1 end end
			attest.equal(a, _ as 1 | false)
		end

		local function writes_false_last(a: 1 | false, b: boolean)
			if not a then if b then a = 1 else a = false end end
			attest.equal(a, _ as 1 | false)
		end

		local function not_every_way(a: 1 | 2 | false, b: boolean, c: boolean)
			if not a then
				if b then if c then a = 1 end else a = 2 end
			end
			attest.equal(a, _ as 1 | 2 | false)
		end
	]]
end)

test("a field that is written with a number in two branches that may not run is a number or nil", function()
	analyze[[
		-- every number is the same type object, a write of one in another branch does not say the first value was replaced
		local function f(a: number, b: number)
			local t = {}
			if math.random() > 0.5 then t.x = a end
			if math.random() > 0.5 then t.x = b end
			attest.equal(t.x, _ as nil | number)
		end
		f(1, 2)
	]]
end)
