-- TODO: looks off, nothing is attested, it only checks that nothing is reported
test("a syntax class with a method that adds a list of keywords to a map in self", function()
	analyze[[
		local META = {}
		META.__index = META
		type META.@Name = "Syntax"
		type META.@SelfArgument = {
			Keywords = Map<|string, true|>,
			@MetaTable = META,
		}

		function META.New()
			local self = setmetatable({
				Keywords = {},
			}, META)
			return self
		end


		function META:AddSymbols(tbl: List<|string|>)

		end

		function META:AddKeywords(tbl: List<|string|>)
			self:AddSymbols(tbl)
			for _, str in ipairs(tbl) do
				self.Keywords[str] = true
			end
		end

		local Syntax = META.New
		local function lol()
			local runtime = Syntax()

			local s = {}
			runtime:AddKeywords(s)

			return runtime
		end
		lol()
	]]
end)

test("a 2d vector class with operators defined by loadstring", function()
	pending[==[
		local Vec2 = {}
		Vec2.__index = Vec2
		type Vec2.@Name = "Vec2"
		type Vec2.@SelfArgument = {x = number, y = number, @MetaTable = Vec2}

		function Vec2:__tostring()
			return ("Vec2(%f, %f)"):format(self.x, self.y)
		end

		local function constructor(_, x: number, y: number)
			return setmetatable({x = x, y = y}, Vec2)
		end

		local op = {
			__add = "+",
			__sub = "-",
			__mul = "*",
			__div = "/",
		}

		for key, op in pairs(op) do
			local code = [[
				local Vec2 = ...
				function Vec2.]] .. key .. [[(a--[=[#: Vec2.@SelfArgument]=], b--[=[#: number | Vec2.@SelfArgument]=])
					if type(b) == "number" then
						return Vec2(a.x ]] .. op .. [[ b, a.y ]] .. op .. [[ b)
					end
					return Vec2(a.x ]] .. op .. [[ b.x, a.y ]] .. op .. [[ b.y)
				end
			]]
			assert(loadstring(code))(Vec2)
		end

		function Vec2.__eq(a: Vec2, b: Vec2)
			return a.x == b.x and a.y == b.y
		end

		function Vec2:GetLength()
			return math.sqrt(self.x * self.x + self.y * self.y)
		end

		Vec2.__len = Vec2.GetLength

		function Vec2.GetDot(a: Vec2, b: Vec2)
			return a.x * b.x + a.y * b.y
		end

		function Vec2:GetNormalized()
			local len = self:GetLength()

			if len == 0 then return Vec2(0, 0) end

			return self / len
		end

		function Vec2:GetRad()
			return math.atan2(self.x, self.y)
		end

		function Vec2:Copy()
			return Vec2(self.x, self.y)
		end

		function Vec2:Floor()
			return Vec2(math.floor(self.x), math.floor(self.y))
		end

		function Vec2.Lerp(a: Vec2, b: Vec2, t: number)
			return a + (b - a) * t
		end

		function Vec2:GetRotated(angle: number)
			local self = self:Copy()
			local cs = math.cos(angle)
			local sn = math.sin(angle)
			local xx = self.x * cs - self.y * sn
			local yy = self.x * sn + self.y * cs
			self.x = xx
			self.y = yy
			return self
		end

		function Vec2:GetReflected(normal: Vec2)
			local proj = self:GetNormalized()
			local dot = proj:GetDot(normal)
			return Vec2(2 * (-dot) * normal.x + proj.x, 2 * (-dot) * normal.y + proj.y) * self:GetLength()
		end

		setmetatable(Vec2, {__call = constructor})
		local v = Vec2(0, 0)
		local dot = v:Copy():GetDot(v)
		v = v / dot
		v = v + Vec2(1, 1) + Vec2(2, 0):GetReflected(Vec2(1, 1)) - v * v * 2
		attest.equal(v, Vec2(_ as number, _ as number))
	]==]
end)

test("a sprite sheet manager from starfall with callbacks that are called when textures load", function()
	pending[[
		-- https://github.com/Jacbo1/Public-Starfall/tree/main/Sprite%20Sheet%20Manager
		-- some starfall types
		local type Material = {}
		Material.@Name = "Material"
		type Material.__index = Material
		type Material.setTextureURL = function=(
			Material,
			"$basetexture",
			string,
			nil | function=(any, any, number, number)>(),
			nil | function=()>()
		)>()
		local type material = {}
		type material.create = function=("UnlitGeneric" | "VertexLitGeneric")>(Material)
		local type math = {} & math
		type math.round = function=(number)>(number)
		local type hook = {}
		type hook.add = function=(string, string, function=()>())>()
		local type render = {}
		type render.setMaterial = function=(Material)>()
		type render.drawTexturedRectUV = function=(number, number, number, number, number, number, number, number)>()
		local type timer = {}
		type timer.systime = function=()>(number)
		--@name Sprite sheet Manager
		--@author Jacbo
		local mngr = {}
		mngr.__index = mngr
		type mngr.@SelfArgument = {
			@Name = "Sprite",
			loading = boolean,
			rows = number,
			columns = number,
			mats = List<|Material|>,
			loadings = List<|boolean|>,
			cb = nil | function=(self)>(),
			width = nil | number,
			height = nil | number,
			swidth = nil | number,
			sheight = nil | number,
			@MetaTable = mngr,
		}
		local type Sprite = mngr.@SelfArgument

		-- Creates a sprite sheet manager and loads the image
		function mngr.loadURL(
			url: string,
			columns: number,
			rows: number,
			callback: nil | function=(Sprite)>()
		)
			local mat = material.create("UnlitGeneric")
			local t: Sprite = {
				loading = true,
				rows = rows,
				columns = columns,
				mats = {mat},
				loadings = {true},
				cb = callback,
			}
			setmetatable(t, mngr)

			mat:setTextureURL(
				"$basetexture",
				url,
				function(_, _, width, height)
					t.width = width
					t.height = height
					t.swidth = width / columns
					t.sheight = height / rows
				end,
				function()
					t.loadings[1] = false

					for _, loading in ipairs(t.loadings) do
						if loading then return end
					end

					t.loading = false

					if t.cb then t.cb(t) end
				end
			)

			return t
		end

		-- Gets the width of a sprite
		function mngr:getSpriteWidth()
			return self.swidth
		end

		-- Gets the height of a sprite
		function mngr:getSpriteHeight()
			return self.sheight
		end

		-- Sets a callback to run when it finishes loading all sprite sheet images
		-- Instantly calls it if it is already loaded
		function mngr:setCallback(callback: function=(Sprite)>())
			self.cb = callback

			if not self.loading then callback(self) end
		end

		-- Appends another piece of the sprite sheet
		function mngr:appendURL(url: string)
			local mat = material.create("UnlitGeneric")
			table.insert(self.mats, mat)
			table.insert(self.loadings, true)
			self.loading = true
			local index = #self.loadings

			mat:setTextureURL(
				"$basetexture",
				url,
				nil,
				function()
					self.loadings[index] = false

					for _, loading in ipairs(self.loadings) do
						if loading then return end
					end

					self.loading = false
					local cb = self.cb

					if cb then cb(self) end
				end
			)
		end

		-- Draws a sprite in a rectangle
		function mngr:drawSprite(x: number, y: number, width: number, height: number, index: number)
			if not self.loading then
				index = math.round(index)
				local cols, rows, swidth, sheight = self.columns, self.rows, self.swidth as number, self.sheight as number -- indexing self.swidth and self.sheight might return nil
				local sprites = cols * rows
				render.setMaterial(self.mats[math.ceil(index / sprites)] as Material) -- indexing self.mats might return nil
				index = (index - 1) % sprites + 1
				local u = (((index - 1) % cols)) * swidth
				local v = (math.floor((index - 1) / cols)) * sheight
				render.drawTexturedRectUV(
					x,
					y,
					width,
					height,
					u / 1024,
					v / 1024,
					(u + swidth) / 1024,
					(v + sheight) / 1024
				)
			end
		end

		-- Checks if it is loading sprite sheet pieces
		function mngr:isLoading()
			return self.loading
		end

		local manager = mngr
		local delay = 0.05
		local frameCount = 8 ^ 2 * 3
		local sprite_sheet = manager.loadURL(
			"https://cdn.discordapp.com/attachments/607371740540305424/871456722873618442/1.png",
			8,
			8
		)
		sprite_sheet:appendURL(
			"https://cdn.discordapp.com/attachments/607371740540305424/871456756759404584/2.png"
		)
		sprite_sheet:appendURL(
			"https://cdn.discordapp.com/attachments/607371740540305424/871456772580335737/3.png"
		)

		sprite_sheet:setCallback(function(sprite)
			hook.add("render", "", function()
				sprite_sheet:drawSprite(0, 0, 512, 512, math.floor(timer.systime() / delay) % frameCount + 1)
			end)
		end)
	]]
end)

-- TODO: looks off, META.@SelfArgument is set without type, and there is no self for @MetaTable = self
test("an array class with at, concat, fill, copy and filter, made with a known or a generic size", function()
	pending[[
		local META = {}
		META.__index = META
		META.@SelfArgument = {
			@MetaTable = self,
			@Contract = self,
		}

		function META:at(index: ref number)
			if index < 1 then index = #self.data - -index end

			return self.data[index]
		end

		function META:concat(separator: ref (nil | string))
			return table.concat(self.data, separator)
		end

		function META:every() end

		function META:fill(value: ref any, start: ref (nil | number), stop: ref (nil | number))
			attest.equal<|Widen<|value|>, Widen<|self.data[1]|>, 3|>
			start = start or 1
			stop = stop or #self.data

			for i = start, stop do
				self.data[i] = value
			end
		end

		function META:copy()
			local copy = self:new()

			for i = 1, #self.data do
				copy.data[i] = self.data[i]
			end

			return copy
		end

		function META:new()
			return setmetatable({data = {}}, META)
		end

		function META:filter(
			callback: ref function=(item: ref any, index: ref number, array: ref {[number] = any})>(ref boolean)
		)
			local copy = self:new()

			for i = 1, #self.data do
				if callback(self.data[i], i, self.data) then
					table.insert(copy.data, self.data[i])
				end
			end

			return copy
		end

		local function Array<|T: any, Size: number|>(init: nil | {[Size] = T})
			return setmetatable({data = init or {} as {[Size] = T}}, META)
		end

		local function StaticArray(init: ref {[number] = any})
			return setmetatable({data = init}, META)
		end

		do
			local arr = Array<|string, 1 .. 10|>({"hello", "world"})
			attest.equal<|arr:at(1), string|>
			attest.equal<|arr:at(-9), nil | string|>
			attest.equal<|arr:at(3), nil | string|>
			attest.expect_diagnostic<|"error", "{mismatch}"|>
			arr:at(-20)
			attest.equal<|arr:concat(" "), string|>
		end

		do
			local arr = StaticArray({"h", "e", "y"})
			attest.equal(arr:at(1), "h")
			attest.equal(arr:copy(), arr)
			attest.equal(arr:concat("|"), "h|e|y")
			arr:fill("a")
			attest.equal(arr:concat("|"), "a|a|a")
			attest.expect_diagnostic<|"error", "expected string got number"|>
			arr:fill(1)
			-- TODO: don't fill with 1 on error above?
			local arr = StaticArray({"h", "e", "i"})
			local new = arr:filter(function(item, i, arr)
				return item ~= "e"
			end)
			--attest.equal(new:concat(), "hi")
			attest.equal(arr:concat(), "hei")
		end
	]]
end)

-- warning, this test freezes
test("a maze generator that is made with __call and printed with __tostring", function()
	pending[==[
		local Maze = {}
		Maze.__index = Maze
		type Maze.@SelfArgument = {
			width = 0 .. inf,
			height = 0 .. inf,
			grid = {[0 .. inf] = 1 | 0},
			@MetaTable = Maze,
		}

		function Maze:__tostring()
			local out = {}
			table.insert(out, "Maze " .. self.width .. "x" .. self.height .. "\n")

			for y = 0, self.height - 1 do
				for x = 0, self.width - 1 do
					if self:Get(x, y) == 0 then
						table.insert(out, ".")
					else
						table.insert(out, "█")
					end
				end

				table.insert(out, "\n")
			end

			return table.concat(out)
		end

		function Maze:Get(x: ref number, y: ref number)
			return self.grid[y * self.width + x]
		end

		function Maze:Set(x: ref number, y: ref number, v: ref (1 | 0))
			self.grid[y * self.width + x] = v
		end

		local function build(self: ref any, x: ref number, y: ref number)
			local r = math.random(0, 3)
			self:Set(x, y, 0)

			for i = 0, 3 do
				local d = (i + r) % 4
				local dx = 0
				local dy = 0

				if d == 0 then
					dx = 1
				elseif d == 1 then
					dx = -1
				elseif d == 2 then
					dy = 1
				else
					dy = -1
				end

				local nx = x + dx
				local ny = y + dy
				local nx2 = nx + dx
				local ny2 = ny + dy

				if self:Get(nx, ny) == 1 then
					if self:Get(nx2, ny2) == 1 then
						self:Set(nx, ny, 0)
						build(self, nx2, ny2)
					end
				end
			end
		end

		function Maze:Build(seed: ref number)
			math.randomseed(seed)
			build(self, 2, 2)
			self.grid[self.width + 2] = 0
			self.grid[(self.height - 2) * self.width + self.width - 3] = 0
		end

		local function constructor(_: ref any, width: ref number, height: ref number)
			local self = setmetatable({width = width, height = height, grid = {}}, Maze)

			for y = 0, height - 1 do
				for x = 0, width - 1 do
					self.grid[y * width + x] = 1
				end

				self.grid[y * width + 0] = 0
				self.grid[y * width + width - 1] = 0
			end

			for x = 0, width - 1 do
				self.grid[0 * width + x] = 0
				self.grid[(height - 1) * width + x] = 0
			end

			return self
		end

		setmetatable(Maze, {__call = constructor})

		§analyzer.enable_random_functions = true

		local maze = Maze(13, 13)
		maze:Build(3)
		local str = maze:__tostring()

		if str:find("Maze 13x13", nil, true) == nil then
			error("Maze 13x13 not found")
		end

		if str:find(".█.█████████.", nil, true) == nil then
			error("start of maze not found")
		end

		if str:find(".█████████.█.", nil, true) == nil then
			error("end of maze not found")
		end

		§analyzer.enable_random_functions = false
	]==]
end)
