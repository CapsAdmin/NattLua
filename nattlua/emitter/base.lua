local runtime_syntax = require("nattlua.syntax.runtime")
local characters = require("nattlua.syntax.characters")
local Code = require("nattlua.code").New
local Lexer = require("nattlua.lexer.lexer").New
local class = require("nattlua.other.class")
local node_results = require("nattlua.analyzer.base.node_results")
local print = _G.print
local error = _G.error
local debug = _G.debug
local tostring = _G.tostring
local pairs = _G.pairs
local table = _G.table
local ipairs = _G.ipairs
local assert = _G.assert
local type = _G.type
local pcall = _G.pcall
local setmetatable = _G.setmetatable
local B = string.byte

--[[#local type { Token } = import("~/nattlua/lexer/token.lua")]]

--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]

--[[#local type ParserConfig = import("~/nattlua/parser/config.nlua")]]
--[[#local type EmitterConfig = import("~/nattlua/emitter/config.nlua")]]
-- the config the emitter has is the one it was given with what it needs to have filled in
--[[#local type EmitterSettings = EmitterConfig & {
	max_argument_length = number,
	max_line_length = number,
}]]
return function()
	local META = class.CreateTemplate("emitter")
	--[[#type META.@Name = "Emitter"]]
	--[[#type META.@SelfArgument = {}]]
	--[[#type META.@SelfArgument.toggled_indents = false | Map<|string, true|>]]
	--[[#type META.@SelfArgument.last_indent_index = false | number]]
	--[[#type META.@SelfArgument.level = number]]
	--[[#type META.@SelfArgument.out = List<|string|>]]
	--[[#type META.@SelfArgument.i = number]]
	--[[#type META.@SelfArgument.config = EmitterSettings]]
	--[[#type META.@SelfArgument.last_non_space_index = false | number]]
	--[[#type META.@SelfArgument.last_newline_index = false | number]]
	--[[#type META.@SelfArgument.force_newlines = List<|boolean|>]]
	--[[#type META.@SelfArgument.during_comment_type = false | number]]
	-- where the --[[# that was written last is, in out
	--[[#type META.@SelfArgument.comment_type_opener = false | number]]
	--[[#type META.@SelfArgument.is_call_expression = boolean]]
	--[[#type META.@SelfArgument.inside_call_expression = boolean]]
	--[[#type META.@SelfArgument.OnEmitStatement = false | Function]]
	--[[#type META.@SelfArgument.loop_nodes = false | List<|Node|>]]
	--[[#type META.@SelfArgument.tracking_indents = false | Map<|string, List<|{info = any, level = number}|>|>]]
	--[[#type META.@SelfArgument.done = false | Map<|string, true|>]]
	-- the analyzer that analyzed what is emitted, the types of the nodes are emitted from it
	--[[#type META.@SelfArgument.analyzer = false | any]]
	--[[#type META.@SelfArgument.pre_toggle_level = nil | number]]
	--[[#type META.@SelfArgument.emitting_function_signature = boolean | nil]]
	--[[#type META.@SelfArgument.measuring_flat = boolean | nil]]
	--[[#type META.@SelfArgument.flat_lengths = Map<|Node, number|> | nil]]
	-- the nodes in flat_lengths that have a line comment before their first token
	--[[#type META.@SelfArgument.leading_line_comments = Map<|Node, true|> | nil]]

	do
		local no_types = {}

		function META:GetAssociatedTypes(node--[[#: Node | Token]])--[[#: List<|any|>]]
			if not self.analyzer then return no_types end

			return node_results.GetAssociatedTypes(self.analyzer, node)
		end

		function META:GetLastAssociatedType(node--[[#: Node]])--[[#: any]]
			if not self.analyzer then return nil end

			return node_results.GetLastAssociatedType(self.analyzer, node)
		end
	end

	do -- internal
		function META:IsNodeUnused(node--[[#: Node | Token]])
			if not self.config.remove_unused then return false end

			local has_upvalue = false

			for _, typ in ipairs(self:GetAssociatedTypes(node)) do
				if type(typ) == "table" and typ.Type == "upvalue" then
					has_upvalue = true

					if
						typ.RuntimeUseCount > 0 or
						typ:GetUseCount() > 0 or
						typ:GetKey() == "_" or
						typ:GetKey() == "..."
					then
						return false
					end
				end
			end

			return has_upvalue
		end

		function META:IsUnused(node--[[#: Node]])
			if not self.config.remove_unused then return false end

			if node.Type == "statement_expression" then
				local expr = node.value

				if expr.Type == "expression_postfix_call" then
					if
						expr.import_expression or
						expr.require_expression or
						(
							expr.left.Type == "expression_value" and
							expr.left.value:GetValueString() == "require"
						)
					then
						return self:IsNodeUnused(expr.left)
					end
				end
			elseif node.Type == "statement_local_assignment" then
				local all_unused = true

				for _, left in ipairs(node.left) do
					if not self:IsNodeUnused(left) then
						all_unused = false

						break
					end
				end

				if all_unused then
					if node.right then
						for _, expr in ipairs(node.right) do
							local is_safe = expr.Type == "expression_value" or
								(
									expr.Type == "expression_postfix_call" and
									(
										expr.import_expression or
										expr.require_expression or
										(
											expr.left.Type == "expression_value" and
											expr.left.value:GetValueString() == "require"
										)
									)
								)

							if not is_safe and expr.Type == "expression_binary_operator" then
								is_safe = true
							end

							if not is_safe then return false end
						end
					end

					return true
				end

				return false
			elseif
				node.Type == "statement_local_function" or
				node.Type == "statement_local_analyzer_function" or
				node.Type == "statement_local_type_function"
			then
				return self:IsNodeUnused(node:GetToken("identifier"))
			end

			return false
		end

		function META:Whitespace(str--[[#: string]], force--[[#: boolean | nil]])
			if self.config.pretty_print == nil and not force then return end

			if str == "\t" then
				if self.config.no_newlines then
					self:Emit(" ")
				else
					self:Emit(("\t"):rep(self.level))
					self.last_indent_index = #self.out
				end
			elseif str == " " then
				self:Emit(" ")
			elseif str == "\n" then
				self:Emit(self.config.no_newlines and " " or "\n")
				self.last_newline_index = #self.out
			else
				error("unknown whitespace " .. ("%q"):format(str))
			end
		end

		function META:Emit(str--[[#: string]])
			if str == "" then return end

			self.out[self.i] = str
			self.i = self.i + 1
		end

		function META:EmitNonSpace(str--[[#: string]])
			self:Emit(str)
			self.last_non_space_index = #self.out
		end

		function META:EmitSpace(str--[[#: string]])
			self:Emit(str)
		end

		function META:Indent()
			self.level = self.level + 1
		end

		function META:Outdent()
			self.level = self.level - 1
		end

		function META:GetPrevChar()
			local prev = self.out[self.i - 1]
			local char = prev and prev:sub(-1)
			return char and char:byte() or 0
		end

		function META:EmitWhitespace(token--[[#: Token]])
			if self.config.pretty_print == true and token.type == "space" then
				return
			end

			self:EmitToken(token)

			if token.type ~= "space" then
				self:Whitespace("\n")
				self:Whitespace("\t")
			end
		end

		function META:ShouldEmitComment(token--[[#: Token]])
			local strip = self.config.strip_comments

			if not strip then return true end

			if token.type ~= "line_comment" and token.type ~= "multiline_comment" then
				return true
			end

			if type(strip) == "table" then
				local str = token:GetValueString()

				for _, pattern in ipairs(strip) do
					if str:find(pattern) then return true end
				end
			end

			return false
		end

		function META:RemoveIndentFromLastIndentLine()--[[#: nil]]
			local index = self.last_indent_index
			local line = index and self.out[index]

			if index and line then self.out[index] = line:sub(2) end
		end

		-- --[[# and not the ]] that closes one, which are both whitespace
		local function is_opening_escape(token--[[#: Token]])
			return token.type == "comment_escape" and token:GetValueString():sub(1, 2) == "--"
		end

		function META:EmitToken(token--[[#: Token]], translate--[[#: any]])
			if
				self.config.extra_indent and
				self.config.pretty_print == true and
				self.inside_call_expression
			then
				local tracking = self.tracking_indents or {}
				self.tracking_indents = tracking

				if type(self.config.extra_indent[token:GetValueString()]) == "table" then
					self:Indent()
					local info = self.config.extra_indent[token:GetValueString()]--[[# as {to = string | Map<|string, any|>}]]

					if type(info.to) == "table" then
						for to in pairs(info.to) do
							local indents = tracking[to] or {}
							tracking[to] = indents
							table.insert(indents, {info = info, level = self.level})
						end
					else
						local indents = tracking[info.to] or {}
						tracking[info.to] = indents
						table.insert(indents, {info = info, level = self.level})
					end
				elseif tracking[token:GetValueString()] then
					for _, info in ipairs(assert(tracking[token:GetValueString()])) do
						if info.level == self.level or info.level == self.pre_toggle_level then
							self:Outdent()
							self:RemoveIndentFromLastIndentLine()

							if self.toggled_indents then
								self:Outdent()
								self.toggled_indents = {}
								self:RemoveIndentFromLastIndentLine()
							end

							break
						end
					end
				end

				if self.config.extra_indent[token:GetValueString()] == "toggle" then
					local toggled = self.toggled_indents or {}--[[# as Map<|string, true|>]]
					self.toggled_indents = toggled

					if not toggled[token:GetValueString()] then
						toggled[token:GetValueString()] = true
						self.pre_toggle_level = self.level
						self:Indent()
					else
						self:RemoveIndentFromLastIndentLine()
					end
				end
			end

			if token:HasWhitespace() then
				local whitespace = token:GetWhitespace()
				-- the comments above a --[[# are whitespace of the first token in it, so a --[[# that was just written is
				-- taken back, and written again where the one of the source is
				local reopen = false

				if self.comment_type_opener == self.i - 1 then
					local has_comment = false

					for _, wtoken in ipairs(whitespace) do
						if wtoken.type == "line_comment" or wtoken.type == "multiline_comment" then
							has_comment = true
						elseif is_opening_escape(wtoken) then
							if has_comment then
								reopen = true
								self.i = self.i - 1
							end

							break
						end
					end
				end

				if self.config.pretty_print == true then
					do
						for i, wtoken in ipairs(whitespace) do
							if not self:ShouldEmitComment(wtoken) then

							elseif reopen and is_opening_escape(wtoken) then
								reopen = false
								self:EmitNonSpace("--[[#")
								self.comment_type_opener = self.i - 1
							elseif wtoken.type == "line_comment" then
								local start = i

								for i = self.i - 1, 1, -1 do
									local val = assert(self.out[i])

									if not val:find("^%s+") then
										local found_newline = false

										for i = start - 1, 1, -1 do
											local before = whitespace[i]--[[# as Token]]

											if before.type == "multiline_comment" then break end

											if before:GetValueString():find("\n") then
												found_newline = true

												break
											end
										end

										if not found_newline then
											self.i = i + 1
											self:Emit(" ")
										elseif i == self.i - 1 and i ~= self.comment_type_opener then
											-- it is after code on the same line, so it looks like the case above the next time
											self:Emit(" ")
										end

										break
									end
								end

								self:EmitToken(wtoken)

								if whitespace[i + 1] then
									self:Whitespace("\n")
									self:Whitespace("\t")
								end
							elseif wtoken.type == "multiline_comment" then
								self:EmitToken(wtoken)

								if whitespace[i + 1] then
									self:Whitespace("\n")
									self:Whitespace("\t")
								end
							end
						end
					end
				else
					for _, wtoken in ipairs(whitespace) do
						if reopen and is_opening_escape(wtoken) then
							reopen = false
							self:EmitNonSpace("--[[#")
							self.comment_type_opener = self.i - 1
						elseif wtoken.type ~= "comment_escape" and self:ShouldEmitComment(wtoken) then
							self:EmitWhitespace(wtoken)
						end
					end
				end
			end

			translate = self:TranslateToken(token) or translate

			if translate then
				if type(translate) == "table" then
					self:Emit(translate[token:GetValueString()] or token:GetValueString())
				elseif type(translate) == "function" then
					self:Emit(translate(token:GetValueString()))
				elseif translate ~= "" then
					self:Emit(translate)
				end
			else
				self:Emit(token:GetValueString())
			end

			if
				token.type ~= "line_comment" and
				token.type ~= "multiline_comment" and
				token.type ~= "space"
			then
				self.last_non_space_index = #self.out
			end
		end

		function META:Initialize()
			self.level = 0
			self.out = {}
			self.i = 1
		end

		function META:Concat()
			return table.concat(self.out)
		end

		do
			function META:PushLoop(node--[[#: Node]])
				self.loop_nodes = self.loop_nodes or {}
				table.insert(self.loop_nodes, node)
			end

			function META:PopLoop()
				table.remove(assert(self.loop_nodes))
			end

			function META:GetLoopNode()
				if self.loop_nodes then return self.loop_nodes[#self.loop_nodes] end

				return nil
			end
		end
	end

	do -- newline breaking
		do
			function META:PushForcedLineBreaking(b--[[#: boolean]])
				table.insert(self.force_newlines, b)
			end

			function META:PopForcedLineBreaking()
				table.remove(self.force_newlines)
			end

			function META:IsLineBreaking()
				return self.force_newlines[#self.force_newlines]
			end
		end

		-- how long a node is when it is emitted on one line, which is only about the node and not about how
		-- it was written, so that the code that is emitted is the same when it is emitted again
		function META:GetFlatLength(node--[[#: Node]])--[[#: number]]
			local cache = self.flat_lengths or {}
			self.flat_lengths = cache
			local cached = cache[node]

			if cached then return cached end

			local text = self:EmitOnOneLine(node)
			local length = node:GetLength()

			-- a line break and the indent after it is a space
			if text then
				length = #text:gsub("%s*\n%s*", " ")
				local _, dashes = text:find("^%s*%-%-")

				while dashes do
					local _, stop = text:find("^%[(=*)%[.-%]%1%]", dashes + 1)

					if not stop then
						local commented = self.leading_line_comments or {}
						self.leading_line_comments = commented
						commented[node] = true

						break
					end

					_, dashes = text:find("^%s*%-%-", stop + 1)
				end
			end

			cache[node] = length
			return length
		end

		-- the rest of the line is the comment, so the list has to continue on the next one
		function META:HasLeadingLineComment(tbl--[[#: List<|Node|>]])--[[#: boolean]]
			if self.config.pretty_print ~= true or self.measuring_flat then return false end

			local first = tbl[1]

			if not first then return false end

			-- the name of a: number is not in the flat length
			if first.identifier then
				if first.identifier:HasWhitespace() then
					for _, wtoken in ipairs(first.identifier:GetWhitespace()) do
						if wtoken.type == "line_comment" and self:ShouldEmitComment(wtoken) then
							return true
						end
					end
				end

				return false
			end

			self:GetFlatLength(first)
			local commented = self.leading_line_comments
			return commented ~= nil and commented[first] == true
		end

		-- what a node is emitted as, on one line and without changing what is emitted, or nil if it can not
		function META:EmitOnOneLine(node--[[#: Node]])--[[#: string | nil]]
			local saved = {
				out = self.out,
				i = self.i,
				level = self.level,
				force_newlines = self.force_newlines,
				last_non_space_index = self.last_non_space_index,
				last_indent_index = self.last_indent_index,
				last_newline_index = self.last_newline_index,
				tracking_indents = self.tracking_indents,
				toggled_indents = self.toggled_indents,
				inside_call_expression = self.inside_call_expression,
				is_call_expression = self.is_call_expression,
				OnEmitStatement = self.OnEmitStatement,
				pre_toggle_level = self.pre_toggle_level,
				emitting_function_signature = self.emitting_function_signature,
				during_comment_type = self.during_comment_type,
				comment_type_opener = self.comment_type_opener,
				done = self.done,
				loop_nodes = self.loop_nodes,
				measuring_flat = self.measuring_flat,
			}
			self.out = {}
			self.i = 1
			self.force_newlines = {}
			self.OnEmitStatement = false
			self.measuring_flat = true

			if self.done then
				local done = {}

				for k, v in pairs(self.done) do
					done[k] = v
				end

				self.done = done
			end

			local ok = (
				pcall(function()
					if node.Type:sub(1, 10) == "statement_" then
						self:EmitStatement(node)
					elseif node.Type == "sub_statement_table_expression_value" then
						self:EmitTableExpressionValue(node)
					elseif node.Type == "sub_statement_table_index_value" then
						if node.spread then error("not measured") end

						self:EmitExpression(assert(node.value_expression))
					else
						self:EmitExpression(node)
					end
				end)
			)--[[# as boolean]]
			local text = self:Concat()

			self.out = saved.out
			self.i = saved.i
			self.level = saved.level
			self.force_newlines = saved.force_newlines
			self.last_non_space_index = saved.last_non_space_index
			self.last_indent_index = saved.last_indent_index
			self.last_newline_index = saved.last_newline_index
			self.tracking_indents = saved.tracking_indents
			self.toggled_indents = saved.toggled_indents
			self.inside_call_expression = saved.inside_call_expression
			self.is_call_expression = saved.is_call_expression
			self.OnEmitStatement = saved.OnEmitStatement
			self.pre_toggle_level = saved.pre_toggle_level
			self.emitting_function_signature = saved.emitting_function_signature
			self.during_comment_type = saved.during_comment_type
			self.comment_type_opener = saved.comment_type_opener
			self.done = saved.done
			self.loop_nodes = saved.loop_nodes
			self.measuring_flat = saved.measuring_flat

			if not ok then return nil end

			return text
		end

		function META:ShouldLineBreakNode(node--[[#: Node]])--[[#: boolean]]
			if self.config.pretty_print ~= true then return false end

			if self.measuring_flat then return false end

			if node.Type == "expression_table" or node.Type == "expression_type_table" then
				for _, exp in ipairs(node.children) do
					if exp.value_expression and exp.value_expression.Type == "expression_function" then
						return true
					end
				end

				if #node.children > 0 and #node.children == #node:GetToken("separators") then
					return true
				end
			end

			if node.Type == "expression_function" then return #node.statements > 1 end

			if node.Type == "statement_if" then
				for i = 1, #node.statements do
					if #node.statements[i] > 1 then return true end
				end
			end

			return self:GetFlatLength(node) > self.config.max_line_length
		end

		function META:EmitLineBreakableExpression(node--[[#: Node]])
			local newlines = self:ShouldLineBreakNode(node)

			if newlines then
				self:Indent()
				self:Whitespace("\n")
				self:Whitespace("\t")
			else
				self:Whitespace(" ")
			end

			self:PushForcedLineBreaking(newlines)
			self:EmitExpression(node)
			self:PopForcedLineBreaking()

			if newlines then
				self:Outdent()
				self:Whitespace("\n")
				self:Whitespace("\t")
			else
				self:Whitespace(" ")
			end
		end

		function META:EmitLineBreakableList(tbl--[[#: List<|Node|>]], func--[[#: Function]])
			local newline = self:ShouldBreakExpressionList(tbl)
			self:PushForcedLineBreaking(newline)

			if newline then
				self:Indent()
				self:Whitespace("\n")
				self:Whitespace("\t")
			end

			func(self, tbl)

			if newline then
				self:Outdent()
				self:Whitespace("\n")
				self:Whitespace("\t")
			end

			self:PopForcedLineBreaking()
		end

		function META:EmitExpressionList(tbl)
			self:EmitNodeList(tbl, self.EmitExpression)
		end

		function META:EmitIdentifierList(tbl)
			self:EmitNodeList(tbl, self.EmitIdentifier)
		end
	end

	local function encapsulate_module(content--[[#: string]], name--[[#: string]], method)
		if method == "loadstring" then
			local len = 6

			content:gsub("%[[=]*%[", function(s)
				len = math.max(len, #s - 2)
			end)

			local eq = ("="):rep(len + 1)
			return "assert((loadstring or load)([" .. eq .. "[ return " .. content .. " ]" .. eq .. "], '" .. name .. "'))()"
		end

		return content
	end

	function META:BuildCode(block)
		local statements = block.statements
		local first_statement = statements and statements[1]
		local has_leading_shebang = first_statement and first_statement.Type == "statement_shebang"

		if has_leading_shebang then
			self:EmitStatement(first_statement)

			if statements[2] or (block.imports and not self.config.skip_import) then
				self:Whitespace("\n")
			end
		end

		if block.imports and not self.config.skip_import then
			self.done = {}
			self:EmitNonSpace("_G.IMPORTS = _G.IMPORTS or {}\n")
			self:EmitNonSpace("local package = package or {}\n")
			self:EmitNonSpace("package.preload = package.preload or {}\n")
			self:EmitNonSpace("package.loaded = package.loaded or {}\n")
		end

		-- the code of a data import is analyzed when it is loaded, like the definitions in a bundle, and it only
		-- needs IMPORTS and package. What the bundle needs to fall back to import and require is in the bundle
		if block.imports and not self.config.skip_import and not self.config.inside_data_import then
			self:EmitNonSpace("local __NATTLUA_GETMETATABLE = getmetatable\n")
			self:EmitNonSpace("local __NATTLUA_SETMETATABLE = setmetatable\n")
			self:EmitNonSpace("local __NATTLUA_RAWGET = rawget\n")
			self:EmitNonSpace("local __NATTLUA_REQUIRE = require\n")
			self:EmitNonSpace("local __NATTLUA_TYPE = type\n")
			self:EmitNonSpace("local __NATTLUA_IMPORT = import\n")
			self:EmitNonSpace(
				"local function __NATTLUA_GET_IMPORT_CACHE() return import and import.loaded end\n"
			)
			self:EmitNonSpace(
				"local function __NATTLUA_CALL_IMPORT_FALLBACK(key--[[#: any]], ...--[[#: ...any]]) if __NATTLUA_IMPORT ~= nil then if __NATTLUA_TYPE(__NATTLUA_IMPORT) == 'table' then local mt = __NATTLUA_GETMETATABLE(__NATTLUA_IMPORT) if mt and mt.__call then return mt.__call(__NATTLUA_IMPORT, key, ...) end else return __NATTLUA_IMPORT(key, ...) end end return __NATTLUA_REQUIRE(key) end\n"
			)
			self:EmitNonSpace(
				"if __NATTLUA_TYPE(__NATTLUA_IMPORT) ~= 'table' or not __NATTLUA_RAWGET(__NATTLUA_IMPORT, '__nattlua_bundle_bridge') then local __NATTLUA_IMPORT_PROXY = {loaded = __NATTLUA_TYPE(__NATTLUA_IMPORT) == 'table' and (__NATTLUA_IMPORT.loaded or {}) or {}, __nattlua_bundle_bridge = true} if __NATTLUA_TYPE(__NATTLUA_IMPORT) == 'table' and __NATTLUA_IMPORT.loaded == nil then __NATTLUA_IMPORT.loaded = __NATTLUA_IMPORT_PROXY.loaded end import = __NATTLUA_SETMETATABLE(__NATTLUA_IMPORT_PROXY, {__index = __NATTLUA_TYPE(__NATTLUA_IMPORT) == 'table' and __NATTLUA_IMPORT or nil, __newindex = __NATTLUA_TYPE(__NATTLUA_IMPORT) == 'table' and __NATTLUA_IMPORT or nil, __call = function(_, key--[[#: any]], ...--[[#: ...any]]) local loader = __NATTLUA_RAWGET(IMPORTS, key) if loader ~= nil then return loader(key, ...) end return __NATTLUA_CALL_IMPORT_FALLBACK(key, ...) end}) end\n"
			)
			self:EmitNonSpace(
				"if not __NATTLUA_GETMETATABLE(IMPORTS) then __NATTLUA_SETMETATABLE(IMPORTS, {__index = function(_, key--[[#: any]]) return function(...--[[#: ...any]]) return __NATTLUA_REQUIRE(key) end end}) end\n"
			)
		end

		if block.imports and not self.config.skip_import then
			local done = assert(self.done)

			for _, node in ipairs(block.imports) do
				-- the parser sets both when it finds the import
				local key, path = assert(node.key), assert(node.path)
				local called = assert(node.left.value).value

				-- an import only the types use is not run, and its code is not emitted
				if
					not done[key] and
					not (
						node.environment == "typesystem" and
						self.config.omit_invalid_code
					)
				then
					if node.data then
						self:Emit(
							"IMPORTS['" .. key .. "'] = function(...--[[#: ...any]]) return [===" .. "===[ " .. node.data .. " ]===" .. "===] end\n"
						)
					else
						-- ugly way of dealing with recursive import
						local root = node.RootStatement

						if root and root.Type ~= "statement_root" then root = root.RootStatement end

						if root then
							-- a module is emitted like the file that imports it, on lines of its own as a line comment
							-- in it would end the code after it
							local render_config = {}

							for k, v in pairs(self.config) do
								render_config[k] = v
							end

							render_config.no_newlines = self.config.no_newlines or false
							local content = (root--[[# as Node]]):Render(render_config)

							if content:sub(1, 1) == "#" then content = "--" .. content end

							-- a line comment at the end of it would end what is emitted after it too
							if not render_config.no_newlines then content = content .. "\n" end

							if called == "loadfile" then
								self:Emit(
									"IMPORTS['" .. key .. "'] = " .. encapsulate_module(
											"function(...--[[#: ...any]]) " .. content .. " end",
											"@" .. path,
											self.config.module_encapsulation_method
										) .. "\n"
								)
							elseif called == "require" then
								local preload = ""

								if not key:find("/", 1, true) then
									preload = " package.preload[\"" .. key .. "\"] = IMPORTS[\"" .. key .. "\"]"
								end

								self:Emit(
									"do local __HAS_RUN = false IMPORTS[\"" .. key .. "\"] = function(...--[[#: ...any]]) local __M = package.loaded[\"" .. key .. "\"]; if __HAS_RUN and __M ~= nil then return __M end __HAS_RUN = true __M = (" .. encapsulate_module(
											"function(...--[[#: ...any]]) " .. content .. " end",
											"@" .. path,
											self.config.module_encapsulation_method
										) .. ")(...); if __M ~= nil then package.loaded[\"" .. key .. "\"] = __M elseif package.loaded[\"" .. key .. "\"] == nil then package.loaded[\"" .. key .. "\"] = true end return package.loaded[\"" .. key .. "\"] end" .. preload .. " end\n"
								)
							elseif self.config.inside_data_import then
								self:Emit("IMPORTS['" .. key .. "'] = function(...--[[#: ...any]]) " .. content .. " end\n")
							elseif node.cache_imports_like_require then
								self:Emit(
									"do local __HAS_RUN = false local __M IMPORTS['" .. key .. "'] = function(...--[[#: ...any]]) local __CACHE = __NATTLUA_GET_IMPORT_CACHE() if __CACHE and __CACHE['" .. key .. "'] ~= nil then __M = __CACHE['" .. key .. "'] __HAS_RUN = true return __M end if __HAS_RUN then return __M end __HAS_RUN = true __M = (" .. encapsulate_module(
											"function(...--[[#: ...any]]) " .. content .. " end",
											"@" .. path,
											self.config.module_encapsulation_method
										) .. ")(... ) __CACHE = __NATTLUA_GET_IMPORT_CACHE() if __CACHE and __CACHE['" .. key .. "'] ~= nil then __M = __CACHE['" .. key .. "'] elseif __CACHE and __M ~= nil then __CACHE['" .. key .. "'] = __M end return __M end end\n"
								)
							else
								self:Emit(
									"IMPORTS['" .. key .. "'] = " .. encapsulate_module(
											"function(...--[[#: ...any]]) " .. content .. " end",
											"@" .. path,
											self.config.module_encapsulation_method
										) .. "\n"
								)
							end
						end
					end

					done[key] = true
				end
			end

			-- the bundle of nattlua itself is loaded with require("nattlua")
			if done["nattlua.init"] then
				self:EmitNonSpace(
					"package.preload[\"nattlua\"] = package.preload[\"nattlua\"] or IMPORTS[\"nattlua.init\"]\n"
				)
			end
		end

		if has_leading_shebang then
			local remaining = {}

			for i = 2, #statements do
				remaining[#remaining + 1] = statements[i]
			end

			self:EmitStatements(remaining)
		else
			self:EmitStatements(statements)
		end

		local str = self:Concat()

		if self.config.trailing_newline and str:find("\n", nil, true) then
			if str:sub(#str, #str) ~= "\n" then str = str .. "\n" end
		end

		return str
	end

	function META:OptionalWhitespace()
		if self.config.pretty_print == nil then return end

		if
			characters.IsLetter(self:GetPrevChar()) or
			characters.IsNumber(self:GetPrevChar())
		then
			self:EmitSpace(" ")
		end
	end

	do
		local function escape_string(str--[[#: string]], quote--[[#: string]])
			local new_str = {}

			for i = 1, #str do
				local c = str:sub(i, i)

				if c == quote then
					local escape_length = 0

					for i = i - 1, 1, -1 do
						if str:sub(i, i) == "\\" then
							escape_length = escape_length + 1
						else
							break
						end
					end

					if escape_length % 2 == 0 then
						new_str[i] = "\\" .. c
					else
						new_str[i] = c
					end
				else
					new_str[i] = c
				end
			end

			return table.concat(new_str)
		end

		function META:EmitStringToken(token--[[#: Token]])
			if self.config.string_quote then
				local current = token:GetValueString():sub(1, 1)
				local target = self.config.string_quote

				if current == "\"" or current == "'" then
					local contents = escape_string(token:GetValueString():sub(2, -2), target)
					self:EmitToken(token, target .. contents .. target)
					return
				end
			end

			local needs_space = token:GetValueString():sub(1, 1) == "[" and self:GetPrevChar() == B("[")

			if needs_space then self:Whitespace(" ") end

			self:EmitToken(token)

			if needs_space then self:Whitespace(" ") end
		end
	end

	function META:EmitNumberToken(token--[[#: Token]])
		self:EmitToken(token)
	end

	function META:EmitFunctionSignature(node--[[#: Nodes["expression_function_signature"] ]])
		self.emitting_function_signature = true
		self:EmitToken(node:GetToken("function"))
		self:EmitToken(node:GetToken("="))
		self:EmitToken(node:GetToken("arguments("))
		self:EmitLineBreakableList(node.identifiers, self.EmitIdentifierList)
		self:EmitToken(node:GetToken("arguments)"))
		self:EmitToken(node:GetToken(">"))
		self:EmitToken(node:GetToken("return("))
		self:EmitLineBreakableList(node.return_types, self.EmitExpressionList)
		self:EmitToken(node:GetToken("return)"))
		self.emitting_function_signature = false
	end

	function META:EmitExpression(node--[[#: Node]])
		local emitted_invalid_code = false
		local newlines = self:IsLineBreaking()

		if self.emitting_function_signature then self:EmitModifiers(node) end

		local caret = node:GetToken("^")

		if caret then self:EmitToken(caret) end

		local parens = node:GetToken("wrap(")

		if parens then
			for i = #parens, 1, -1 do
				self:EmitToken(parens[i])
			end

			if newlines then
				self:Indent()
				self:Whitespace("\n")
				self:Whitespace("\t")
			end
		end

		if node.Type == "expression_lsx" then
			if self.config.transpile_extensions then
				self:EmitTranspiledLSXExpression(node)
			else
				self:EmitLSXExpression(node)
			end
		elseif node.Type == "expression_binary_operator" then
			self:EmitBinaryOperator(node)
		elseif node.Type == "expression_function" then
			self:EmitAnonymousFunction(node)
		elseif node.Type == "expression_short_function" then
			self:EmitShortFunction(node)
		elseif node.Type == "expression_ternary" then
			self:EmitTernary(node)
		elseif node.Type == "expression_analyzer_function" then
			emitted_invalid_code = self:EmitInvalidLuaCode("EmitAnalyzerFunction", node)
		elseif node.Type == "expression_table" then
			self:EmitTable(node)
		elseif node.Type == "expression_prefix_operator" then
			self:EmitPrefixOperator(node)
		elseif node.Type == "expression_postfix_operator" then
			self:EmitPostfixOperator(node)
		elseif node.Type == "expression_postfix_call" then
			if node.import_expression then
				if not node.path or node.type_call then
					emitted_invalid_code = self:EmitInvalidLuaCode("EmitImportExpression", node)
				else
					self:EmitImportExpression(node)
				end
			elseif node.require_expression then
				self:EmitImportExpression(node)
			elseif node.expressions_typesystem then
				self:EmitCall(node)
			elseif node.type_call then
				emitted_invalid_code = self:EmitInvalidLuaCode("EmitCall", node)
			else
				self:EmitCall(node)
			end
		elseif node.Type == "expression_postfix_expression_index" then
			self:EmitExpressionIndex(node)
		elseif node.Type == "expression_value" then
			if node.value.type == "string" then
				self:EmitStringToken(node.value)
			elseif node.value.type == "number" then
				self:EmitNumberToken(node.value)
			else
				self:EmitToken(node.value)
			end
		elseif node.Type == "expression_type_table" then
			self:EmitTableType(node)
		elseif node.Type == "sub_statement_table_expression_value" then
			self:EmitTableExpressionValue(node)
		elseif node.Type == "sub_statement_table_key_value" then
			self:EmitTableKeyValue(node)
		elseif node.Type == "expression_empty_union" then
			self:EmitEmptyUnion(node)
		elseif node.Type == "expression_tuple" then
			self:EmitTuple(node)
		elseif node.Type == "expression_type_function" then
			emitted_invalid_code = self:EmitInvalidLuaCode("EmitTypeFunction", node)
		elseif node.Type == "expression_function_signature" then
			emitted_invalid_code = self:EmitInvalidLuaCode("EmitFunctionSignature", node)
		elseif node.Type == "expression_vararg" then
			self:EmitVararg(node)
		elseif node.Type == "expression_dollar_sign" then
			self:EmitToken(node:GetToken("$"))
		elseif node.Type == "expression_error" then

		else
			error("unhandled expression " .. node.Type)
		end

		local close_parens = node:GetToken("wrap)")

		if close_parens and newlines then
			self:Outdent()
			self:Whitespace("\n")
			self:Whitespace("\t")
		end

		-- the : of a ternary is not a type annotation
		local colon_token = node.Type ~= "expression_ternary" and node:GetToken(":")

		local as_token = node:GetToken("as")

		if not close_parens then
			if self.config.type_annotations and colon_token then
				self:EmitInvalidLuaCode("EmitColonAnnotationExpression", node)
			end

			if self.config.type_annotations and as_token then
				self:EmitInvalidLuaCode("EmitAsAnnotationExpression", node)
			end
		else
			local colon_expression = false
			local as_expression = false

			for _, token in ipairs(close_parens) do
				if not colon_expression then
					if
						self.config.type_annotations and
						colon_token and
						colon_token.stop < token.start
					then
						self:EmitInvalidLuaCode("EmitColonAnnotationExpression", node)
						colon_expression = true
					end
				end

				if not as_expression then
					if
						self.config.type_annotations and
						as_token and
						as_token.stop < token.start
					then
						self:EmitInvalidLuaCode("EmitAsAnnotationExpression", node)
						as_expression = true
					end
				end

				self:EmitToken(token)
			end

			if not colon_expression then
				if self.config.type_annotations and colon_token then
					self:EmitInvalidLuaCode("EmitColonAnnotationExpression", node)
				end
			end

			if not as_expression then
				if self.config.type_annotations and node:GetToken("as") then
					self:EmitInvalidLuaCode("EmitAsAnnotationExpression", node)
				end
			end
		end

		if
			emitted_invalid_code and
			not self.is_call_expression and
			(
				self.config.comment_type_annotations or
				self.config.omit_invalid_code
			)
		then
			self:EmitNonSpace("nil")
		end
	end

	function META:EmitVarargTuple(node--[[#: Node]])
		self:Emit(tostring(self:GetLastAssociatedType(node)))
	end

	function META:EmitExpressionIndex(node--[[#: Nodes["expression_postfix_expression_index"] ]])
		self:EmitExpression(node.left)

		if node.safe_navigation then self:EmitToken(assert(node.value)) end

		self:EmitToken(node:GetToken("["))
		self:EmitExpression(node.expression)
		self:EmitToken(node:GetToken("]"))
	end

	do
		local OMIT_PAREN_TABLE_CALL_TOKEN_LIMIT = 10

		local function count_significant_tokens(str--[[#: string]])
			local ok, tokens = pcall(function()
				return Lexer(Code(str, "@emitter_call")):GetTokens()
			end)

			if not (ok--[[# as boolean]]) or not tokens then return 0 end

			local count = 0

			for _, token in ipairs(tokens--[[# as List<|Token|>]]) do
				if
					token.type ~= "space" and
					token.type ~= "line_comment" and
					token.type ~= "multiline_comment" and
					token.type ~= "comment_escape" and
					token.type ~= "end_of_file"
				then
					count = count + 1
				end
			end

			return count
		end

		function META:ShouldOmitCallParentheses(node--[[#: Node]])
			if self.config.pretty_print ~= true then return false end

			if
				self.config.force_parenthesis and
				not self.config.omit_parentheses_for_single_table_call
			then
				return false
			end

			if #node.expressions ~= 1 then return false end

			local expression = node.expressions[1]

			if not expression or expression.Type ~= "expression_table" then return false end

			if not node:GetToken("call(") or not node:GetToken("call)") then
				return self.config.omit_parentheses_for_single_table_call == true
			end

			if self:HasLeadingLineComment(node.expressions) then return false end

			if self:ShouldLineBreakNode(expression) then return true end

			local start
			local stop

			local call_open, call_close = node:GetToken("call("), node:GetToken("call)")

			if call_open and call_close then
				start = call_open.start
				stop = call_close.stop
			else
				start = expression.code_start
				stop = expression.code_stop
			end

			if not start or not stop then return false end

			local data = node:GetCode():SubPosToLineChar(start, stop)

			if data.line_start ~= data.line_stop then return true end

			local source = node:GetCode():GetStringSlice(start, stop)
			return count_significant_tokens(source) > OMIT_PAREN_TABLE_CALL_TOKEN_LIMIT
		end
	end

	function META:EmitCall(node--[[#: Nodes["expression_postfix_call"] ]])
		local multiline_string = false
		local omit_call_parentheses = self:ShouldOmitCallParentheses(node)

		local first = node.expressions[1]

		if #node.expressions == 1 and first and first.Type == "expression_value" then
			multiline_string = first.value:GetValueString():sub(1, 1) == "["
		end

		-- this will not work for calls with functions that contain statements
		self.inside_call_expression = true
		self:EmitExpression(node.left)

		if node.safe_navigation then self:EmitNonSpace("?.") end

		if node.expressions_typesystem and not self.config.omit_invalid_code then
			local emitted = self:StartEmittingInvalidLuaCode()
			self:EmitToken(assert(node:GetToken("call_typesystem(")))
			self:EmitExpressionList(node.expressions_typesystem)
			self:EmitToken(assert(node:GetToken("call_typesystem)")))
			self:StopEmittingInvalidLuaCode(emitted)
		end

		local call_open = node:GetToken("call(")

		if call_open and not omit_call_parentheses then
			self:EmitToken(call_open)
		else
			if
				self.config.force_parenthesis and
				not multiline_string and
				not omit_call_parentheses
			then
				self:EmitNonSpace("(")
			end
		end

		local newlines = self:ShouldBreakExpressionList(node.expressions)

		local last = node.expressions[#node.expressions]

		if
			multiline_string or
			(
				last and
				last.Type == "expression_function" and
				#node.expressions < 4
			)
		then
			newlines = self:HasLeadingLineComment(node.expressions)
		end

		-- there are no parentheses to break the line after
		if not call_open and (multiline_string or not self.config.force_parenthesis) then
			newlines = false
		end

		if newlines and not omit_call_parentheses then
			self:Indent()
			self:Whitespace("\n")
			self:Whitespace("\t")
		end

		self:PushForcedLineBreaking(newlines)
		self:EmitExpressionList(node.expressions)
		self:PopForcedLineBreaking()

		if newlines and not omit_call_parentheses then self:Outdent() end

		local call_close = node:GetToken("call)")

		if call_close and not omit_call_parentheses then
			if newlines then
				self:Whitespace("\n")
				self:Whitespace("\t")
			end

			self:EmitToken(call_close)
		else
			if
				self.config.force_parenthesis and
				not multiline_string and
				not omit_call_parentheses
			then
				if newlines then
					self:Whitespace("\n")
					self:Whitespace("\t")
				end

				self:EmitNonSpace(")")
			end
		end

		self.inside_call_expression = false
	end

	do
		function META:EmitFunctionBody(node--[[#: Node]], inject_analyzer_function_code)
			local typesystem_open = node:GetToken("arguments_typesystem(")
			local typesystem_close = node:GetToken("arguments_typesystem)")

			if
				node.identifiers_typesystem and
				typesystem_open and
				typesystem_close and
				not self.config.omit_invalid_code
			then
				local emitted = self:StartEmittingInvalidLuaCode()
				self:EmitToken(typesystem_open)
				self:EmitExpressionList(node.identifiers_typesystem)
				self:EmitToken(typesystem_close)
				self:StopEmittingInvalidLuaCode(emitted)
			end

			self:EmitToken(node:GetToken("arguments("))
			self:EmitLineBreakableList(node.identifiers, self.EmitIdentifierList)
			self:EmitToken(node:GetToken("arguments)"))
			self:EmitFunctionReturnAnnotation(node)

			if #node.statements == 0 then
				if inject_analyzer_function_code then self:Emit("__REPLACE_ME__") end

				self:Whitespace(" ")
			else
				self:Whitespace("\n")

				if inject_analyzer_function_code then self:Emit("__REPLACE_ME__") end

				self:EmitBlock(node.statements)
				self:Whitespace("\n")
				self:Whitespace("\t")
			end
		end

		function META:EmitAnonymousFunction(node--[[#: Nodes["expression_function"] ]])
			self:EmitToken(node:GetToken("function"))
			self:EmitFunctionBody(node)
			self:EmitToken(node:GetToken("end"))
		end

		function META:EmitLocalFunction(node--[[#: Nodes["statement_local_function"] ]])
			self:EmitToken(assert(node:GetToken("const") or node:GetToken("local")))
			self:Whitespace(" ")
			self:EmitToken(node:GetToken("function"))
			self:Whitespace(" ")
			self:EmitToken(node:GetToken("identifier"))
			self:EmitFunctionBody(node)
			self:EmitToken(node:GetToken("end"))
		end

		function META:EmitLocalAnalyzerFunction(node--[[#: Nodes["statement_local_analyzer_function"] ]])
			self:EmitToken(node:GetToken("local"))
			self:Whitespace(" ")
			self:EmitToken(node:GetToken("analyzer"))
			self:Whitespace(" ")
			self:EmitToken(node:GetToken("function"))
			self:Whitespace(" ")
			self:EmitToken(node:GetToken("identifier"))
			self:EmitFunctionBody(node)
			self:EmitToken(node:GetToken("end"))
		end

		function META:EmitLocalTypeFunction(node--[[#: Nodes["statement_local_type_function"] ]])
			self:EmitToken(node:GetToken("local"))
			self:Whitespace(" ")
			self:EmitToken(node:GetToken("function"))
			self:Whitespace(" ")
			self:EmitToken(node:GetToken("identifier"))
			self:EmitFunctionBody(node)
			self:EmitToken(node:GetToken("end"))
		end

		function META:EmitTypeFunction(node--[[#: Nodes["expression_type_function"] | Nodes["statement_type_function"] ]])
			self:EmitToken(node:GetToken("function"))
			self:Whitespace(" ")

			if node.Type == "expression_type_function" then
				if node.expression then self:EmitExpression(node.expression) end
			end

			self:EmitFunctionBody(node)
			self:EmitToken(node:GetToken("end"))
		end

		function META:EmitFunction(node--[[#: Nodes["statement_function"] | Nodes["statement_type_function"] ]])
			local local_token = node:GetToken("local")

			if local_token then
				self:EmitToken(local_token)
				self:Whitespace(" ")
			end

			self:EmitToken(node:GetToken("function"))
			self:Whitespace(" ")
			self:EmitExpression(node.expression or node.identifier)
			self:EmitFunctionBody(node)
			self:EmitToken(node:GetToken("end"))
		end

		function META:EmitTernary(node--[[#: Nodes["expression_ternary"] ]])
			-- Native emission: condition ? then_expr : else_expr
			-- LuaJIT 3+ supports ternary natively
			self:EmitExpression(node.condition)
			self:Whitespace(" ")
			self:EmitToken(node:GetToken("?"))
			self:Whitespace(" ")
			self:EmitExpression(node.then_expr)

			if node.else_expr then
				self:Whitespace(" ")
				self:EmitToken(node:GetToken(":"))
				self:Whitespace(" ")
				self:EmitExpression(node.else_expr)
			end
		end

		function META:EmitShortFunction(node--[[#: Nodes["expression_short_function"] ]])
			local double_pipe = node:GetToken("||")

			if double_pipe then
				self:EmitToken(double_pipe)
			elseif node:GetToken("|") then
				self:EmitNonSpace("|")

				for i, param in ipairs(node.parameters) do
					if i > 1 then self:EmitNonSpace(",") end

					self:EmitExpression(param)
				end

				self:EmitNonSpace("|")
			else
				local param = node.parameters[1]

				if param then self:EmitExpression(param) end
			end

			self:EmitToken(node:GetToken("->"))

			if node.body_type == "block" then
				self:Whitespace(" ")
				self:EmitToken(assert(node:GetToken("do")))
				self:Whitespace("\n")
				self:EmitBlock(node.statements)
				self:Whitespace("\n")
				self:Whitespace("\t")
				self:EmitToken(assert(node:GetToken("end")))
			else
				self:EmitExpression(assert(node.expression))
			end
		end

		function META:EmitAnalyzerFunctionStatement(node--[[#: Nodes["statement_analyzer_function"] ]])
			local local_token = node:GetToken("local")

			if local_token then
				self:EmitToken(local_token)
				self:Whitespace(" ")
			end

			local analyzer_token = node:GetToken("analyzer")

			if analyzer_token then
				self:EmitToken(analyzer_token)
				self:Whitespace(" ")
			end

			self:EmitToken(node:GetToken("function"))
			self:Whitespace(" ")

			local caret = node:GetToken("^")

			if caret then self:EmitToken(caret) end

			if node.expression or node.identifier then
				self:EmitExpression(node.expression or node.identifier)
			end

			self:EmitFunctionBody(node)
			self:EmitToken(node:GetToken("end"))
		end
	end

	function META:EmitTableExpressionValue(node--[[#: Nodes["sub_statement_table_expression_value"] ]])
		self:EmitToken(node:GetToken("["))
		self:EmitExpression(node.key_expression)
		self:EmitToken(node:GetToken("]"))

		local colon = node:GetToken(":")

		if colon then
			local ok = self:StartEmittingInvalidLuaCode()
			self:EmitToken(colon)
			self:Whitespace(" ")
			self:EmitTypeExpression(assert(node.type_expression))
			self:StopEmittingInvalidLuaCode(ok)
		end

		self:Whitespace(" ")
		self:EmitToken(node:GetToken("="))
		self:Whitespace(" ")
		self:EmitExpression(node.value_expression)
	end

	function META:EmitTableKeyValue(node--[[#: Nodes["sub_statement_table_key_value"] ]])
		self:EmitToken(node:GetToken("identifier"))

		local colon = node:GetToken(":")

		if colon then
			local ok = self:StartEmittingInvalidLuaCode()
			self:EmitToken(colon)
			self:Whitespace(" ")
			self:EmitTypeExpression(assert(node.type_expression))
			self:StopEmittingInvalidLuaCode(ok)
		end

		local equal = node:GetToken("=")

		if equal then
			self:Whitespace(" ")
			self:EmitToken(equal)
			self:Whitespace(" ")
			local break_binary = node.value_expression.Type == "expression_binary_operator" and
				self:ShouldLineBreakNode(node.value_expression)

			if break_binary then self:Indent() end

			self:PushForcedLineBreaking(break_binary)
			self:EmitExpression(node.value_expression)
			self:PopForcedLineBreaking()

			if break_binary then self:Outdent() end
		else
			self:EmitNonSpace(" = nil")
		end
	end

	function META:EmitEmptyUnion(node--[[#: Nodes["expression_empty_union"] ]])
		self:EmitToken(node:GetToken("|"))
	end

	function META:EmitTuple(node--[[#: Nodes["expression_tuple"] ]])
		self:EmitToken(node:GetToken("("))
		self:EmitExpressionList(node.expressions)

		local first = node.expressions[1]

		if first and not node.expressions[2] then
			local comma = first:GetToken(",")

			if comma then self:EmitToken(comma) end
		end

		self:EmitToken(node:GetToken(")"))
	end

	function META:EmitVararg(node--[[#: Nodes["expression_vararg"] ]])
		self:EmitToken(node:GetToken("..."))

		if node.value then self:EmitExpression(node.value) end
	end

	function META:EmitTable(tree--[[#: Nodes["expression_table"] ]])
		if tree.spread then
			if self.config.omit_invalid_code then
				self:EmitNonSpace("table.mergetables")
			end
		end

		local during_spread = false
		self:EmitToken(tree:GetToken("{"))
		local newline = self:ShouldLineBreakNode(tree)

		if newline then
			self:Whitespace("\n")
			self:Indent()
		end

		if tree.children[1] then
			for i, node in ipairs(tree.children) do
				if newline then self:Whitespace("\t") end

				if node.Type == "sub_statement_table_index_value" then
					if node.spread then
						if not self.config.omit_invalid_code then
							self:EmitToken(node.spread:GetToken("..."))
							self:EmitExpression(node.spread.expression)
						else
							if during_spread then
								self:EmitNonSpace("},")
								during_spread = false
							end

							self:EmitExpression(node.spread.expression)
						end
					else
						self:EmitExpression(assert(node.value_expression))
					end
				elseif node.Type == "sub_statement_table_key_value" then
					if self.config.omit_invalid_code and tree.spread and not during_spread then
						during_spread = true
						self:EmitNonSpace("{")
					end

					self:EmitTableKeyValue(node)
				elseif node.Type == "sub_statement_table_expression_value" then
					self:EmitTableExpressionValue(node)
				end

				local separator = tree:GetToken("separators")[i]

				if separator then
					self:EmitToken(separator)
				else
					if newline then self:EmitNonSpace(",") end
				end

				if newline then
					self:Whitespace("\n")
				else
					if i ~= #tree.children then self:Whitespace(" ") end
				end
			end
		end

		if during_spread then self:EmitNonSpace("}") end

		if newline then
			self:Outdent()
			self:Whitespace("\t")
		end

		self:EmitToken(tree:GetToken("}"))
	end

	do
		-- these are just for pretty printing, despite luajit 3.0 syntax support
		local translate_prefix = {
			["!"] = "not ",
		}

		function META:EmitPrefixOperator(node--[[#: Nodes["expression_prefix_operator"] ]])
			local func_chunks = not self.config.skip_translation and
				node.environment == "runtime" and
				runtime_syntax:GetFunctionForPrefixOperator(node.value)

			if func_chunks then self:Emit(func_chunks[1]) end

			if
				runtime_syntax:IsKeyword(node.value) or
				runtime_syntax:IsNonStandardKeyword(node.value)
			then
				self:OptionalWhitespace()
			end

			self:EmitToken(
				node.value,
				not self.config.skip_translation and
					translate_prefix[node.value:GetValueString()] or
					nil
			)
			self:OptionalWhitespace()
			self:EmitExpression(node.right)

			if func_chunks then self:Emit(func_chunks[2]) end
		end
	end

	do
		-- these are just for pretty printing, despite luajit 3.0 syntax support
		local translate_binary = {
			["&&"] = "and",
			["||"] = "or",
			["!="] = "~=",
		}

		function META:EmitBinaryOperator(node--[[#: Nodes["expression_binary_operator"] ]])
			local func_chunks = not self.config.skip_translation and
				node.environment == "runtime" and
				runtime_syntax:GetFunctionForBinaryOperator(node.value)

			if func_chunks then self:Emit(func_chunks[1]) end

			if node.left then self:EmitExpression(node.left) end

			if func_chunks then self:Emit(func_chunks[2]) end

			if
				node.value.sub_type == "." or
				node.value.sub_type == ":" or
				node.value.sub_type == "?."
			then
				if node.safe_navigation and node.value.sub_type ~= "?." then
					self:EmitNonSpace("?.")
				end

				self:EmitToken(node.value)
			else
				local special_break = node.value.sub_type == (
						"and"
					)
					or
					node.value.sub_type == (
						"or"
					)
					or
					node.value.sub_type == (
						"||"
					)
					or
					node.value.sub_type == (
						"&&"
					)

				if special_break and self:IsLineBreaking() then
					if
						self:GetPrevChar() == B(")") and
						node.left.Type ~= "expression_postfix_call" and
						(
							node.left.Type == "expression_binary_operator" and
							node.left.right.Type ~= "expression_postfix_call"
						)
					then
						self:Whitespace("\n")
						self:Whitespace("\t")
					else
						self:Whitespace(" ")
					end
				else
					self:Whitespace(" ")
				end

				local open_low = node:GetToken("<..")

				if open_low then self:EmitToken(open_low) end

				self:EmitToken(
					node.value,
					not self.config.skip_translation and
						translate_binary[node.value:GetValueString()] or
						nil
				)

				local open_high = node:GetToken("..<")

				if open_high then self:EmitToken(open_high) end

				if special_break and self:IsLineBreaking() then
					if node.right then
						self:Whitespace("\n")
						self:Whitespace("\t")
					end
				else
					self:Whitespace(" ")
				end
			end

			if node.right then self:EmitExpression(node.right) end

			if func_chunks then self:Emit(func_chunks[3]) end
		end
	end

	function META:EmitPostfixOperator(node--[[#: Nodes["expression_postfix_operator"] ]])
		local func_chunks = not self.config.skip_translation and
			node.environment == "runtime" and
			runtime_syntax:GetFunctionForPostfixOperator(node.value)

		if func_chunks then self:Emit(func_chunks[1]) end

		self:EmitExpression(node.left)
		self:EmitToken(node.value, func_chunks and func_chunks[2] or nil)
	end

	function META:EmitBlock(statements--[[#: List<|Node|>]])
		self:PushForcedLineBreaking(false)
		self:Indent()
		self:EmitStatements(statements)
		self:Outdent()
		self:PopForcedLineBreaking()
	end

	function META:EmitIfStatement(node--[[#: Nodes["statement_if"] ]])
		local short = not (self:ShouldLineBreakNode(node)--[[# as boolean]])

		for i = 1, #node.statements do
			local keyword = node:GetToken("if/else/elseif")[i]
			local expression = node.expressions[i]

			if expression then
				if not short and i > 1 then
					self:Whitespace("\n")
					self:Whitespace("\t")
				end

				self:EmitToken(assert(keyword))
				self:EmitLineBreakableExpression(expression)
				self:EmitToken(assert(node:GetToken("then")[i]))
			elseif keyword then
				if not short then
					self:Whitespace("\n")
					self:Whitespace("\t")
				end

				self:EmitToken(keyword)
			end

			if short then self:Whitespace(" ") else self:Whitespace("\n") end

			local statements = assert(node.statements[i])
			local first = statements[1]

			if first and not statements[2] and short then
				self:EmitStatement(first)
			else
				self:EmitBlock(statements)
			end

			if short then self:Whitespace(" ") end
		end

		if not short then
			self:Whitespace("\n")
			self:Whitespace("\t")
		end

		self:EmitToken(node:GetToken("end"))
	end

	function META:EmitGenericForStatement(node--[[#: Nodes["statement_generic_for"] ]])
		self:EmitToken(node:GetToken("for"))
		self:Whitespace(" ")
		self:EmitIdentifierList(node.identifiers)
		self:Whitespace(" ")
		self:EmitToken(node:GetToken("in"))
		self:Whitespace(" ")
		self:EmitExpressionList(node.expressions)
		self:Whitespace(" ")
		self:EmitToken(node:GetToken("do"))
		self:PushLoop(node)
		self:Whitespace("\n")
		self:EmitBlock(node.statements)
		self:Whitespace("\n")
		self:Whitespace("\t")
		self:PopLoop()
		self:EmitToken(node:GetToken("end"))
	end

	function META:EmitNumericForStatement(node--[[#: Nodes["statement_numeric_for"] ]])
		self:EmitToken(node:GetToken("for"))
		self:PushLoop(node)
		self:Whitespace(" ")
		self:EmitIdentifierList(node.identifiers)
		self:Whitespace(" ")
		self:EmitToken(node:GetToken("="))
		self:Whitespace(" ")
		self:EmitExpressionList(node.expressions)
		self:Whitespace(" ")
		self:EmitToken(node:GetToken("do"))
		self:Whitespace("\n")
		self:EmitBlock(node.statements)
		self:Whitespace("\n")
		self:Whitespace("\t")
		self:PopLoop()
		self:EmitToken(node:GetToken("end"))
	end

	function META:EmitWhileStatement(node--[[#: Nodes["statement_while"] ]])
		self:EmitToken(node:GetToken("while"))
		self:EmitLineBreakableExpression(node.expression)
		self:EmitToken(node:GetToken("do"))
		self:PushLoop(node)
		self:Whitespace("\n")
		self:EmitBlock(node.statements)
		self:Whitespace("\n")
		self:Whitespace("\t")
		self:PopLoop()
		self:EmitToken(node:GetToken("end"))
	end

	function META:EmitRepeatStatement(node--[[#: Nodes["statement_repeat"] ]])
		self:EmitToken(node:GetToken("repeat"))
		self:PushLoop(node)
		self:Whitespace("\n")
		self:EmitBlock(node.statements)
		self:Whitespace("\t")
		self:Whitespace("\n")
		self:Whitespace("\t")
		self:PopLoop()
		self:EmitToken(node:GetToken("until"))
		self:Whitespace(" ")
		self:EmitExpression(node.expression)
	end

	function META:EmitLabelStatement(node--[[#: Nodes["statement_goto_label"] ]])
		self:EmitToken(node:GetToken("::"))
		self:EmitToken(node:GetToken("identifier"))
		self:EmitToken(node:GetToken("::"))
	end

	function META:EmitGotoStatement(node--[[#: Nodes["statement_goto"] ]])
		self:EmitToken(node:GetToken("goto"))
		self:Whitespace(" ")
		self:EmitToken(node:GetToken("identifier"))
	end

	function META:EmitBreakStatement(node--[[#: Nodes["statement_break"] ]])
		self:EmitToken(node:GetToken("break"))
	end

	function META:EmitContinueStatement(node--[[#: Nodes["statement_continue"] ]])
		self:EmitToken(node:GetToken("continue"))
	end

	function META:EmitDoStatement(node--[[#: Nodes["statement_do"] ]])
		self:EmitToken(node:GetToken("do"))
		self:Whitespace("\n")
		self:EmitBlock(node.statements)
		self:Whitespace("\n")
		self:Whitespace("\t")
		self:EmitToken(node:GetToken("end"))
	end

	function META:EmitReturnStatement(node--[[#: Nodes["statement_return"] ]])
		self:EmitToken(node:GetToken("return"))

		if node.expressions[1] then
			self:Whitespace(" ")
			self:PushForcedLineBreaking(self:ShouldLineBreakNode(node))
			self:EmitExpressionList(node.expressions)
			self:PopForcedLineBreaking()
		end
	end

	-- a statement that starts with a parenthesis is a part of the statement before it without the
	-- semicolon between them
	local function is_followed_by_parenthesis(node--[[#: Node]])--[[#: boolean]]
		local code = node:GetCode():GetString()
		local position = code:find("%S", node.code_stop + 1)
		return position ~= nil and code:sub(position, position) == "("
	end

	-- a statement that starts with a parenthesis is a part of the statement before it without the
	-- semicolon, which is known from what the next statement is emitted as
	function META:IsSemicolonNeeded(node--[[#: Nodes["statement_semicolon"] ]])--[[#: boolean]]
		local next_node = node.next_statement

		if next_node then
			local text = self:EmitOnOneLine(next_node)

			if text then return text:find("^%s*%(") ~= nil end
		end

		return is_followed_by_parenthesis(node)
	end

	function META:EmitSemicolonStatement(node--[[#: Nodes["statement_semicolon"] ]])
		if self.config.no_semicolon and not self:IsSemicolonNeeded(node) then
			self:EmitToken(node:GetToken(";"), "")
		else
			self:EmitToken(node:GetToken(";"))
		end
	end

	function META:EmitAssignment(node--[[#: Nodes["statement_assignment"] | Nodes["statement_local_assignment"] ]])
		local token_local = node:GetToken("local")
		local token_const = node:GetToken("const")
		local token_type = node:GetToken("type")
		local token_equal = node:GetToken("=")

		if token_local then
			self:EmitToken(token_local)
			self:Whitespace(" ")
		elseif token_const then
			self:EmitToken(token_const)
			self:Whitespace(" ")
		end

		if token_type then
			self:EmitToken(token_type)
			self:Whitespace(" ")
		end

		if token_local then
			local old = self.emitting_function_signature
			self.emitting_function_signature = true
			self:EmitNodeList(node.left, self.EmitExpression)
			self.emitting_function_signature = old
		else
			self:EmitExpressionList(node.left)
		end

		if token_equal then
			local right = assert(node.right)
			self:Whitespace(" ")
			self:EmitToken(token_equal)
			self:Whitespace(" ")
			self:PushForcedLineBreaking(self:ShouldBreakExpressionList(right))
			self:EmitExpressionList(right)
			self:PopForcedLineBreaking()
		end
	end

	function META:EmitStatement(node--[[#: Node]])
		if self:IsUnused(node) then return end

		if node.Type == "statement_if" then
			self:EmitIfStatement(node)
		elseif node.Type == "statement_goto" then
			self:EmitGotoStatement(node)
		elseif node.Type == "statement_goto_label" then
			self:EmitLabelStatement(node)
		elseif node.Type == "statement_while" then
			self:EmitWhileStatement(node)
		elseif node.Type == "statement_repeat" then
			self:EmitRepeatStatement(node)
		elseif node.Type == "statement_break" then
			self:EmitBreakStatement(node)
		elseif node.Type == "statement_return" then
			self:EmitReturnStatement(node)
		elseif node.Type == "statement_numeric_for" then
			self:EmitNumericForStatement(node)
		elseif node.Type == "statement_generic_for" then
			self:EmitGenericForStatement(node)
		elseif node.Type == "statement_do" then
			self:EmitDoStatement(node)
		elseif node.Type == "statement_analyzer_function" then
			self:EmitInvalidLuaCode("EmitAnalyzerFunctionStatement", node)
		elseif node.Type == "statement_function" then
			self:EmitFunction(node)
		elseif node.Type == "statement_type_function" then
			-- function a.b<|T: any|>(x: T) is a generic function, which is code
			if node.identifiers_typesystem then
				self:EmitFunction(node)
			else
				self:EmitInvalidLuaCode("EmitFunction", node)
			end
		elseif node.Type == "statement_local_function" then
			self:EmitLocalFunction(node)
		elseif node.Type == "statement_local_analyzer_function" then
			self:EmitInvalidLuaCode("EmitLocalAnalyzerFunction", node)
		elseif node.Type == "statement_local_type_function" then
			if node.identifiers_typesystem then
				self:EmitLocalTypeFunction(node)
			else
				self:EmitInvalidLuaCode("EmitLocalTypeFunction", node)
			end
		elseif
			node.Type == "statement_destructure_assignment" or
			node.Type == "statement_local_destructure_assignment"
		then
			if self.config.comment_type_annotations or node.environment == "typesystem" then
				self:EmitInvalidLuaCode("EmitDestructureAssignment", node)
			elseif self.config.transpile_extensions then
				self:EmitTranspiledDestructureAssignment(node)
			else
				self:EmitDestructureAssignment(node)
			end
		elseif node.Type == "statement_assignment" or node.Type == "statement_local_assignment" then
			if node.environment == "typesystem" and self.config.comment_type_annotations then
				self:EmitInvalidLuaCode("EmitAssignment", node)
			else
				self:EmitAssignment(node)

				if node.Type == "statement_assignment" then self:Emit_ENVFromAssignment(node) end
			end
		elseif node.Type == "statement_call_expression" then
			self.is_call_expression = true
			self:EmitExpression(node.value)
			self.is_call_expression = false
		elseif node.Type == "statement_expression" then
			self:EmitExpression(node.value)
		elseif node.Type == "statement_shebang" then
			self:EmitToken(node:GetToken("shebang"))
		elseif node.Type == "statement_continue" then
			self:EmitContinueStatement(node)
		elseif node.Type == "statement_semicolon" then
			self:EmitSemicolonStatement(node)

			if self.config.pretty_print == true then
				if self.out[self.i - 2] and self.out[self.i - 2] == "\n" then
					self.out[self.i - 2] = ""
				end
			end
		elseif node.Type == "statement_end_of_file" then
			self:EmitToken(node:GetToken("end_of_file"))
		elseif node.Type == "statement_root" then
			self:BuildCode(node)
		elseif node.Type == "statement_analyzer_debug_code" then
			self:EmitInvalidLuaCode("EmitExpression", node.lua_code)
		elseif node.Type == "statement_parser_debug_code" then
			self:EmitInvalidLuaCode("EmitExpression", node.lua_code)
		elseif node.Type == "statement_error" then

		-- do nothing
		else
			error("unhandled statement: " .. node.Type)
		end

		if self.OnEmitStatement then
			if node.Type ~= "statement_end_of_file" then self:OnEmitStatement() end
		end
	end

	local function general_kind(self--[[#: META.@SelfArgument]], node--[[#: Node]])
		if node.Type == "statement_call_expression" then
			-- what is not a call is made as a statement when text can not be read
			for i, v in ipairs(node.value.expressions or {}) do
				if v.Type == "expression_function" then return "other" end
			end
		end

		if
			node.Type == "statement_call_expression" or
			node.Type == "statement_local_assignment" or
			node.Type == "statement_assignment" or
			node.Type == "statement_return"
		then
			return "expression_statement"
		end

		return "other"
	end

	-- a semicolon that is not emitted and has no comments would leave a line with only an indent
	local function is_empty_semicolon(self--[[#: ref any]], node--[[#: Node]])--[[#: boolean]]
		if node.Type ~= "statement_semicolon" then return false end

		if not self.config.no_semicolon or self.config.pretty_print ~= true then
			return false
		end

		if self:IsSemicolonNeeded(node) then return false end

		local token = node:GetToken(";")

		if token:HasWhitespace() then
			for _, wtoken in ipairs(token:GetWhitespace()) do
				if wtoken.type == "line_comment" or wtoken.type == "multiline_comment" then
					if self:ShouldEmitComment(wtoken) then return false end
				end
			end
		end

		return true
	end

	function META:EmitStatements(tbl--[[#: List<|Node|>]])
		local temp = {}

		for i, node in ipairs(tbl) do
			if node.Type == "statement_semicolon" then
				local next_node = tbl[i + 1]

				while next_node and self:IsUnused(next_node) do
					i = i + 1
					next_node = tbl[i + 1]
				end

				node.next_statement = next_node or false
			end

			if not self:IsUnused(node) and not is_empty_semicolon(self, node) then
				table.insert(temp, node)
			end
		end

		tbl = temp

		for i, node in ipairs(tbl) do
			if
				i > 1 and
				general_kind(self, node) == "other" and
				node.Type ~= "statement_end_of_file"
			then
				self:Whitespace("\n")
			end

			self:Whitespace("\t")
			self:EmitStatement(node)

			local next_node = tbl[i + 1]

			if
				node.Type ~= "statement_semicolon" and
				node.Type ~= "statement_end_of_file" and
				next_node and
				next_node.Type ~= "statement_end_of_file"
			then
				self:Whitespace("\n")
			end

			if general_kind(self, node) == "other" then
				if next_node and general_kind(self, next_node) == "expression_statement" then
					self:Whitespace("\n")
				end
			end
		end
	end

	function META:ShouldBreakExpressionList(tbl--[[#: List<|Node|>]])
		if self.config.pretty_print ~= true then return true end

		if #tbl == 0 then return false end

		if self.measuring_flat then return false end

		if self:HasLeadingLineComment(tbl) then return true end

		-- the nodes with what is between them, which is ", "
		local length = (#tbl - 1) * 2

		for _, node in ipairs(tbl) do
			length = length + self:GetFlatLength(node)
		end

		return length > self.config.max_line_length
	end

	function META:EmitNodeList(tbl--[[#: List<|Node|>]], func--[[#: Function]])
		for i = 1, #tbl do
			self:PushForcedLineBreaking(self:ShouldLineBreakNode(tbl[i]))
			local break_binary = self:IsLineBreaking() and tbl[i].Type == "expression_binary_operator"

			if break_binary then self:Indent() end

			func(self, tbl[i])

			if break_binary then self:Outdent() end

			self:PopForcedLineBreaking()

			if i ~= #tbl then
				self:EmitToken(assert((tbl[i]--[[# as Node]]):GetToken(",")))

				if self:IsLineBreaking() then
					self:Whitespace("\n")
					self:Whitespace("\t")
				else
					self:Whitespace(" ")
				end
			end
		end
	end

	function META:HasTypeNotation(node--[[#: Node]])
		return node.type_expression or self:GetLastAssociatedType(node) or node.return_types
	end

	function META:EmitFunctionReturnAnnotationExpression(node--[[#: Node]], analyzer_function--[[#: Node | nil]])
		local token = node:GetToken("return:")

		if token then
			self:EmitToken(token)
		else
			self:EmitNonSpace(":")
		end

		self:Whitespace(" ")

		if node.return_types then
			for i, exp in ipairs(node.return_types) do
				self:EmitModifiers(exp)
				self:EmitTypeExpression(exp)

				if i ~= #node.return_types then
					self:EmitToken(assert(exp:GetToken(",")))
					self:Whitespace(" ")
				end
			end
		elseif self:GetLastAssociatedType(node) and self.config.type_annotations ~= "explicit" then
			local str = {}--[[# as List<|string|>]]
			-- this iterates the first return tuple
			local obj = self:GetLastAssociatedType(node)

			if obj.Type == "table" then obj = obj:GetContract() or obj end

			if obj.Type == "function" then
				for i, v in ipairs(obj:GetOutputSignature():GetData()) do
					str[i] = tostring(v)
				end
			else
				str[1] = tostring(obj)
			end

			if str[1] then self:EmitNonSpace(table.concat(str, ", ")) end
		end
	end

	function META:EmitFunctionReturnAnnotation(node--[[#: Node]], analyzer_function--[[#: Node | nil]])
		if not self.config.type_annotations then return end

		if self:HasTypeNotation(node) and node:GetToken("return:") then
			self:EmitInvalidLuaCode("EmitFunctionReturnAnnotationExpression", node, analyzer_function)
		end
	end

	function META:EmitAnnotationExpression(node--[[#: Node]])
		if node.type_expression then
			self:EmitTypeExpression(node.type_expression)
		elseif self:GetLastAssociatedType(node) and self.config.type_annotations ~= "explicit" then
			local obj = self:GetLastAssociatedType(node)

			if obj.Type == "table" then obj = obj:GetContract() or obj end

			self:Emit(tostring(obj))
		end
	end

	function META:EmitAsAnnotationExpression(node--[[#: Node]])
		self:Whitespace(" ")
		self:EmitToken(assert(node:GetToken("as")))
		self:Whitespace(" ")
		self:EmitAnnotationExpression(node)
	end

	function META:EmitColonAnnotationExpression(node--[[#: Node]])
		local token = node:GetToken(":")

		if token then
			self:EmitToken(token)
		else
			self:EmitNonSpace(":")
		end

		self:Whitespace(" ")
		self:EmitModifiers(node)
		self:EmitAnnotationExpression(node)
	end

	function META:EmitAnnotation(node--[[#: Node]])
		if not self.config.type_annotations then return end

		if self:HasTypeNotation(node) and not node:GetToken("as") then
			self:EmitInvalidLuaCode("EmitColonAnnotationExpression", node)
		end
	end

	function META:EmitModifiers(node--[[#: Node]])
		if node.modifiers then
			for _, mod in ipairs(node.modifiers) do
				for _, token in ipairs(mod) do
					self:EmitToken(token)
				end

				self:Whitespace(" ")
			end
		end
	end

	function META:EmitIdentifier(node--[[#: Node]])
		-- which nodes have an identifier is told by the nodes
		if node.identifier then
			self:EmitToken(node.identifier)

			if not self.config.omit_invalid_code then
				local ok = self:StartEmittingInvalidLuaCode()
				self:EmitToken(node:GetToken(":"))
				self:Whitespace(" ")
				self:EmitTypeExpression(node)
				self:StopEmittingInvalidLuaCode(ok)
			end

			return
		end

		self:EmitExpression(node)
	end

	do -- types
		function META:EmitTypeBinaryOperator(node--[[#: Nodes["expression_binary_operator"] ]])
			if node.left then self:EmitTypeExpression(node.left) end

			if
				node.value.sub_type == "." or
				node.value.sub_type == ":" or
				node.value.sub_type == "?."
			then
				if node.safe_navigation and node.value.sub_type ~= "?." then
					self:EmitNonSpace("?.")
				end

				self:EmitToken(node.value)
			else
				self:Whitespace(" ")

				local open_low = node:GetToken("<..")

				if open_low then self:EmitToken(open_low) end

				self:EmitToken(node.value)

				local open_high = node:GetToken("..<")

				if open_high then self:EmitToken(open_high) end

				self:Whitespace(" ")
			end

			if node.right then self:EmitTypeExpression(node.right) end
		end

		function META:EmitTableType(node--[[#: Nodes["expression_type_table"] ]])
			local tree = node
			self:EmitToken(tree:GetToken("{"))
			local newline = self:ShouldLineBreakNode(tree)

			if newline then
				self:Indent()
				self:Whitespace("\n")
			end

			if tree.children[1] then
				for i, node in ipairs(tree.children) do
					if newline then self:Whitespace("\t") end

					if node.Type == "sub_statement_table_index_value" then
						if node.spread then
							self:EmitToken(node.spread:GetToken("..."))
							self:EmitExpression(node.spread.expression)
						else
							self:EmitTypeExpression(assert(node.value_expression))
						end
					elseif node.Type == "sub_statement_table_key_value" then
						local readonly = node:GetToken("readonly")

						if readonly then
							self:EmitToken(readonly)
							self:Whitespace(" ")
						end

						self:EmitToken(node:GetToken("identifier"))
						self:Whitespace(" ")
						self:EmitToken(assert(node:GetToken("=")))
						self:Whitespace(" ")
						self:EmitTypeExpression(node.value_expression)
					elseif node.Type == "sub_statement_table_expression_value" then
						self:EmitToken(node:GetToken("["))
						self:EmitTypeExpression(node.key_expression)
						self:EmitToken(node:GetToken("]"))
						self:Whitespace(" ")
						self:EmitToken(node:GetToken("="))
						self:Whitespace(" ")
						self:EmitTypeExpression(node.value_expression)
					end

					local separator = tree:GetToken("separators")[i]

					if separator then
						self:EmitToken(separator)
					else
						if newline then self:EmitNonSpace(",") end
					end

					if newline then
						self:Whitespace("\n")
					else
						if i ~= #tree.children then self:Whitespace(" ") end
					end
				end
			end

			if newline then
				self:Outdent()
				self:Whitespace("\t")
			end

			self:EmitToken(tree:GetToken("}"))
		end

		function META:EmitAnalyzerFunction(node--[[#: Nodes["expression_analyzer_function"] ]])
			local analyzer_token = node:GetToken("analyzer")

			if analyzer_token then
				self:EmitToken(analyzer_token)
				self:Whitespace(" ")
			end

			self:EmitToken(node:GetToken("function"))

			local caret = node:GetToken("^")

			if caret then self:EmitToken(caret) end

			self:EmitFunctionBody(node)
			self:EmitToken(node:GetToken("end"))
		end

		function META:EmitTypeExpression(node--[[#: Node]])
			if self.emitting_function_signature then self:EmitModifiers(node) end

			local caret = node:GetToken("^")

			if caret then self:EmitToken(caret) end

			local parens = node:GetToken("wrap(")

			if parens then
				for i = #parens, 1, -1 do
					self:EmitToken(parens[i])
				end
			end

			if node.Type == "expression_binary_operator" then
				self:EmitTypeBinaryOperator(node)
			elseif node.Type == "expression_analyzer_function" then
				self:EmitAnalyzerFunction(node)
			elseif node.Type == "expression_table" then
				self:EmitTable(node)
			elseif node.Type == "expression_prefix_operator" then
				self:EmitPrefixOperator(node)
			elseif node.Type == "expression_postfix_operator" then
				self:EmitPostfixOperator(node)
			elseif node.Type == "expression_postfix_call" then
				self:EmitCall(node)
			elseif node.Type == "expression_postfix_expression_index" then
				self:EmitExpressionIndex(node)
			elseif node.Type == "expression_value" then
				self:EmitToken(node.value)
			elseif node.Type == "expression_type_table" then
				self:EmitTableType(node)
			elseif node.Type == "expression_empty_union" then
				self:EmitEmptyUnion(node)
			elseif node.Type == "expression_tuple" then
				self:EmitTuple(node)
			elseif node.Type == "expression_type_function" then
				self:EmitTypeFunction(node)
			elseif node.Type == "expression_function" then
				self:EmitAnonymousFunction(node)
			elseif node.Type == "expression_short_function" then
				self:EmitShortFunction(node)
			elseif node.Type == "expression_function_signature" then
				self:EmitFunctionSignature(node)
			elseif node.Type == "expression_vararg" then
				self:EmitVararg(node)
			else
				error("unhandled expression: " .. node.Type)
			end

			if node:GetToken("as") then
				self:Whitespace(" ")
				self:EmitToken(assert(node:GetToken("as")))
				self:Whitespace(" ")
			end

			if node.type_expression then
				self:EmitTypeExpression(node.type_expression)
			end

			local close_parens = node:GetToken("wrap)")

			if close_parens then
				for _, token in ipairs(close_parens) do
					self:EmitToken(token)
				end
			end
		end

		function META:StartEmittingInvalidLuaCode()
			local emitted = false

			if self.config.comment_type_annotations then
				if not self.during_comment_type or self.during_comment_type == 0 then
					self:EmitNonSpace("--[[#")
					emitted = self.i - 1
					self.comment_type_opener = emitted
				end

				self.during_comment_type = self.during_comment_type or 0
				self.during_comment_type = self.during_comment_type + 1
			end

			return emitted
		end

		function META:StopEmittingInvalidLuaCode(emitted--[[#: false | number]])
			if emitted then
				-- it is not where it was written first when there were comments above it
				emitted = self.comment_type_opener--[[# as number]]
				self.comment_type_opener = false

				if self:GetPrevChar() == B("]") then self:Emit(" ") end

				local needs_escape = false

				for i = emitted, #self.out do
					local str = self.out[i]--[[# as string]]

					if str:find("]]", nil, true) then
						self.out[emitted] = "--[=[#"
						needs_escape = true

						break
					end
				end

				if needs_escape then
					self:EmitNonSpace("]=]")
				else
					self:EmitNonSpace("]]")
				end
			end

			if self.config.comment_type_annotations then
				self.during_comment_type = (self.during_comment_type or 0) - 1
			end
		end

		function META:EmitInvalidLuaCode(func--[[#: string]], ...--[[#: ref ...any]])
			if self.config.omit_invalid_code then return true end

			local i = self.i
			local emitted = self:StartEmittingInvalidLuaCode()
			-- the method that emits the code is chosen by its name
			local method = self[func]--[[# as function=(...any)>(...any)]]
			method(self, ...)
			self:StopEmittingInvalidLuaCode(emitted)

			if self.config.blank_invalid_code then
				for i = self.i, i, -1 do
					if self.out[i] then self.out[i] = "" end
				end
			end

			return emitted
		end
	end

	do -- extra
		function META:EmitTranspiledDestructureAssignment(node--[[#: Nodes["statement_destructure_assignment"] | Nodes["statement_local_destructure_assignment"] ]])
			self:EmitToken(node:GetToken("{"), "")

			if node.default then
				self:EmitToken(node.default.value)
				self:EmitToken(assert(node.default_comma))
			end

			self:EmitToken(node:GetToken("{"), "")
			self:Whitespace(" ")
			self:EmitIdentifierList(node.left)
			self:EmitToken(node:GetToken("}"), "")
			self:Whitespace(" ")
			self:EmitToken(node:GetToken("="))
			self:Whitespace(" ")
			self:EmitNonSpace("table.destructure(")
			self:EmitExpression(node.right)
			self:EmitNonSpace(",")
			self:EmitSpace(" ")
			self:EmitNonSpace("{")

			for i, v in ipairs(node.left) do
				self:EmitNonSpace("\"")
				self:Emit(v.value.value)
				self:EmitNonSpace("\"")

				if i ~= #node.left then
					self:EmitNonSpace(",")
					self:EmitSpace(" ")
				end
			end

			self:EmitNonSpace("}")

			if node.default then
				self:EmitNonSpace(",")
				self:EmitSpace(" ")
				self:EmitNonSpace("true")
			end

			self:EmitNonSpace(")")
		end

		function META:EmitDestructureAssignment(node--[[#: Nodes["statement_destructure_assignment"] | Nodes["statement_local_destructure_assignment"] ]])
			local token_local = node:GetToken("local")
			local token_type = node:GetToken("type")

			if token_local then self:EmitToken(token_local) end

			if token_type then
				self:Whitespace(" ")
				self:EmitToken(token_type)
			end

			self:Whitespace(" ")
			self:EmitToken(node:GetToken("{"))
			self:Whitespace(" ")
			self:EmitLineBreakableList(node.left, self.EmitIdentifierList)
			self:PopForcedLineBreaking()
			self:Whitespace(" ")
			self:EmitToken(node:GetToken("}"))
			self:Whitespace(" ")
			self:EmitToken(node:GetToken("="))
			self:Whitespace(" ")
			self:EmitExpression(node.right)
		end

		function META:Emit_ENVFromAssignment(node--[[#: Nodes["statement_assignment"] ]])
			local right = node.right

			if not right then return end

			for i, v in ipairs(node.left) do
				if v.Type == "expression_value" and v.value:ValueEquals("_ENV") and right[i] then
					self:EmitNonSpace(";setfenv(1, _ENV);")
				end
			end
		end

		function META:EmitImportExpression(node--[[#: Nodes["expression_postfix_call"] ]])
			local callee = node.left
			assert(callee.Type == "expression_value", "import is called by its name")

			if not node.path or self.config.skip_import then
				self:EmitToken(callee.value)
			else
				self:EmitToken(callee.value, "IMPORTS['" .. assert(node.key) .. "']")
			end

			if callee.value.sub_type ~= "loadfile" or not node.path then
				local call_open = node:GetToken("call(")

				if call_open then
					self:EmitToken(call_open)
				elseif self.config.force_parenthesis then
					self:EmitNonSpace("(")
				end

				self:EmitExpressionList(node.expressions)

				local call_close = node:GetToken("call)")

				if call_close then
					self:EmitToken(call_close)
				elseif self.config.force_parenthesis then
					self:EmitNonSpace(")")
				end
			end
		end
	end

	do
		function META:EmitLSXExpression(node--[[#: Nodes["expression_lsx"] ]])
			self:EmitToken(node:GetToken("<"))
			self:EmitExpression(node.tag)
			local len = 0

			for _, prop in ipairs(node.props) do
				len = len + prop:GetLength()
			end

			local line_break = len > self.config.max_line_length

			if line_break then self:Indent() end

			for _, prop in ipairs(node.props) do
				if line_break then
					self:Whitespace("\n")
					self:Whitespace("\t")
				end

				if prop.Type == "expression_table_spread" then
					if not line_break then self:Whitespace(" ") end

					self:EmitToken(assert(prop:GetToken("{")))
					self:EmitToken(prop:GetToken("..."))
					self:EmitExpression(prop.expression)
					self:EmitToken(assert(prop:GetToken("}")))
				else
					if not line_break then self:Whitespace(" ") end

					self:EmitToken(prop:GetToken("identifier"))
					self:EmitToken(assert(prop:GetToken("=")))

					local brace = prop:GetToken("{")

					if brace then
						self:EmitToken(brace)
						self:EmitExpression(prop.value_expression)
						self:EmitToken(assert(prop:GetToken("}")))
					else
						self:EmitExpression(prop.value_expression)
					end
				end
			end

			if line_break then self:Outdent() end

			if node.children[1] then
				if line_break then
					self:Whitespace("\n")
					self:Whitespace("\t")
				end

				self:EmitToken(node:GetToken(">"))
				self:Indent()
				self:Whitespace("\n")
				self:Whitespace("\t")

				for i, child in ipairs(node.children) do
					if child.Type == "expression_value" then
						self:EmitExpression(child)
					elseif child:IsExpression() and child.Type == "expression_lsx" then
						self:EmitLSXExpression(child)
					else
						self:EmitToken(assert(child:GetToken("lsx{")))
						self:EmitExpression(child)
						self:EmitToken(assert(child:GetToken("lsx}")))
					end

					if i ~= #node.children then
						self:Whitespace("\n")
						self:Whitespace("\t")
					end
				end

				self:Outdent()
				self:Whitespace("\n")
				self:Whitespace("\t")
				self:EmitToken(assert(node:GetToken("<2")))
				self:EmitToken(assert(node:GetToken("/")))
				self:EmitToken(assert(node:GetToken("type2")))
				self:EmitToken(assert(node:GetToken(">2")))
			else
				if line_break then
					self:Whitespace("\n")
					self:Whitespace("\t")
				end

				self:EmitToken(assert(node:GetToken("/")))
				self:EmitToken(node:GetToken(">"))
			end
		end

		function META:EmitTranspiledLSXExpression(node--[[#: Nodes["expression_lsx"] ]])
			self:EmitToken(node:GetToken("<"), "LSX(")
			self:EmitExpression(node.tag)
			self:Emit(",")
			self:Emit("{")

			for i, prop in ipairs(node.props) do
				if prop.Type == "expression_table_spread" then
					self:Whitespace(" ")
					self:EmitToken(assert(prop:GetToken("{")))
					self:EmitToken(prop:GetToken("..."))
					self:EmitExpression(prop.expression)
					self:EmitToken(assert(prop:GetToken("}")))
				else
					self:Whitespace(" ")
					self:EmitToken(prop:GetToken("identifier"), "{k=")
					self:EmitNonSpace("\"")
					self:EmitNonSpace(prop:GetToken("identifier").value)
					self:EmitNonSpace("\"")
					self:EmitToken(assert(prop:GetToken("=")), ",")
					self:EmitNonSpace("v=")

					local brace = prop:GetToken("{")

					if brace then
						self:EmitToken(brace, "")
						self:EmitExpression(prop.value_expression)
						self:EmitToken(assert(prop:GetToken("}")), "")
					else
						self:EmitExpression(prop.value_expression)
					end

					self:Emit("}")
				end

				if i ~= #node.props then self:Emit(",") end
			end

			if node.children[1] then
				self:EmitToken(node:GetToken(">"), "},{")
				self:Indent()
				self:Whitespace("\n")
				self:Whitespace("\t")

				for i, child in ipairs(node.children) do
					if child.Type == "expression_value" then
						self:EmitExpression(child)
					elseif child:IsExpression() and child.Type == "expression_lsx" then
						self:EmitTranspiledLSXExpression(child)
					else
						self:EmitToken(assert(child:GetToken("lsx{")), "")
						self:EmitExpression(child)
						self:EmitToken(assert(child:GetToken("lsx}")), "")
					end

					if i ~= #node.children then self:Emit(",") end
				end

				self:Outdent()
				self:Whitespace("\n")
				self:Whitespace("\t")
				self:EmitToken(assert(node:GetToken("<2")), "")
				self:EmitToken(assert(node:GetToken("/")), "")
				self:EmitToken(assert(node:GetToken("type2")), "")
				self:EmitToken(assert(node:GetToken(">2")), "})")
				self:Whitespace("\n")
				self:Whitespace("\t")
			else
				self:EmitToken(assert(node:GetToken("/")), "")
				self:EmitToken(node:GetToken(">"), "})")
			end
		end
	end

	-- the emitter of c declarations has this, the emitter of code does not emit them
	function META:EmitCDeclaration(node--[[#: Nodes["expression_c_declaration"] ]])--[[#: nil]] end

	function META:TranslateToken(token--[[#: Token]])
		return nil
	end

	function META.New(config--[[#: EmitterConfig | nil]], analyzer--[[#: any]])
		config = config or {}
		config.max_argument_length = config.max_argument_length or 5
		config.max_line_length = config.max_line_length or 80

		if config.comment_type_annotations == nil then
			config.comment_type_annotations = true
		end

		local settings = config--[[# as EmitterSettings]]

		local self = META.NewObject(
			{
				level = 0,
				out = {},
				i = 1,
				config = settings,
				last_non_space_index = false,
				force_newlines = {},
				during_comment_type = false,
				comment_type_opener = false,
				during_comment_type = false,
				is_call_expression = false,
				inside_call_expression = false,
				OnEmitStatement = false,
				loop_nodes = false,
				last_indent_index = false,
				last_newline_index = false,
				tracking_indents = false,
				toggled_indents = false,
				done = false,
				analyzer = analyzer or false,
			},
			true
		)
		self:Initialize()
		return self
	end

	return META
end
