--ANALYZE
local setmetatable = _G.setmetatable
local debug_getinfo = _G.debug.getinfo
local formating = require("nattlua.other.formating")
local class = require("nattlua.other.class")
local callstack = require("nattlua.other.callstack")
local META = class.CreateTemplate("code")
--[[#type META.@Name = "Code"]]
-- what it is with ffi. Without it the same methods are of another table, which is not analyzed as LuaJIT has ffi
--[[#local type Bytes = ffi.new<|"struct { const uint8_t * bytes; }"|>.bytes]]
--[[#local type Chars = ffi.new<|"struct { const char * chars; }"|>.chars]]
--[[#local type Code = {
	Buffer = Bytes,
	BufferOffsetMinusOne = Bytes,
	BufferOffsetPlusOne = Bytes,
	buffer_len = number,
	Name = Chars,
	name_length = number,
	@MetaTable = META,
}]]
--[[#type META.@SelfArgument = Code]]

function META:LineCharToSubPos(line--[[#: number]], char--[[#: number]])
	return formating.LineCharToSubPosCached(self:GetString(), line, char)
end

function META:SubPosToLineChar(start--[[#: number]], stop--[[#: number]])
	return formating.SubPosToLineCharCached(self:GetString(), start, stop)
end

function META:BuildSourceCodePointMessage(
	msg--[[#: string]],
	start--[[#: number]],
	stop--[[#: number]],
	size--[[#: number]]
)
	return formating.BuildSourceCodePointMessage(self:GetString(), self:GetName(), msg, start, stop, size)
end

local has_ffi, ffi = pcall(require, "ffi")

if has_ffi then
	local ffi_string = ffi.string
	-- the strings the pointers of a code object point into, for as long as the code object is used, and the
	-- text of it as a string once it was asked for
	local refs = setmetatable({}--[[# as Map<|any, List<|string|>|>]], {__mode = "k"})

	function META:GetString()
		local ref = assert(refs[self])
		local str = ref[3]

		-- making the string again is comparing all of it with the string that it is, which is a lot for a
		-- large text that is asked for at every place that is pointed at in it
		if not str then
			str = ffi_string(self.BufferOffsetPlusOne, self.buffer_len)
			ref[3] = str
		end

		return str
	end

	function META:GetName()--[[#: string]]
		return ffi_string(self.Name, self.name_length)
	end

	function META:GetByteSize()
		return self.buffer_len
	end

	function META:GetStringSlice(start--[[#: number]], stop--[[#: number]])
		if start > self.buffer_len then return "" end

		return ffi_string(self.Buffer + start, (stop - start) + 1)
	end

	function META:GetByte(pos--[[#: number]])
		return self.Buffer[pos]
	end

	function META:FindNearest(str--[[#: string]], start--[[#: number]])
		local len = #str
		local first = str:byte(1)
		local buffer = self.Buffer

		-- only where the first byte is the same is the rest compared
		for i = start, self.buffer_len - len + 1 do
			if buffer[i] == first and self:IsStringSlice(i, str) then return i + len end
		end
	end

	function META:IsStringSlice(start--[[#: number]], str--[[#: string]])
		for i = 1, #str do
			if self.BufferOffsetMinusOne[start + i] ~= str:byte(i) then return false end
		end

		return true
	end

	function META:IsStringSlice2(start--[[#: number]], stop--[[#: number]], str--[[#: string]])
		if start > self.buffer_len then return str == "" end

		if stop - start + 1 ~= #str then return false end

		for i = 1, #str do
			if self.BufferOffsetMinusOne[start + i] ~= str:byte(i) then return false end
		end

		return true
	end

	local ctype

	function META.New(lua_code--[[#: string]], name--[[#: string | nil]])
		name = name or callstack.get_line(2) or "unknown name"
		local code = " " .. lua_code
		local self = ctype()
		self.Buffer = code
		self.buffer_len = #code
		self.Name = name
		self.name_length = #name
		--self.Buffer = self.Buffer + 1
		self.buffer_len = self.buffer_len - 1

		if lua_code:sub(1, 2) == "\xFE\xFF" then
			self.Buffer = self.Buffer + 2
			self.buffer_len = self.buffer_len - 2
		elseif lua_code:sub(1, 3) == "\xEF\xBB\xBF" then
			self.Buffer = self.Buffer + 3
			self.buffer_len = self.buffer_len - 3
		end

		self.BufferOffsetMinusOne = self.Buffer - 1
		self.BufferOffsetPlusOne = self.Buffer + 1
		refs[self] = {code, name}
		return self
	end

	ctype = ffi.metatype(
		ffi.typeof([[
			struct { 
				const uint8_t * Buffer; 
				const uint8_t * BufferOffsetMinusOne; 
				const uint8_t * BufferOffsetPlusOne; 
				uint32_t buffer_len; 
				const char * Name; 
				uint32_t name_length;
			}
			]]),
		META
	)
else
	--[[#type META.@SelfArgument = {
		Buffer = string,
		Name = string,
		@MetaTable = META,
	}]]

	function META:GetString()
		return self.Buffer
	end

	function META:GetName()--[[#: string]]
		return self.Name
	end

	function META:GetByteSize()
		return #self.Buffer
	end

	function META:GetStringSlice(start--[[#: number]], stop--[[#: number]])
		return self.Buffer:sub(start, stop)
	end

	function META:GetByte(pos--[[#: number]])
		return self.Buffer:byte(pos) or 0
	end

	function META:FindNearest(str--[[#: string]], start--[[#: number]])
		local _, pos = self.Buffer:find(str, start, true)

		if not pos then return nil end

		return pos + 1
	end

	if jit--[[# as boolean]] then
		-- this is faster in luajit than the else block
		function META:IsStringSlice(start--[[#: number]], str--[[#: string]])
			for i = 1, #str do
				local a = self.Buffer:byte(start + i - 1)
				local b = str:byte(i)

				if (a--[[# as number]]) ~= b then return false end
			end

			return true
		end
	else
		function META:IsStringSlice(start--[[#: number]], str--[[#: string]])
			return self.Buffer:sub(start, start + #str) == str
		end
	end

	function META:IsStringSlice2(start--[[#: number]], stop--[[#: number]], str--[[#: string]])
		return self.Buffer:sub(start, stop) == str
	end

	local function remove_bom_header(str--[[#: string]])--[[#: string]]
		if str:sub(1, 2) == "\xFE\xFF" then
			return str:sub(3)
		elseif str:sub(1, 3) == "\xEF\xBB\xBF" then
			return str:sub(4)
		end

		return str
	end

	function META.New(lua_code--[[#: string]], name--[[#: string | nil]])
		return META.NewObject(
			{
				Buffer = remove_bom_header(lua_code),
				Name = name or callstack.get_line(2) or "unknown name",
			},
			true
		)
	end
end

--[[#type META.Code = Code]]
return META
