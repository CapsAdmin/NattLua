test("only the first error of a function body is reported when the config asks for it", function()
	local diagnostics, compiler = diagnose(
		[[
		local function f(x: number)
			local a: string = x
			local b: string = x
		end
		local c: string = 1
		local d: string = 2
	]],
		{analyzer = {first_error_per_function = true}}
	)
	equal(#diagnostics, 3)
	equal(compiler.analyzer.suppressed_error_count, 1)
end)

test("an error thrown in an analyzer function is reported at the call of it", function()
	analyze(
		[[
	local analyzer function test()
		---
		--
		--
		error("test throw error")
	end

	local function utf8_char(c: number)
		if c <= 0x7f then attest.equal(test(), nil) end
	end


	]],
		"test%(%).+%s+^^^^^^%s+.+test throw error"
	)
end)

-- TODO: looks off, the message is not checked, only what is highlighted, as the 11 at the end is the number of the line after it
test("an argument that does not fit a function that is declared in two branches is highlighted in the call", function()
	analyze(
		[[
	local utf8_char

	if _ as boolean then
		function utf8_char(c: number) end
	else
		function utf8_char(c: number) end
	end

	local function decode_unicode_escape(s: string): string
		return utf8_char(tonumber(s, 16))
	end
	]],
		"tonumber.+%s+^^^^^^^^^^^^^^^%s+11"
	)
end)
