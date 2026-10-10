--[[

LICENSE

  (c) 2008-2011 David Manura.  Licensed under the same terms as Lua (MIT).

  Permission is hereby granted, free of charge, to any person obtaining a copy
  of this software and associated documentation files (the "Software"), to deal
  in the Software without restriction, including without limitation the rights
  to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
  copies of the Software, and to permit persons to whom the Software is
  furnished to do so, subject to the following conditions:

  The above copyright notice and this permission notice shall be included in
  all copies or substantial portions of the Software.

  THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
  IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
  FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT.  IN NO EVENT SHALL THE
  AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
  LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
  OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
  THE SOFTWARE.
  (end license)

--]]
-- the implementation for when there is no bit library. It is a function that is called when there is none,
-- so what the module is told to be is the library that there is, and this is still analyzed
local function build_numberlua()
	local M = {_TYPE = "module", _NAME = "bit.numberlua", _VERSION = "0.3.1.20120131"}
	local floor = math.floor
	local MOD = 2 ^ 32
	local MODM = MOD - 1

	local function memoize(f--[[#: function=(number)>(any)]])--[[#: {[number] = any}]]
		local mt = {}
		local t = setmetatable({}, mt)

		function mt:__index(k--[[#: number]])
			local v = f(k)
			t[k] = v
			return v
		end

		return t
	end

	local function make_bitop_uncached(t--[[#: {[number] = any}]], m--[[#: number]])--[[#: function=(number, number)>(number)]]
		local function bitop(a--[[#: number]], b--[[#: number]])--[[#: number]]
			local res, p = 0, 1

			while a ~= 0 and b ~= 0 do
				local am, bm = a % m, b % m
				-- the tables are made for every number they are asked for
				local row = t[am]--[[# as {[number] = number}]]
				res = res + (row[bm]--[[# as number]]) * p
				a = (a - am) / m
				b = (b - bm) / m
				p = p * m
			end

			res = res + (a + b) * p
			return res
		end

		return bitop
	end

	local function make_bitop(t--[[#: {[number] = any, n = number | nil}]])--[[#: function=(number, number)>(number)]]
		local op1 = make_bitop_uncached(t, 2 ^ 1)
		local op2 = memoize(function(a--[[#: number]])
			return memoize(function(b--[[#: number]])
				return op1(a, b)
			end)
		end)
		return make_bitop_uncached(op2, 2 ^ (t.n or 1))
	end

	-- ok?  probably not if running on a 32-bit int Lua number type platform
	function M.tobit(x--[[#: number]])--[[#: number]]
		return x % 2 ^ 32
	end

	M.bxor = make_bitop{[0] = {[0] = 0, [1] = 1}, [1] = {[0] = 1, [1] = 0}, n = 4}
	local bxor = M.bxor

	function M.bnot(x--[[#: number]])--[[#: number]]
		local result = MODM - x

		if result >= 0x80000000 then result = result - MOD end

		return result
	end

	local bnot = M.bnot

	function M.band(a--[[#: number]], b--[[#: number]])--[[#: number]]
		return ((a + b) - bxor(a, b)) / 2
	end

	local band = M.band

	function M.bor(a--[[#: number]], b--[[#: number]])--[[#: number]]
		return MODM - band(MODM - a, MODM - b)
	end

	local bor = M.bor
	local lshift, rshift -- forward declare
	--[[#local type Shift = function=(number, number)>(number)]]
	function M.rshift(a--[[#: number]], disp--[[#: number]])--[[#: number]] -- Lua5.2 insipred
		if disp < 0 then return lshift(a, -disp) end

		return floor(a % 2 ^ 32 / 2 ^ disp)
	end

	rshift = M.rshift

	function M.lshift(a--[[#: number]], disp--[[#: number]])--[[#: number]] -- Lua5.2 inspired
		if disp < 0 then return rshift(a, -disp) end

		return (a * 2 ^ disp) % 2 ^ 32
	end

	lshift = M.lshift

	function M.tohex(x--[[#: number]], n--[[#: number | nil]])--[[#: string]] -- BitOp style
		n = n or 8
		local up

		if n <= 0 then
			if n == 0 then return "" end

			up = true
			n = -n
		end

		x = band(x, 16 ^ n - 1)
		return ("%0" .. n .. (up and "X" or "x")):format(x)
	end

	local tohex = M.tohex

	function M.extract(n--[[#: number]], field--[[#: number]], width--[[#: number | nil]])--[[#: number]] -- Lua5.2 inspired
		width = width or 1
		return band(rshift(n, field), 2 ^ width - 1)
	end

	local extract = M.extract

	function M.replace(n--[[#: number]], v--[[#: number]], field--[[#: number]], width--[[#: number | nil]])--[[#: number]] -- Lua5.2 inspired
		width = width or 1
		local mask1 = 2 ^ width - 1
		v = band(v, mask1) -- required by spec?
		local mask = bnot(lshift(mask1, field))
		return band(n, mask) + lshift(v, field)
	end

	local replace = M.replace

	function M.bswap(x--[[#: number]])--[[#: number]] -- BitOp style
		local a = band(x, 0xff)
		x = rshift(x, 8)
		local b = band(x, 0xff)
		x = rshift(x, 8)
		local c = band(x, 0xff)
		x = rshift(x, 8)
		local d = band(x, 0xff)
		return lshift(lshift(lshift(a, 8) + b, 8) + c, 8) + d
	end

	local bswap = M.bswap

	function M.rrotate(x--[[#: number]], disp--[[#: number]])--[[#: number]] -- Lua5.2 inspired
		disp = disp % 32
		local low = band(x, 2 ^ disp - 1)
		return rshift(x, disp) + lshift(low, 32 - disp)
	end

	local rrotate = M.rrotate

	function M.lrotate(x--[[#: number]], disp--[[#: number]])--[[#: number]] -- Lua5.2 inspired
		return rrotate(x, -disp)
	end

	local lrotate = M.lrotate
	M.rol = M.lrotate -- LuaOp inspired
	M.ror = M.rrotate -- LuaOp insipred
	function M.arshift(x--[[#: number]], disp--[[#: number]])--[[#: number]] -- Lua5.2 inspired
		local z = rshift(x, disp)

		if x >= 0x80000000 then z = z + lshift(2 ^ disp - 1, 32 - disp) end

		return z
	end

	local arshift = M.arshift

	function M.btest(x--[[#: number]], y--[[#: number]])--[[#: boolean]] -- Lua5.2 inspired
		return band(x, y) ~= 0
	end

	--
	-- Start Lua 5.2 "bit32" compat section.
	--
	M.bit32 = {} -- Lua 5.2 'bit32' compatibility
	local function bit32_bnot(x--[[#: number]])--[[#: number]]
		return (-1 - x) % MOD
	end

	M.bit32.bnot = bit32_bnot

	local function bit32_bxor(
		a--[[#: number | nil]],
		b--[[#: number | nil]],
		c--[[#: number | nil]],
		...--[[#: ...(number | nil)]]
	)--[[#: number]]
		local z

		if b then
			-- there is no b without an a
			a = (a--[[# as number]]) % MOD
			b = b % MOD
			z = bxor(a, b)

			if c then z = bit32_bxor(z, c, ...) end

			return z
		elseif a then
			return a % MOD
		else
			return 0
		end
	end

	M.bit32.bxor = bit32_bxor

	local function bit32_band(
		a--[[#: number | nil]],
		b--[[#: number | nil]],
		c--[[#: number | nil]],
		...--[[#: ...(number | nil)]]
	)--[[#: number]]
		local z

		if b then
			-- there is no b without an a
			a = (a--[[# as number]]) % MOD
			b = b % MOD
			z = ((a + b) - bxor(a, b)) / 2

			if c then z = bit32_band(z, c, ...) end

			return z
		elseif a then
			return a % MOD
		else
			return MODM
		end
	end

	M.bit32.band = bit32_band

	local function bit32_bor(
		a--[[#: number | nil]],
		b--[[#: number | nil]],
		c--[[#: number | nil]],
		...--[[#: ...(number | nil)]]
	)--[[#: number]]
		local z

		if b then
			-- there is no b without an a
			a = (a--[[# as number]]) % MOD
			b = b % MOD
			z = MODM - band(MODM - a, MODM - b)

			if c then z = bit32_bor(z, c, ...) end

			return z
		elseif a then
			return a % MOD
		else
			return 0
		end
	end

	M.bit32.bor = bit32_bor

	function M.bit32.btest(...--[[#: ...(number | nil)]])--[[#: boolean]]
		return bit32_band(...) ~= 0
	end

	function M.bit32.lrotate(x--[[#: number]], disp--[[#: number]])--[[#: number]]
		return lrotate(x % MOD, disp)
	end

	function M.bit32.rrotate(x--[[#: number]], disp--[[#: number]])--[[#: number]]
		return rrotate(x % MOD, disp)
	end

	function M.bit32.lshift(x--[[#: number]], disp--[[#: number]])--[[#: number]]
		if disp > 31 or disp < -31 then return 0 end

		return lshift(x % MOD, disp)
	end

	function M.bit32.rshift(x--[[#: number]], disp--[[#: number]])--[[#: number]]
		if disp > 31 or disp < -31 then return 0 end

		return rshift(x % MOD, disp)
	end

	function M.bit32.arshift(x--[[#: number]], disp--[[#: number]])--[[#: number]]
		x = x % MOD

		if disp >= 0 then
			if disp > 31 then
				return (x >= 0x80000000) and MODM or 0
			else
				local z = rshift(x, disp)

				if x >= 0x80000000 then z = z + lshift(2 ^ disp - 1, 32 - disp) end

				return z
			end
		else
			return lshift(x, -disp)
		end
	end

	function M.bit32.extract(x--[[#: number]], field--[[#: number]], ...--[[#: ...number]])--[[#: number]]
		local width = ... or 1

		if field < 0 or field > 31 or width < 0 or field + width > 32 then
			error("out of range")
		end

		x = x % MOD
		return extract(x, field, ...)
	end

	function M.bit32.replace(x--[[#: number]], v--[[#: number]], field--[[#: number]], ...--[[#: ...number]])--[[#: number]]
		local width = ... or 1

		if field < 0 or field > 31 or width < 0 or field + width > 32 then
			error("out of range")
		end

		x = x % MOD
		v = v % MOD
		return replace(x, v, field, ...)
	end

	--
	-- Start LuaBitOp "bit" compat section.
	--
	M.bit = {} -- LuaBitOp "bit" compatibility
	function M.bit.tobit(x--[[#: number]])--[[#: number]]
		x = x % MOD

		if x >= 0x80000000 then x = x - MOD end

		return x
	end

	local bit_tobit = M.bit.tobit

	function M.bit.tohex(x--[[#: number]], ...--[[#: ...number]])--[[#: string]]
		return tohex(x % MOD, ...)
	end

	function M.bit.bnot(x--[[#: number]])--[[#: number]]
		return bit_tobit(bnot(x % MOD))
	end

	local function bit_bor(
		a--[[#: number]],
		b--[[#: number | nil]],
		c--[[#: number | nil]],
		...--[[#: ...number]]
	)--[[#: number]]
		if c then
			return bit_bor(bit_bor(a, b), c, ...)
		elseif b then
			return bit_tobit(bor(a % MOD, b % MOD))
		else
			return bit_tobit(a)
		end
	end

	M.bit.bor = bit_bor

	local function bit_band(
		a--[[#: number]],
		b--[[#: number | nil]],
		c--[[#: number | nil]],
		...--[[#: ...number]]
	)--[[#: number]]
		if c then
			return bit_band(bit_band(a, b), c, ...)
		elseif b then
			return bit_tobit(band(a % MOD, b % MOD))
		else
			return bit_tobit(a)
		end
	end

	M.bit.band = bit_band

	local function bit_bxor(
		a--[[#: number]],
		b--[[#: number | nil]],
		c--[[#: number | nil]],
		...--[[#: ...number]]
	)--[[#: number]]
		if c then
			return bit_bxor(bit_bxor(a, b), c, ...)
		elseif b then
			return bit_tobit(bxor(a % MOD, b % MOD))
		else
			return bit_tobit(a)
		end
	end

	M.bit.bxor = bit_bxor

	function M.bit.lshift(x--[[#: number]], n--[[#: number]])--[[#: number]]
		return bit_tobit(lshift(x % MOD, n % 32))
	end

	function M.bit.rshift(x--[[#: number]], n--[[#: number]])--[[#: number]]
		return bit_tobit(rshift(x % MOD, n % 32))
	end

	function M.bit.arshift(x--[[#: number]], n--[[#: number]])--[[#: number]]
		return bit_tobit(arshift(x % MOD, n % 32))
	end

	function M.bit.rol(x--[[#: number]], n--[[#: number]])--[[#: number]]
		return bit_tobit(lrotate(x % MOD, n % 32))
	end

	function M.bit.ror(x--[[#: number]], n--[[#: number]])--[[#: number]]
		return bit_tobit(rrotate(x % MOD, n % 32))
	end

	function M.bit.bswap(x--[[#: number]])--[[#: number]]
		return bit_tobit(bswap(x % MOD))
	end

	return M
end

-- the analysis runs in luajit, so the module is the bit library of luajit
if (_G.jit and _G.bit)--[[# as true]] then return _G.bit end

if _G.bit32 then return _G.bit32 end

return build_numberlua()
