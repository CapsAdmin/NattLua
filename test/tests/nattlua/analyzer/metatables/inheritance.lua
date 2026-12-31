test("a type whose __index type function falls back to another type has the methods of both", function()
	pending[[
		local type IPlayer = {}
		local type IEntity = {}

		do
			type IEntity.@Name = "IEntity"
			type IEntity.@MetaTable = IEntity
			type IEntity.__index = IEntity

			type IEntity.IsVisible = function=(IEntity, target: IEntity)>(boolean)

			type IEntity.@Contract = IEntity
		end

		do
			type IPlayer.@Name = "IPlayer"
			type IPlayer.@MetaTable = IPlayer
			type IPlayer.__index = function(s, k)
				local val = rawget(IPlayer, k)
				if val ~= nil then
					return val
				end

				return rawget(IEntity, k)
			end

			type IPlayer.GetName = function=(IPlayer)>(string)

			type IPlayer.@Contract = IPlayer
		end

		local type Player = function=(entityIndex: number)>(IPlayer)


		do
			local ply = Player(1337)
			ply:GetName()
			attest.equal(ply:IsVisible(ply), _ as boolean)
		end
	]]
end)

test("two classes with __index functions that fall back to the same base class have its methods", function()
	analyze[[
		type Player = nil
		type Entity = nil
		type Enemy = nil


		local Entity = {}
		type Entity.@SelfArgument = {x = number, y = number, id = string}
		Entity.__index = Entity

		function Entity.New(x: number, y: number)
			local self: Entity.@SelfArgument = {x = x, y = y, id = tostring({})}
			setmetatable2(self, Entity)
			return self
		end

		function Entity:GetPosition(): (number, number)
			return self.x, self.y
		end

		function Entity:Move(dx: number, dy: number)
			self.x = self.x + dx
			self.y = self.y + dy
		end

		function Entity:GetID(): string
			return self.id
		end

		-- Player class deriving from Entity
		local Player = {}
		type Player.@SelfArgument = Entity.@SelfArgument & {
			health = number,
			name = string,
		}

		function Player:__index(key)
			if Player[key] ~= nil then return Player[key] end

			if Entity[key] ~= nil then return Entity[key] end
		end

		function Player.New(x: number, y: number, name: string)
			local self: Player.@SelfArgument = {x = x, y = y, id = tostring({}), health = 100, name = name}
			setmetatable2(self, Player)
			return self
		end

		function Player:GetHealth(): number
			return self.health
		end

		function Player:SetHealth(health: number)
			self.health = health
		end

		function Player:GetName(): string
			return self.name
		end

		-- Enemy class deriving from Entity
		local Enemy = {}
		type Enemy.@SelfArgument = Entity.@SelfArgument & {
			damage = number,
			enemy_type = string,
		}

		function Enemy:__index(key)
			if Enemy[key] ~= nil then return Enemy[key] end

			if Entity[key] ~= nil then return Entity[key] end
		end

		function Enemy.New(x: number, y: number, enemy_type: string)
			local self: Enemy.@SelfArgument = {x = x, y = y, id = tostring({}), damage = 10, enemy_type = enemy_type}
			setmetatable2(self, Enemy)
			return self
		end

		function Enemy:GetDamage(): number
			return self.damage
		end

		function Enemy:SetDamage(damage: number)
			self.damage = damage
		end

		function Enemy:GetEnemyType(): string
			return self.enemy_type
		end

		-- Example usage:
		do
			local player = Player.New(0, 0, "Hero")
			player:Move(5, 5)
			local enemy = Enemy.New(10, 10, "Goblin")
			enemy:Move(-2, 3)
			attest.equal(player:GetName(), _ as string) -- Hero
			attest.equal(player:GetHealth(), _ as number) -- 100
			attest.equal(player:GetID(), _ as string) -- unique id
			attest.equal(enemy:GetEnemyType(), _ as string) -- Goblin
			attest.equal(enemy:GetDamage(), _ as number) -- 10
			attest.equal(enemy:GetID(), _ as string) -- unique id
		end
	]]
end)

test("an object of a derived class has the methods of its own class and of the base class", function()
	analyze[[
		local Entity = {}
		Entity.__index = Entity

		function Entity.New(x: number, y: number)
			return setmetatable({x = x, y = y, id = tostring({})}, Entity)
		end

		function Entity:GetPosition(): (number, number)
			return self.x, self.y
		end

		function Entity:GetID(): string
			return self.id
		end

		local Player = {}
		Player.__index = Player
		setmetatable(Player, {__index = Entity})

		function Player.New(x: number, y: number, name: string)
			return setmetatable({x = x, y = y, id = tostring({}), health = 100 as number, name = name}, Player)
		end

		function Player:GetHealth(): number
			return self.health
		end

		function Player:GetName(): string
			return self.name
		end

		local player = Player.New(0, 0, "Hero")
		attest.equal(player:GetName(), _ as string)
		attest.equal(player:GetHealth(), _ as number)
		-- Player should also have Entity methods via __index chain
		attest.equal(player:GetID(), _ as string)
		local x, y = player:GetPosition()
		attest.equal(x, _ as number)
		attest.equal(y, _ as number)
	]]
end)

test("an object has the methods of all three classes in a chain of base classes", function()
	analyze[[
		local Base = {}
		Base.__index = Base

		function Base.New(id: string)
			return setmetatable({id = id}, Base)
		end

		function Base:GetID(): string
			return self.id
		end

		local Mid = {}
		Mid.__index = Mid
		setmetatable(Mid, {__index = Base})

		function Mid.New(id: string, level: number)
			return setmetatable({id = id, level = level}, Mid)
		end

		function Mid:GetLevel(): number
			return self.level
		end

		local Leaf = {}
		Leaf.__index = Leaf
		setmetatable(Leaf, {__index = Mid})

		function Leaf.New(id: string, level: number, name: string)
			return setmetatable({id = id, level = level, name = name}, Leaf)
		end

		function Leaf:GetName(): string
			return self.name
		end

		local leaf = Leaf.New("abc", 5, "test")
		attest.equal(leaf:GetName(), _ as string)
		attest.equal(leaf:GetLevel(), _ as number)
		attest.equal(leaf:GetID(), _ as string)
	]]
end)

test("a method of a derived class overrides the one of the base class", function()
	analyze[[
		local Base = {}
		Base.__index = Base

		function Base:Type()
			return "base"
		end

		local Child = {}
		Child.__index = Child
		setmetatable(Child, {__index = Base})

		function Child:Type()
			return "child"
		end

		local b = setmetatable({}, Base)
		local c = setmetatable({}, Child)
		attest.equal(b:Type(), "base")
		attest.equal(c:Type(), "child")
	]]
end)

test("a subclass that overrides a method with other parameters is still an instance of the base class", function()
	analyze[[
		local type ENTITY = {}
		type ENTITY.__index = ENTITY
		local type Entity = setmetatable<|{}, ENTITY|>
		local type PLAYER = setmetatable<|{}, {__index = ENTITY}|>
		type PLAYER.__index = PLAYER
		local type Player = setmetatable<|{}, PLAYER|>
		type ENTITY.Use = function=(Entity, Player)>(number)
		type PLAYER.Use = function=(Player, Entity)>(string)
		type PLAYER.Nick = function=(Player)>(string)

		local function take_entity(x: Entity) return x:Use(_ as Player) end
		local p = _ as Player
		attest.equal(p:Use(_ as Entity), _ as string)
		attest.equal(take_entity(p), _ as number)
		attest.subset_of<|Player, Entity|>
	]]
end)
