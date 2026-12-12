--[[#local type { TupleSource } = require("nattlua.analyzer.mutator")]]
--[[#local type { TTable } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
local ipairs = ipairs
local tostring = tostring
local table = _G.table
local ConstString = require("nattlua.types.string").ConstString
local refinement = require("nattlua.analyzer.refinement")
local Union = require("nattlua.types.union").Union
local Tuple = require("nattlua.types.tuple").Tuple
local Nil = require("nattlua.types.symbol").Nil
local Deferred = require("nattlua.types.deferred").Deferred
local shared = require("nattlua.types.shared")
local binary_ops = require("nattlua.analyzer.operators.binary")
local Binary = binary_ops.Binary
local BinaryWithUnion = binary_ops.BinaryCustom
local error_messages = require("nattlua.error_messages")

-- which assignment of several values a value is from, see SolveMutations
local tuple_source_id = 0

local function check_type_against_contract(val--[[#: TypeObject]], contract--[[#: TypeObject]])
	-- if the contract is unique / nominal, ie
	-- local a: Person = {name = "harald"}
	-- Person is not a subset of {name = "harald"} because
	-- Person is only equal to Person
	-- so we need to disable this check during assignment
	if contract.Type == "table" and val.Type == "table" then
		if ((contract--[[# as TTable]]):IsUnique()--[[# as boolean]]) and not ((val--[[# as TTable]]):IsUnique()--[[# as boolean]]) then
			(contract--[[# as TTable]]):DisableUniqueness()
			contract:EnableUniqueness()
			val:SetUniqueID(contract:GetUniqueID())
		end
	end

	local ok, reason = shared.IsSubsetOf(val, contract)

	if not ok then return ok, reason end

	-- make sure the table contains all the keys in the contract as well
	-- since {foo = true, bar = "harald"} 
	-- is technically a subset of 
	-- {foo = true, bar = "harald", baz = "jane"}
	if contract.Type == "table" and val.Type == "table" then
		local ok, reason = val:ContainsAllKeysIn(contract)

		if not ok then return ok, reason end

		return val:ContainsOnlyKeysIn(contract)
	end

	return true
end

return {
	AnalyzeAssignment = function(self--[[#: Analyzer]], statement--[[#: Nodes["statement_assignment"] | Nodes["statement_local_assignment"] ]])
		local left = {}
		-- a value that is missing, like the values after the end of a tuple, is false
		local right = {}--[[# as List<|TypeObject | false|>]]
		-- a, b = f() assigns a and b from the same tuple, which is told to where branches that assign them are joined
		local tuple_sources = {}--[[# as List<|TupleSource | nil|>]]
		local alias_states = {}--[[# as List<|any|>]]

		-- first we evaluate the left hand side
		for left_pos, exp_key in ipairs(statement.left) do
			if exp_key.Type == "expression_value" then
				-- local foo, bar = *
				left[left_pos] = ConstString(exp_key.value:GetValueString())
			elseif exp_key.Type == "expression_postfix_expression_index" then
				-- foo[bar] = *
				left[left_pos] = self:AnalyzeExpression(exp_key.expression)
			elseif exp_key.Type == "expression_binary_operator" then
				-- foo.bar = *
				left[left_pos] = self:AnalyzeExpression(exp_key.right)
			else
				self:FatalError("unhandled assignment expression " .. tostring(exp_key:Render()))
			end
		end

		if statement.right then
			for right_pos, exp_val in ipairs(statement.right) do
				-- when "self" is looked up in the typesystem in analyzer:AnalyzeExpression, we refer left[right_pos]
				-- use context?
				self.left_assigned = left[right_pos] or false
				-- local ok = x ~= nil, what the condition says is what ok says, see StoreAlias
				alias_states[right_pos] = statement.Type == "statement_local_assignment" and
					self.refinement_shadow:BeginExpression(self, exp_val) or
					false
				local obj = self:AnalyzeExpression(exp_val)
				self.narrowing_store:ClearTracked()

				if obj.Type == "union" and obj:GetCardinality() == 1 then
					obj = obj:GetData()[1] or obj
				end

				if obj.Type == "tuple" and obj:HasOneValue() then
					obj = obj:GetWithNumber(1) or obj
				end

				if obj.Type == "tuple" then
					if self:IsRuntime() then
						local source = false

						if #statement.left > 1 then
							tuple_source_id = tuple_source_id + 1
							source = {tuples = {obj}, id = tuple_source_id}
						end

						-- at runtime unpack the tuple
						for i = 1, #statement.left do
							local index = right_pos + i - 1
							right[index] = obj:GetWithNumber(i)

							if source then tuple_sources[index] = {source = source, index = i} end
						end
					end

					if self:IsTypesystem() then
						if obj:HasTuples() then
							-- if we have a tuple with, plainly unpack the tuple while preserving the tuples inside
							for i = 1, #statement.left do
								local index = right_pos + i - 1
								right[index] = obj:GetWithoutExpansion(i)
							end
						else
							if #statement.left > 1 then
								-- at runtime unpack the tuple
								for i = 1, #statement.left do
									local index = right_pos + i - 1
									right[index] = obj:GetWithNumber(i)
								end
							else
								-- otherwise plainly assign it
								right[right_pos] = obj
							end
						end
					end
				elseif obj.Type == "union" then
					-- if the union is empty or has no tuples, just assign it
					if obj:IsEmpty() or not obj:HasTuples() then
						right[right_pos] = obj
					else
						local source = false

						if self:IsRuntime() and #statement.left > 1 then
							tuple_source_id = tuple_source_id + 1
							source = {tuples = {}, id = tuple_source_id}

							for _, member in ipairs(obj:GetData()) do
								table.insert(source.tuples, member.Type == "tuple" and member or Tuple({member}))
							end
						end

						for i = 1, #statement.left do
							-- unpack unions with tuples
							-- ⦗false, string, 2⦘ | ⦗true, 1⦘ at first index would be true | false
							local index = right_pos + i - 1
							local val = obj:GetAtTupleIndex(index)

							if val and val.Type == "union" then
								val:SetTupleSourceUnion(obj, index)
							end

							right[index] = val or false

							if source then tuple_sources[index] = {source = source, index = index} end
						end
					end
				else
					right[right_pos] = obj
				end

				-- a, b = f() where f gives one value, b is nil from the same call
				if
					self:IsRuntime() and
					#statement.right == 1 and
					#statement.left > 1 and
					not tuple_sources[1]
				then
					tuple_source_id = tuple_source_id + 1
					local source = {tuples = {Tuple({obj})}, id = tuple_source_id}

					for i = 1, #statement.left do
						tuple_sources[i] = {source = source, index = i}
					end
				end

				self.left_assigned = false
			end

			-- cuts the last arguments
			-- local funciton test() return 1,2,3 end
			-- local a,b,c = test(), 1337
			-- a should be 1
			-- b should be 1337
			-- c should be nil
			local last = statement.right[#statement.right]

			if
				last.Type == "expression_value" and
				last.value.type ~= "symbol" and
				last.value.sub_type ~= "..."
			then
				for _ = 1, #right - #statement.right do
					table.remove(right, #right)
				end
			end

			-- a, b = x, y gives them together as much as a, b = f() does
			if self:IsRuntime() and #statement.right > 1 and #statement.left > 1 then
				local values = {}

				for i = 1, #statement.left do
					values[i] = right[i] or Nil()
				end

				tuple_source_id = tuple_source_id + 1
				local source = {tuples = {Tuple(values)}, id = tuple_source_id}

				for i = 1, #statement.left do
					tuple_sources[i] = {source = source, index = i}
				end
			end
		end

		local tuple_members = {}--[[# as List<|{upvalue = any, source = TupleSource}|>]]

		-- here we check the types
		for left_pos, exp_key in ipairs(statement.left) do
			local val = right[left_pos]

			if
				not val and
				self.TealCompat and
				not exp_key.type_expression and
				self:GetCurrentAnalyzerEnvironment() == "typesystem" and
				statement.Type == "statement_local_assignment"
			then
				-- only made when there is no type expression, and the contract is only set when there is one
				val = Deferred(exp_key.value:GetValueString())--[[# as TypeObject]]
			end

			val = val or Nil()

			-- do we have a type expression? 
			-- local a: >>number<< = 1
			if exp_key.type_expression then
				self:PushAnalyzerEnvironment("typesystem")
				local contract = self:AnalyzeExpression(exp_key.type_expression)
				self:PopAnalyzerEnvironment()

				-- local b: T = a, b is the table that a is, seen through T
				local lens = false

				if right[left_pos] then
					local contract = contract

					if contract.Type == "tuple" and contract:HasOneValue() then
						contract = contract:GetWithNumber(1) or contract
					end

					lens = val.Type == "table" and
						contract.Type == "table" and
						statement.right and
						statement.right[left_pos] and
						statement.right[left_pos].Type ~= "expression_table" and
						val

					-- any, or something that can be any, is what the contract says it is
					if
									(
										val.Type == "any" or
										val.Type == "union" and
										val:HasType("any")
									) and
									contract.Type ~= "any" and
									not (
										contract.Type == "union" and
										contract:HasType("any")
									)
								then
						val = self:NewValueOfType(contract)
					-- we copy the literalness of the contract so that
					-- local a: number = 1
					-- becomes
					-- local a: number = number
					elseif not lens then
						val = val:CopyLiteralness(contract)
					end

					if val.Type == "table" and contract.Type == "table" then
						-- coerce any untyped functions based on contract
						val:CoerceUntypedFunctions(contract)
					end

					if val.Type == "function" and contract.Type == "function" then
						local input, output = contract:GetInputSignature(), contract:GetOutputSignature()

						if input and output and val:IsCallbackSubsetOf(contract) then
							val:SetInputSignature(input:Copy())
							val:SetOutputSignature(output:Copy())
							val:SetArgumentsInferred(true)
						end
					end

					-- point at the value that doesn't fit, or at the declaration when it isn't one to one
					self:PushCurrentExpression(statement.right[left_pos] or exp_key)
					self:ErrorIfFalse(check_type_against_contract(val, contract))
					self:PopCurrentExpression()
				else
					if contract.Type == "tuple" and contract:HasOneValue() then
						contract = contract:GetWithNumber(1) or contract
					end
				end

				-- we set a's contract to be number
				if lens then
					val = lens:NewLens(contract)
				else
					val:SetContract(contract)
				end

				-- this is for "local a: number" without the right side being assigned
				if not right[left_pos] then
					-- make a copy of the contract and use it
					-- so the value can change independently from the contract
					-- a class type is not a value, a copy of a union keeps the class types in it
					if
						self:IsRuntime() and
						(
							contract.Type == "table" and
							contract:IsClassType() or
							contract.Type == "union" and
							contract:HasClassType()
						)
					then
						val = self:NewValueOfType(contract)
					else
						-- the tables of it too, what is written to the value is not written to what it is declared as
						val = contract:Copy(nil, true)
					end

					val:SetContract(contract)
				end
			end

			-- used by the emitter
			exp_key:AssociateType(val)

			if val.Type == "table" then
				val:SetAnalyzerEnvironment(self:GetCurrentAnalyzerEnvironment())
			end

			-- if all is well, create or mutate the value
			if statement.Type == "statement_local_assignment" then
				local immutable = false

				if statement.tokens["const"] then
					immutable = true
				elseif exp_key.attribute then
					if exp_key.attribute.value == "const" or exp_key.attribute.sub_type == "const" then
						immutable = true
					end
				end

				if exp_key.modifiers then
					if exp_key.modifiers.const then immutable = true end
				end

				-- local assignment: local a = 1
				local result_upvalue = self:CreateLocalValue(exp_key.value:GetValueString(), val, immutable, exp_key, tuple_sources[left_pos])

				if exp_key.type_expression then
					result_upvalue:SetDeclaredContract(val:GetContract() or false)
				end

				if alias_states[left_pos] then
					self.refinement_shadow:StoreAlias(self, alias_states[left_pos], result_upvalue)
				end

				local source = tuple_sources[left_pos]

				if source then
					table.insert(tuple_members, {upvalue = result_upvalue, source = source})
				end
				local arithmetic = statement.right and statement.right[left_pos]

				if arithmetic and arithmetic.Type == "expression_binary_operator" then
					self.refinement_shadow:StoreArithmeticFact(self, result_upvalue, arithmetic)
				elseif arithmetic then
					self.refinement_shadow:StoreCopyFact(self, refinement.RootPath(result_upvalue), arithmetic)
				end

				-- Track arithmetic dependencies for narrowing propagation
				local exp_val = statement.right and statement.right[1]

				if exp_val and exp_val.Type == "expression_binary_operator" then
					self.constraint_store:TrackArithmeticDependencies(self, result_upvalue, exp_val)
				end
			elseif statement.Type == "statement_assignment" then
				local key = assert(left[left_pos])

				-- TODO: LLM SLOP!!
				-- compound assignment with dotted LHS: x.y.z.field += b
				if
					statement.is_compound_assignment and
					exp_key.Type == "expression_binary_operator" and
					exp_key.value.sub_type == "." and
					#statement.left == 1
				then
					-- Extract base operator from compound token (e.g., "+=" -> "+")
					local compound_str = statement.tokens["="]:GetValueString()
					local base_op = compound_str:sub(1, compound_str:len() - 1)
					-- The LHS is a chain of "." binary operators
					-- x.y.z.field = ((x . y) . z) . field
					-- We need to get the object (x.y.z) and the key (field)
					local obj_expr = exp_key.left
					local field_name = exp_key.right.value:GetValueString()
					-- Analyze the object once
					local obj = self:AnalyzeExpression(obj_expr)
					self.narrowing_store:ClearTracked()
					-- Get the current value at obj[field_name]
					local field_val = self:Assert(self:IndexOperator(obj, ConstString(field_name)))
					-- Analyze the right side
					local right_val = self:AnalyzeExpression(statement.right[1])
					-- Apply the binary operation
					local result = self:AssertWithNode(exp_key, BinaryWithUnion(self, exp_key, field_val, right_val, base_op))
					-- Write result back
					self:PushCurrentExpression(statement.left[1])
					self:NewIndexOperator(obj, ConstString(field_name), result)

					-- Track table field dependency for narrowing propagation
					if self.constraint_store then
						local result_upvalue = result and result:GetUpvalue()

						if
							result_upvalue and
							self.constraint_store:HasArithmeticDependencies(result_upvalue)
						then
							self.constraint_store:AddTableFieldDependency(obj, ConstString(field_name), result_upvalue)
						end
					end

					self:PopCurrentExpression()
				elseif
					statement.is_compound_assignment and
					(
						exp_key.Type == "expression_postfix_expression_index" or
						exp_key.Type == "expression_postfix_call" or
						exp_key.Type == "expression_postfix_operator"
					)
					and
					#statement.left == 1
				then
					-- Extract base operator from compound token (e.g., "+=" -> "+")
					local compound_str = statement.tokens["="]:GetValueString()
					local base_op = compound_str:sub(1, compound_str:len() - 1)
					-- For indexed access: get the object part (everything except last index)
					local obj_expr = exp_key
					local idx_key = key

					-- Unwrap nested postfix: for x.y.z.field, obj_expr = x.y.z, idx_key = "field"
					if exp_key.Type == "expression_postfix_expression_index" then
						idx_key = self:AnalyzeExpression(exp_key.expression)
						obj_expr = exp_key.left
						-- Analyze the object once
						local obj = self:AnalyzeExpression(obj_expr)
						self.narrowing_store:ClearTracked()

						if self:IsRuntime() then idx_key = self:GetFirstValue(idx_key) or Nil() end

						-- Read current value at obj[idx_key]
						local current_val = self:Assert(self:IndexOperator(obj, idx_key))
						-- Create binary operator: current_val op right
						local bop = {
							Type = "expression_binary_operator",
							value = {
								GetValueString = function()
									return base_op
								end,
								sub_type = base_op,
							},
							left = {
								Type = "expression_value",
								value = {
									GetValueString = function()
										return "__tmp"
									end,
								},
							},
							right = statement.right[1],
							parent = statement,
						}
						-- We need to analyze the binary op with current_val as the left operand
						-- Reuse BinaryWithUnion pattern: analyze left and right, then combine
						local right_val = self:AnalyzeExpression(statement.right[1])
						local result = self:AssertWithNode(bop, BinaryWithUnion(self, bop, current_val, right_val, base_op))
						-- Write result back
						self:PushCurrentExpression(statement.left[1])
						self:NewIndexOperator(obj, idx_key, result)

						-- Track table field dependency for narrowing propagation
						if self.constraint_store then
							local result_upvalue = result and result:GetUpvalue()

							if
								result_upvalue and
								self.constraint_store:HasArithmeticDependencies(result_upvalue)
							then
								self.constraint_store:AddTableFieldDependency(obj, idx_key, result_upvalue)
							end
						end

						self:PopCurrentExpression()
					end
				elseif
					statement.is_compound_assignment and
					exp_key.Type == "expression_value" and
					#statement.left == 1
				then
					-- compound assignment: a += 1, a *= 2, etc.
					-- Extract base operator from compound token (e.g., "+=" -> "+")
					local compound_str = statement.tokens["="]:GetValueString()
					local base_op = compound_str:sub(1, compound_str:len() - 1)
					-- Create a binary operator node: left op right
					local bop = {
						Type = "expression_binary_operator",
						value = {
							GetValueString = function()
								return base_op
							end,
							sub_type = base_op,
						},
						left = statement.left[1],
						right = statement.right[1],
						parent = statement,
					}--[[# as Nodes["expression_binary_operator"] ]] -- what the binary operation reads of a node is what is set here
					-- Analyze the binary operation to get the result type
					local result = self:AssertWithNode(bop, Binary(self, bop))
					-- Assign the result back to the variable
					val = result
					self:SetLocalOrGlobalValue(key, val, nil, exp_key)
					self:MapTypeToNode(val, exp_key)
				elseif exp_key.Type == "expression_value" then
					-- plain assignment: a = 1
					if self:IsRuntime() then -- check for any previous upvalues
						-- what the variable was declared with says what it can be, not what it is narrowed to here
						local upvalue = self:FindLocalUpvalue(key)
						local contract

						if upvalue then
							contract = upvalue:GetDeclaredContract()
						else
							local existing_value = self:GetLocalOrGlobalValue(key)
							contract = existing_value and existing_value:GetContract()
						end

						-- nothing, from code that is not reached with any value, is not checked against it
						if contract and not (val.Type == "union" and val:IsEmpty()) then
							if contract.Type == "tuple" then
								contract = self:GetFirstValue(contract)
							end

							if contract then
								-- b = a where b is declared with a contract, b is the table that a is, seen through it
								local lens = val.Type == "table" and
									contract.Type == "table" and
									statement.right and
									statement.right[left_pos] and
									statement.right[left_pos].Type ~= "expression_table" and
									val

								-- any, or something that can be any, is what the contract says it is
								if
									(
										val.Type == "any" or
										val.Type == "union" and
										val:HasType("any")
									) and
									contract.Type ~= "any" and
									not (
										contract.Type == "union" and
										contract:HasType("any")
									)
								then
									val = self:NewValueOfType(contract)
								elseif not lens then
									val = val:CopyLiteralness(contract)
								end

								self:PushCurrentExpression(exp_key)
								self:ErrorIfFalse(check_type_against_contract(val, contract))
								self:PopCurrentExpression()

								if lens then
									val = lens:NewLens(contract)
								else
									val:SetContract(contract)
								end
							end
						end
					end

					-- local type T = deferred declares T before what it is, which this says. What was made with T
					-- before has the deferred, which is what it says from now on
					if self:IsTypesystem() then
						local declared = self:FindLocalUpvalue(key)
						local existing = declared and declared:GetValue()

						if existing and existing.Type == "deferred" and not existing:IsResolved() then
							existing:SetReference(val)
						end
					end

					local val = self:SetLocalOrGlobalValue(key, val, nil, exp_key, tuple_sources[left_pos])

					if val and val.Type == "upvalue" and tuple_sources[left_pos] then
						table.insert(tuple_members, {upvalue = val, source = tuple_sources[left_pos]})
					end

					if val and val.Type == "upvalue" and statement.right and statement.right[left_pos] then
						self.refinement_shadow:StoreCopyFact(self, refinement.RootPath(val), statement.right[left_pos])
					end
					self:MapTypeToNode(val, exp_key)

					if false and val then
						-- this is used for tracking function dependencies
						if val.Type == "upvalue" then
							self:GetScope():AddDependency(val)
						else
							self:GetScope():AddDependency{key = key, val = val}
						end
					end
				else
					-- TODO: refactor out to mutation assignment?
					-- index assignment: foo[a] = 1
					local obj = self:AnalyzeExpression(exp_key.left)
					self.narrowing_store:ClearTracked()

					if self:IsRuntime() then key = self:GetFirstValue(key) or Nil() end

					self:PushCurrentExpression(exp_key)
					self:NewIndexOperator(obj, key, val)
					local target = statement.right and statement.right[left_pos] and refinement.PathOf(self, exp_key)

					if target then
						self.refinement_shadow:StoreCopyFact(self, target, statement.right[left_pos])
					end

					-- Track table field dependency for narrowing propagation
					if self.constraint_store and statement.right and statement.right[1] then
						local rhs = statement.right[1]

						-- Extract upvalue from simple variable reference
						if rhs.Type == "expression_value" and rhs.value then
							local name = rhs.value:GetValueString()

							if name then
								local LString = require("nattlua.types.string").LString
								local source_upvalue = self:FindLocalUpvalue(LString(name))

								if
									source_upvalue and
									self.constraint_store:HasArithmeticDependencies(source_upvalue)
								then
									self.constraint_store:AddTableFieldDependency(obj, key, source_upvalue)
								end
							end
						end
					end

					self:PopCurrentExpression()
				end
			end
		end

		if tuple_members[2] then
			self.refinement_shadow:StoreTupleFact(self, tuple_members)
		end
	end,
}
