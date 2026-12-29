--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]
--[[#local type { TupleSource } = require("nattlua.analyzer.mutator")]]
--[[#local type { TTable } = import("~/nattlua/types/kinds.lua")]]
--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]
--[[#local type { Node, Nodes } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TypeObject } = import("~/nattlua/types/object.lua")]]
local assert = _G.assert
local ipairs = ipairs
local tostring = tostring
local table = _G.table
local node_results = require("nattlua.analyzer.base.node_results")
local type_values = require("nattlua.analyzer.type_values")
local current_environment = require("nattlua.analyzer.base.current_environment")
local environment = require("nattlua.analyzer.base.environment")
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local error_handling = require("nattlua.analyzer.base.error_handling")
local variables = require("nattlua.analyzer.base.variables")
local outside_assignments = require("nattlua.analyzer.outside_assignments")
local LString = require("nattlua.types.string").LString
local refinement = require("nattlua.analyzer.refinement")
local Union = require("nattlua.types.union").Union
local Tuple = require("nattlua.types.tuple").Tuple
local Nil = require("nattlua.types.symbol").Nil
local shared = require("nattlua.types.shared")
local binary_ops = require("nattlua.analyzer.operators.binary")
local Binary = binary_ops.Binary
local BinaryWithUnion = binary_ops.BinaryCustom
local error_messages = require("nattlua.error_messages")

-- which assignment of several values a value is from, see SolveMutations
local tuple_source_id = 0

-- a table that is one of the tables of a union it is declared as follows that one, and not what each of them has
local function set_contract(val--[[#: TypeObject]], contract--[[#: TypeObject]])
	if val.Type ~= "table" then return end

	local resolved = contract.Type == "deferred" and contract:IsResolved() and contract:Unwrap() or contract

	if resolved.Type == "union" then
		local own = val:GetContract() or val

		for _, member in ipairs(resolved:GetResolvedData()) do
			if member == own then
				val:SetContract(member)

				return
			end
		end
	end

	val:SetContract(contract)
end

-- a value of a declared type that is narrower than what it is assigned to is still of its own type, b = a where a is
-- a T and b is declared as a wider U | nil is the T, also when the two are subsets of each other
local function is_narrower_value(analyzer--[[#: Analyzer]], val--[[#: TypeObject]], contract--[[#: TypeObject]])--[[#: boolean]]
	if val.Type ~= "table" then return false end

	local own = val:GetContract()

	if not own or own == val then return false end

	if contract.Type == "deferred" and contract:IsResolved() then contract = contract:Unwrap() end

	for _, member in ipairs(contract.Type == "union" and contract:GetData() or {contract}) do
		if member ~= own and analyzer.narrowing.Relation(member, own) == "new narrower" then return true end
	end

	return false
end

-- type T = deferred declares T before what it is, which assigning T says. What was made with T before has the
-- deferred, which is what it says from then on
local function resolve_deferred(existing--[[#: TypeObject | false | nil]], val--[[#: TypeObject]])
	if existing and existing.Type == "deferred" and not existing:IsResolved() and val ~= existing then
		existing:SetReference(val)
	end
end

-- whether the value of an assignment is a table written there, {...} and not {...} as T, which can't have keys its
-- contract doesn't have. Any other table is seen through the contract and may have more
local function is_written_table(node--[[#: Node | nil | false]])--[[#: boolean]]
	return node and node.Type == "expression_table" and not node.type_expression or false
end

local function check_type_against_contract(
	val--[[#: TypeObject]],
	contract--[[#: TypeObject]],
	written--[[#: boolean]]
)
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

		if written then return val:ContainsOnlyKeysIn(contract) end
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
				left[left_pos] = LString(exp_key.value:GetValueString())
			elseif exp_key.Type == "expression_postfix_expression_index" then
				-- foo[bar] = *
				left[left_pos] = self:AnalyzeExpression(exp_key.expression)
			elseif exp_key.Type == "expression_binary_operator" then
				-- foo.bar = *
				left[left_pos] = self:AnalyzeExpression(exp_key.right)
			else
				error_handling.FatalError(self, "unhandled assignment expression " .. tostring(exp_key:Render()))
			end
		end

		if statement.right then
			for right_pos, exp_val in ipairs(statement.right) do
				-- when "self" is looked up in the typesystem in analyzer:AnalyzeExpression, we refer left[right_pos]
				-- use context?
				self.left_assigned = left[right_pos] or false
				self.left_assigned_depth = #self.current_types.table
				self.left_assigned_reference = false
				-- local ok = x ~= nil, what the condition says is what ok says, see StoreAlias
				alias_states[right_pos] = statement.Type == "statement_local_assignment" and
					self.narrowing:BeginExpression(self, exp_val) or
					false
				local obj = self:AnalyzeExpression(exp_val)

				if obj.Type == "union" and obj:GetCardinality() == 1 then
					obj = obj:GetData()[1] or obj
				end

				if self.left_assigned_reference then
					self.left_assigned_reference:SetReference(obj)
					self.left_assigned_reference = false
				end

				if obj.Type == "tuple" and obj:HasOneValue() then
					obj = obj:GetWithNumber(1) or obj
				end

				if obj.Type == "tuple" then
					if current_environment.IsRuntime(self) then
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

					if current_environment.IsTypesystem(self) then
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
					-- if the union is empty or has no tuples, just assign it. A type of one name is the union as it is,
					-- like local type Result = (T, nil) | (nil, string) used as a return type
					if
						obj:IsEmpty() or
						not obj:HasTuples() or
						(
							current_environment.IsTypesystem(self) and
							#statement.left == 1
						)
					then
						right[right_pos] = obj
					else
						local source = false

						if current_environment.IsRuntime(self) and #statement.left > 1 then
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
							local val = obj:GetAtTupleIndex(i)

							if val and val.Type == "union" then
								val:SetTupleSourceUnion(obj, i)
							end

							right[index] = val or false

							if source then tuple_sources[index] = {source = source, index = i} end
						end
					end
				else
					right[right_pos] = obj
				end

				-- a, b = f() where f gives one value, b is nil from the same call
				if
					current_environment.IsRuntime(self) and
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
			local last = assert(statement.right[#statement.right])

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
			if current_environment.IsRuntime(self) and #statement.right > 1 and #statement.left > 1 then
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

		local tuple_members = {}--[[# as List<|{upvalue = TUpvalue, source = TupleSource}|>]]

		-- here we check the types
		for left_pos, exp_key in ipairs(statement.left) do
			local val = right[left_pos]

			val = val or Nil()
			-- what a local with a type expression is declared as, which what is assigned to it later is checked against
			local declared = false--[[# as TypeObject | false]]

			-- do we have a type expression? 
			-- local a: >>number<< = 1
			if exp_key.type_expression then
				current_environment.PushAnalyzerEnvironment(self, "typesystem")
				local contract = self:AnalyzeExpression(exp_key.type_expression)
				current_environment.PopAnalyzerEnvironment(self)

				-- local b: T = a, b is the table that a is, seen through T
				local lens = false
				local narrower = false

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
					narrower = is_narrower_value(self, val, contract)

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
						val = type_values.NewValueOfType(self, contract)
					-- we copy the literalness of the contract so that
					-- local a: number = 1
					-- becomes
					-- local a: number = number
					elseif not lens and not narrower then
						val = val:CopyLiteralness(contract)
					end

					if val.Type == "table" and contract.Type == "table" then
						-- coerce any untyped functions based on contract
						val:CoerceUntypedFunctions(contract)
					end

					if val.Type == "function" and contract.Type == "function" then
						local input, output = contract:GetInputSignature(), contract:GetOutputSignature()

						-- a function that says what it takes and returns keeps it, it is checked against the contract
						if
							input and
							output and
							not val:IsExplicitInputSignature() and
							val:IsCallbackSubsetOf(contract)
						then
							val:SetInferredInputSignature(input:Copy())
							val:SetOutputSignature(output:Copy())
							val:SetArgumentsInferred(true)
						end
					end

					-- point at the value that doesn't fit, or at the declaration when it isn't one to one
					analyzer_state.PushCurrentExpression(self, statement.right and statement.right[left_pos] or exp_key)
					error_handling.ErrorIfFalse(
						self,
						check_type_against_contract(val, contract, is_written_table(statement.right and statement.right[left_pos]))
					)
					analyzer_state.PopCurrentExpression(self)
				else
					if contract.Type == "tuple" and contract:HasOneValue() then
						contract = contract:GetWithNumber(1) or contract
					end
				end

				-- we set a's contract to be number
				if lens and not narrower then
					val = lens:NewLens(contract)
				elseif not narrower then
					set_contract(val, contract)
				end

				-- this is for "local a: number" without the right side being assigned
				if not right[left_pos] then
					-- make a copy of the contract and use it
					-- so the value can change independently from the contract
					-- a class type is not a value, a copy of a union keeps the class types in it
					if
						current_environment.IsRuntime(self) and
						(
							contract.Type == "table" and
							contract:IsClassType() or
							contract.Type == "union" and
							contract:HasClassType()
						)
					then
						val = type_values.NewValueOfType(self, contract)
					else
						-- the tables of it too, what is written to the value is not written to what it is declared as
						val = contract:Copy(nil, true)
					end

					set_contract(val, contract)
				end

				declared = contract
			end

			-- used by the emitter
			node_results.AssociateType(self, exp_key, val)

			if val.Type == "table" then
				val:SetAnalyzerEnvironment(current_environment.GetCurrentAnalyzerEnvironment(self))
			end

			-- if all is well, create or mutate the value
			if statement.Type == "statement_local_assignment" then
				local immutable = false

				if statement:GetToken("const") then
					immutable = true
				elseif exp_key.attribute then
					if exp_key.attribute.value == "const" or exp_key.attribute.sub_type == "const" then
						immutable = true
					end
				end

				if exp_key:HasModifier("const") then immutable = true end

				-- local assignment: local a = 1
				local result_upvalue = variables.CreateLocalValue(self, assert(exp_key.value):GetValueString(), val, immutable, exp_key, tuple_sources[left_pos])

				if exp_key.type_expression then
					result_upvalue:SetDeclaredContract(declared)
				end

				local outside_kinds = not immutable and self.outside_assignments.locals[exp_key]

				if outside_kinds then
					table.insert(self.outside_assigned_upvalues, outside_assignments.New(result_upvalue, outside_kinds))
				end

				if alias_states[left_pos] then
					self.narrowing:StoreAlias(self, alias_states[left_pos], result_upvalue)
				end

				local source = tuple_sources[left_pos]

				if source then
					table.insert(tuple_members, {upvalue = result_upvalue, source = source})
				end
				local arithmetic = statement.right and statement.right[left_pos]

				if arithmetic and arithmetic.Type == "expression_binary_operator" then
					self.narrowing:StoreArithmeticFact(self, result_upvalue, arithmetic)
				elseif arithmetic then
					self.narrowing:StoreCopyFact(self, refinement.RootPath(result_upvalue), arithmetic)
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
					local compound_str = assert(statement:GetToken("=")):GetValueString()
					local base_op = compound_str:sub(1, compound_str:len() - 1)
					-- The LHS is a chain of "." binary operators
					-- x.y.z.field = ((x . y) . z) . field
					-- We need to get the object (x.y.z) and the key (field)
					local obj_expr = exp_key.left
					local field_name = assert(assert(exp_key.right).value):GetValueString()
					-- Analyze the object once
					local obj = self:AnalyzeExpression(obj_expr)
					-- Get the current value at obj[field_name]
					local field_val = error_handling.Assert(self, self:IndexOperator(obj, LString(field_name)))
					-- Analyze the right side
					local right_val = self:AnalyzeExpression(assert(assert(statement.right)[1]))
					-- Apply the binary operation
					local result = error_handling.AssertWithNode(self, exp_key, BinaryWithUnion(self, exp_key, field_val, right_val, base_op))
					-- Write result back
					analyzer_state.PushCurrentExpression(self, statement.left[1])
					self:NewIndexOperator(obj, LString(field_name), result)

					analyzer_state.PopCurrentExpression(self)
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
					local compound_str = assert(statement:GetToken("=")):GetValueString()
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

						if current_environment.IsRuntime(self) then idx_key = error_handling.GetFirstValue(self, idx_key) or Nil() end

						-- Read current value at obj[idx_key]
						local current_val = error_handling.Assert(self, self:IndexOperator(obj, idx_key))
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
							right = assert(statement.right)[1],
							parent = statement,
						}
						-- We need to analyze the binary op with current_val as the left operand
						-- Reuse BinaryWithUnion pattern: analyze left and right, then combine
						local right_val = self:AnalyzeExpression(assert(assert(statement.right)[1]))
						local result = error_handling.AssertWithNode(self, bop, BinaryWithUnion(self, bop, current_val, right_val, base_op))
						-- Write result back
						analyzer_state.PushCurrentExpression(self, statement.left[1])
						self:NewIndexOperator(obj, idx_key, result)

						analyzer_state.PopCurrentExpression(self)
					end
				elseif
					statement.is_compound_assignment and
					statement.right and
					exp_key.Type == "expression_value" and
					#statement.left == 1
				then
					-- compound assignment: a += 1, a *= 2, etc.
					-- Extract base operator from compound token (e.g., "+=" -> "+")
					local compound_str = assert(statement:GetToken("=")):GetValueString()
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
						right = assert(statement.right)[1],
						parent = statement,
					}--[[# as Nodes["expression_binary_operator"] ]] -- what the binary operation reads of a node is what is set here
					-- Analyze the binary operation to get the result type
					local result = error_handling.AssertWithNode(self, bop, Binary(self, bop))
					-- Assign the result back to the variable
					val = result
					local upvalue = variables.SetLocalOrGlobalValue(self, key, val, nil, exp_key)

					-- the result can be a value that is not only of this (1 + 1 is the 2 every LNumber(2) gives)
					if upvalue and upvalue.Type == "upvalue" then
						analyzer_state.MapTypeToNode(self, upvalue, exp_key)
					elseif upvalue then
						analyzer_state.MapGlobalToNode(self, current_environment.GetCurrentAnalyzerEnvironment(self), exp_key.value:GetValueString(), exp_key)
					end
				elseif exp_key.Type == "expression_value" then
					-- plain assignment: a = 1
					if current_environment.IsRuntime(self) then -- check for any previous upvalues
						-- what the variable was declared with says what it can be, not what it is narrowed to here, a global is
						-- declared in the typesystem
						local upvalue = variables.FindLocalUpvalue(self, key)
						local contract

						if upvalue then
							contract = upvalue:GetDeclaredContract()
						else
							contract = environment.GetGlobalEnvironment(self, "typesystem"):Get(key)
						end

						-- nothing, from code that is not reached with any value, is not checked against it
						if contract and not (val.Type == "union" and val:IsEmpty()) then
							if contract.Type == "tuple" then
								contract = error_handling.GetFirstValue(self, contract)
							end

							if contract then
								-- b = a where b is declared with a contract, b is the table that a is, seen through it
								local lens = val.Type == "table" and
									contract.Type == "table" and
									statement.right and
									statement.right[left_pos] and
									statement.right[left_pos].Type ~= "expression_table" and
									val
								local narrower = is_narrower_value(self, val, contract)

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
									val = type_values.NewValueOfType(self, contract)
								elseif not lens and not narrower then
									val = val:CopyLiteralness(contract)
								end

								analyzer_state.PushCurrentExpression(self, exp_key)
								error_handling.ErrorIfFalse(
									self,
									check_type_against_contract(val, contract, is_written_table(statement.right and statement.right[left_pos]))
								)
								analyzer_state.PopCurrentExpression(self)

								if lens and not narrower then
									val = lens:NewLens(contract)
								elseif not narrower then
									set_contract(val, contract)
								end
							end
						end
					end

					if current_environment.IsTypesystem(self) then
						local declared = variables.FindLocalUpvalue(self, key)

						if declared then
							resolve_deferred(declared:GetValue(), val)
						else
							resolve_deferred(environment.GetGlobalEnvironment(self, "typesystem"):Get(key), val)
						end
					end

					local val = variables.SetLocalOrGlobalValue(self, key, val, nil, exp_key, tuple_sources[left_pos])

					if val and val.Type == "upvalue" and tuple_sources[left_pos] then
						table.insert(tuple_members, {upvalue = val, source = tuple_sources[left_pos]})
					end

					if val and val.Type == "upvalue" and statement.right and statement.right[left_pos] then
						self.narrowing:StoreCopyFact(self, refinement.RootPath(val), statement.right[left_pos])
					end
					if val and val.Type == "upvalue" then
						analyzer_state.MapTypeToNode(self, val, exp_key)
					elseif val then
						analyzer_state.MapGlobalToNode(self, current_environment.GetCurrentAnalyzerEnvironment(self), exp_key.value:GetValueString(), exp_key)
					end
				else
					-- TODO: refactor out to mutation assignment?
					-- index assignment: foo[a] = 1
					local obj = self:AnalyzeExpression(exp_key.left)

					if current_environment.IsRuntime(self) then key = error_handling.GetFirstValue(self, key) or Nil() end

					if current_environment.IsTypesystem(self) and obj.Type == "table" then
						resolve_deferred(obj:Get(key), val)
					end

					analyzer_state.PushCurrentExpression(self, exp_key)
					self:NewIndexOperator(obj, key, val)
					local target = statement.right and statement.right[left_pos] and refinement.PathOf(self, exp_key)

					if target then
						self.narrowing:StoreCopyFact(self, target, statement.right[left_pos])
					end

					analyzer_state.PopCurrentExpression(self)
				end
			end
		end

		if tuple_members[2] then
			self.narrowing:StoreTupleFact(self, tuple_members)
		end
	end,
}
