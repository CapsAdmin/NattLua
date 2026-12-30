--ANALYZE
local table = _G.table
local type = _G.type
local ipairs = _G.ipairs
local table_insert = table.insert
local table_concat = table.concat
local tostring = _G.tostring
local callstack = require("nattlua.other.callstack")
local error_messages = {}
--[[#local type { TypeObject } = import("~/nattlua/types/type_object.lua")]]
--[[#local type { Node } = import("~/nattlua/parser/node.lua")]]
--[[#local type { TUpvalue } = import("~/nattlua/analyzer/base/upvalue.lua")]]
-- what a message is made of, in the order it is written. A reason in it is why the rest is so
--[[#local type Reason = {[number] = string | number | TypeObject | self}]]
--[[#type error_messages.Reason = Reason]]

-- a type can be an arbitrarily large structure, and a message that fills the screen with it
-- hides the part that explains what is wrong
local MAX_TYPE_LENGTH = 300
local MAX_LINK_TYPE_LENGTH = 80
local MAX_TYPES_IN_TEXT = 1000
-- while it is a number, the text of a table, tuple, union or function type can stop a little after this
-- many characters: what it gives is then longer than it, and the same as the whole text up to it. A
-- message only shows the start of a large type, which is then all that is made of it
error_messages.type_string_limit = false--[[# as false | number]]
-- how many more tables and unions are looked at for it. A limit on the text is not one on the work, as all of the members
-- of a union are needed to order them, and theirs in turn
error_messages.type_string_budget = 0--[[# as number]]
-- the text of a table with a __tostring is what calling it gives, which is slow when there are many types to show
error_messages.type_string_calls = true--[[# as boolean]]
-- while a subset check runs quietly (see shared.IsSubsetOf) the reasons it builds are not kept, as most checks that
-- fail are tries of one member of a union among others, so the builders it uses give this instead
error_messages.quiet = false--[[# as boolean]]
local QUIET = {"(the reason was not kept)"}--[[# as Reason]]
error_messages.QUIET = QUIET

-- the wording that messages share, so tests can name it ({mismatch}) instead of repeating it. A function takes the
-- number that follows the name in the test ({argument 2})
local phrases = {
	mismatch = "does not match",
	because = "because",
	no_key = "has no key",
	key_not_allowed = "is not allowed by",
	the_key = "key",
	cannot_index = "cannot index",
	cannot_be_called = "cannot be called",
	does_not_exist = "does not exist",
	not_defined = "is not defined",
	argument = function(i--[[#: number]]) return "argument #" .. i .. ":" end,
	["return"] = function(i--[[#: number]]) return "return #" .. i .. ":" end,
}
error_messages.phrases = phrases

-- expands {name} in the text a test expects to the phrase. With escape (the default) the phrase is escaped to match
-- literally in a Lua pattern, without it the text is for a plain comparison. {any} is any text, for a pattern
function error_messages.ExpandPhrases(text--[[#: string]], escape--[[#: boolean | nil]])--[[#: string]]
	return (
		text:gsub("{([%l_]+) ?(%d*)}", function(name--[[#: string]], number--[[#: string]])--[[#: string]]
			if name == "any" and escape ~= false then return ".-" end

			local entry = phrases[name]

			if not entry then error("unknown phrase {" .. name .. "}", 2) end

			local phrase = (
				type(entry) == "function" and
				entry(tonumber(number)--[[# as number]]) or
				entry
			)--[[# as string]]

			if escape == false then return phrase end

			return (phrase:gsub("%p", "%%%0"))
		end)
	)
end

-- whether there is no more to look at for the text of a type, which counts the one that asks
function error_messages.IsOverTypeStringBudget()--[[#: boolean]]
	if not error_messages.type_string_limit then return false end

	error_messages.type_string_budget = error_messages.type_string_budget - 1
	return error_messages.type_string_budget < 0
end

-- the start of the text of a type, or of a variable. The whole text of types that refer to each other can be too long to ever be made
function error_messages.TypeToString(obj--[[#: TypeObject | TUpvalue]], max_length--[[#: number]], without_calls--[[#: boolean | nil]])--[[#: string]]
	local prev_calls = error_messages.type_string_calls
	local prev = error_messages.type_string_limit
	local prev_budget = error_messages.type_string_budget
	error_messages.type_string_limit = max_length + 1
	error_messages.type_string_budget = MAX_TYPES_IN_TEXT
	error_messages.type_string_calls = not without_calls
	local ok, str = pcall(tostring, obj)
	error_messages.type_string_limit = prev
	error_messages.type_string_budget = prev_budget
	error_messages.type_string_calls = prev_calls

	if not ok then error(str, 0) end

	if #str <= max_length then return str end

	local cut = max_length

	-- don't cut in the middle of a multibyte character
	while cut > 1 do
		local byte = str:byte(cut + 1)

		if not byte or byte < 0x80 or byte >= 0xC0 then break end

		cut = cut - 1
	end

	return str:sub(1, cut) .. " ..."
end

-- the links of a chain that are followed by what explains them only say what failed, which a short form of a large type
-- does, and the last link keeps the type that the reader has to look at
function error_messages.ErrorMessageToString(tbl--[[#: Reason | string]])--[[#: string]]
	if type(tbl) == "string" then return tbl end

	local max_length = MAX_TYPE_LENGTH

	for _, v in ipairs(tbl) do
		if v == phrases.because then
			max_length = MAX_LINK_TYPE_LENGTH

			break
		end
	end

	local out = {}

	for _, v in ipairs(tbl) do
		if type(v) == "table" then
			if v.Type then
				table_insert(out, error_messages.TypeToString(v, max_length))
			else
				table_insert(out, error_messages.ErrorMessageToString(v))
			end
		else
			table_insert(out, tostring(v))
		end
	end

	return table_concat(out, " ")
end

function error_messages.because(msg--[[#: Reason]], reason--[[#: Reason | string]])--[[#: Reason]]
	if error_messages.quiet then return QUIET end

	-- a reason that starts with the message again says all of it
	if type(reason) == "table" and #reason >= #msg then
		local same = true

		for i = 1, #msg do
			if msg[i] ~= reason[i] then
				same = false

				break
			end
		end

		if same then return reason end
	end

	table_insert(msg, phrases.because)
	table_insert(msg, reason)
	return msg
end

-- how many reasons are nested in a reason. Types are tables too, but they have a Type
function error_messages.ReasonDepth(reason--[[#: Reason | string | number | TypeObject]])--[[#: number]]
	if type(reason) ~= "table" or reason.Type then return 0 end

	local depth = 0

	for i = 1, #reason do
		local d = error_messages.ReasonDepth(reason[i])

		if d > depth then depth = d end
	end

	return depth + 1
end

function error_messages.argument(i--[[#: number]], reason--[[#: Reason | string]])
	return {phrases.argument(i), reason}
end

function error_messages.return_(i--[[#: number]], reason--[[#: Reason | string]])
	return {phrases["return"](i), reason}
end

function error_messages.table_key(reason--[[#: Reason | string]])
	if error_messages.quiet then return QUIET end

	return {phrases.the_key, reason}
end

function error_messages.unknown_special_field(key--[[#: TypeObject]])--[[#: Reason]]
	return {"the special field", key, phrases.does_not_exist}
end

function error_messages.special_field_at_runtime(key--[[#: TypeObject]])--[[#: Reason]]
	return {"the special field", key, "is only known to the typesystem, read it with local type"}
end

do -- string pattern
	function error_messages.string_pattern_invalid_construction(a--[[#: TypeObject]])--[[#: Reason]]
		return {
			"string pattern must be a string literal, but",
			error_messages.subset(a, "literal string"),
		}
	end

	function error_messages.string_pattern_match_fail(a--[[#: TypeObject]], pattern--[[#: string]])--[[#: Reason]]
		if error_messages.quiet then return QUIET end

		return {
			"cannot find",
			a,
			"in pattern \"",
			pattern,
			"\"",
		}
	end

	function error_messages.string_pattern_type_mismatch(a--[[#: TypeObject]])--[[#: Reason]]
		if error_messages.quiet then return QUIET end

		return {
			"to compare against a string pattern,",
			a,
			"must be a string literal, but",
			error_messages.subset(a, "literal string"),
		}
	end
end

do -- type errors
	-- proper subset is the same as <, while subset is the same as <=
	function error_messages.invalid_table_index(val--[[#: TypeObject]])--[[#: Reason]]
		if error_messages.quiet then return QUIET end

		return {"table index is", val}
	end
end

do -- modifier errors
	function error_messages.unique_type_type_mismatch(a--[[#: TypeObject]], b--[[#: TypeObject]])--[[#: Reason]]
		if error_messages.quiet then return QUIET end

		return {a, "is a unique type but", b, "is not"}
	end

	function error_messages.unique_type_mismatch(a--[[#: TypeObject]], b--[[#: TypeObject]])--[[#: Reason]]
		if error_messages.quiet then return QUIET end

		return {a, "is not the same unique type as", b}
	end

	function error_messages.unique_must_be_table(a--[[#: TypeObject]])--[[#: Reason]]
		return {a, "must be a table"}
	end
end

do -- index errors
	-- what is indexed is a nil, a boolean or a number, which has no keys at all, and that is the same for
	-- reading and for assigning
	function error_messages.undefined_set(self--[[#: TypeObject]], key--[[#: TypeObject]])--[[#: Reason]]
		return {phrases.cannot_index, self, "with", key}
	end

	function error_messages.undefined_get(self--[[#: TypeObject]], key--[[#: TypeObject]])--[[#: Reason]]
		return {phrases.cannot_index, self, "with", key}
	end

	function error_messages.table_index(a--[[#: TypeObject]], b--[[#: TypeObject | string | number]])--[[#: Reason]]
		if error_messages.quiet then return QUIET end

		return {a, phrases.no_key, b}
	end

	function error_messages.undefined_identifier(name--[[#: string]], is_type--[[#: boolean]])--[[#: Reason]]
		if is_type then return {"type", "\"" .. name .. "\"", phrases.not_defined} end

		return {"global", "\"" .. name .. "\"", phrases.not_defined}
	end

	function error_messages.key_not_in_contract(key--[[#: TypeObject]], contract--[[#: TypeObject]])--[[#: Reason]]
		if error_messages.quiet then return QUIET end

		return {phrases.the_key, key, phrases.key_not_allowed, contract}
	end

	function error_messages.key_missing_contract(key--[[#: TypeObject]], contract--[[#: TypeObject]])--[[#: Reason]]
		return {key, "is missing from", contract}
	end

	function error_messages.numerically_indexed(obj--[[#: TypeObject]])--[[#: Reason]]
		return {obj, "is not numerically indexed"}
	end

	function error_messages.missing_index(i--[[#: number]])--[[#: Reason]]
		if error_messages.quiet then return QUIET end

		return {"index", i, phrases.does_not_exist}
	end

	function error_messages.index_string_attempt(self--[[#: TypeObject]], key--[[#: TypeObject]])--[[#: Reason]]
		return {self, phrases.no_key, key}
	end
end

do -- union errors
	function error_messages.union_key_empty()--[[#: Reason]]
		if error_messages.quiet then return QUIET end

		return {"union key is empty"}
	end

	function error_messages.empty_union()--[[#: Reason]]
		return {"union is empty"}
	end
end

do -- subset errors
	function error_messages.table_subset(key--[[#: TypeObject]])--[[#: Reason]]
		if error_messages.quiet then return QUIET end

		return {"field", key, phrases.mismatch}
	end

	-- the value of a field is a different literal than the one wanted, which is all there is to say of it
	function error_messages.table_literal(key--[[#: TypeObject]], a--[[#: TypeObject]], b--[[#: TypeObject]])--[[#: Reason]]
		if error_messages.quiet then return QUIET end

		return {"field", key, "is", a, "which", phrases.mismatch, b}
	end

	function error_messages.subset(a--[[#: TypeObject | string]], b--[[#: TypeObject | string]])--[[#: Reason]]
		if error_messages.quiet then return QUIET end

		return {a, phrases.mismatch, b}
	end

	function error_messages.metatable_subset(a--[[#: TypeObject]], b--[[#: TypeObject]])--[[#: Reason]]
		if error_messages.quiet then return QUIET end

		return {a, phrases.mismatch, b, "because its metatable is not the one of", b, "or one that falls back to it"}
	end
end

do -- operator errors
	function error_messages.invalid_type_call(obj--[[#: TypeObject]])--[[#: Reason]]
		return {obj, phrases.cannot_be_called}
	end

	function error_messages.operation(op--[[#: string]], subject--[[#: string]])--[[#: Reason]]
		return {"cannot", op, subject}
	end

	function error_messages.binary(op--[[#: string]], l--[[#: TypeObject]], r--[[#: TypeObject]])--[[#: Reason]]
		return {
			l,
			op,
			r,
			"is not a valid binary operation",
		}
	end

	function error_messages.prefix(op--[[#: string]], l--[[#: TypeObject]])--[[#: Reason]]
		return {op, l, "is not a valid prefix operation"}
	end

	function error_messages.postfix(op--[[#: string]], r--[[#: TypeObject]])--[[#: Reason]]
		return {op, r, "is not a valid postfix operation"}
	end

	function error_messages.no_operator(op--[[#: string]], self--[[#: TypeObject]])--[[#: Reason]]
		return {"no operator", op, "on", self}
	end

	function error_messages.union_contains_non_callable(obj--[[#: TypeObject]], v--[[#: TypeObject]])--[[#: Reason]]
		return {"union", obj, "contains uncallable object", v}
	end
end

function error_messages.global_assignment(key--[[#: TypeObject]], val--[[#: TypeObject]])--[[#: Reason]]
	return {"_G[", key, "] = ", val}
end

function error_messages.if_always_false()--[[#: Reason]]
	return {"if condition is always false"}
end

function error_messages.if_always_true()--[[#: Reason]]
	return {"if condition is always true"}
end

function error_messages.if_else_always_true()--[[#: Reason]]
	return {"else part of if condition is always true"}
end

function error_messages.destructure_assignment(type_name--[[#: string]])--[[#: Reason]]
	return {"expected a table on the right hand side, got", type_name}
end

function error_messages.destructure_assignment_missing(name--[[#: string]])--[[#: Reason]]
	return {"field", name, phrases.does_not_exist}
end

function error_messages.loop_always_false()--[[#: Reason]]
	return {"loop expression is always false"}
end

function error_messages.loop_always_true()--[[#: Reason]]
	return {"loop expression is always true"}
end

function error_messages.too_many_iterations()--[[#: Reason]]
	return {"too many iterations"}
end

function error_messages.useless_while_loop()--[[#: Reason]]
	return {"while loop only executed once"}
end

function error_messages.useless_repeat_loop()--[[#: Reason]]
	return {"repeat loop only executed once"}
end

function error_messages.too_many_arguments()--[[#: Reason]]
	return {"too many arguments"}
end

function error_messages.too_few_arguments()--[[#: Reason]]
	return {"too few arguments"}
end

function error_messages.integer_key(key--[[#: TypeObject]])--[[#: Reason]]
	return {
		"the key ",
		key,
		" is a cdata object and not a value, an other ",
		key,
		" is a different key",
	}
end

function error_messages.untyped_argument()--[[#: Reason]]
	return {"argument is untyped"}
end

function error_messages.argument_mutation(i--[[#: number]], arg--[[#: TypeObject]])--[[#: Reason]]
	return {
		"argument #" .. i,
		arg,
		"can be mutated by external call",
	}
end

function error_messages.readonly_field(key--[[#: TypeObject]])--[[#: Reason]]
	return {"cannot write to the readonly field", key}
end

function error_messages.argument_contract_mutation(obj--[[#: TypeObject]], contract--[[#: TypeObject]])--[[#: Reason]]
	return {
		"cannot mutate argument",
		obj,
		"with contract",
		contract,
	}
end

function error_messages.analyzer_timeout(count--[[#: number]], node--[[#: Node]])--[[#: Reason]]
	return {tostring(node), " was crawled ", count, " times"}
end

-- function_node is where the function that was called so often is, calls of functions without types
-- are analyzed each time so after this many they use the result of the previous ones
function error_messages.function_call_limit(function_node--[[#: Node | false | nil]])--[[#: Reason]]
	local reason = {"function"}--[[# as Reason]]

	if function_node then
		local start, stop = function_node:GetStartStop()
		local info = function_node:GetCode():SubPosToLineChar(start, stop)
		table_insert(reason, "at " .. function_node:GetCode():GetName() .. ":" .. info.line_start)
	end

	table_insert(
		reason,
		"analyzed 50 times, further calls will use cached result. A function without types for its arguments is analyzed on every call"
	)
	return reason
end

function error_messages.const_assignment(key--[[#: TypeObject]])--[[#: Reason]]
	return {"cannot assign to const variable", key}
end

function error_messages.const_redeclaration(key--[[#: string]])--[[#: Reason]]
	return {"cannot redeclare const variable", key}
end

function error_messages.invalid_number(value--[[#: string]])--[[#: Reason]]
	return {"unable to convert", value, "to number"}
end

function error_messages.plain_error(msg--[[#: string]])--[[#: Reason]]
	return {msg}
end

function error_messages.analyzer_error(msg--[[#: string]], trace--[[#: string | nil]])--[[#: Reason]]
	return {msg, " at ", trace or callstack.traceback()}
end

function error_messages.too_many_combinations(total--[[#: number]], max--[[#: number]])--[[#: Reason]]
	return {"too many argument combinations (", total, " > ", max, ")"}
end

do
	function error_messages.analyzer_callstack_too_deep(len1--[[#: number]], len2--[[#: number]])
		return {
			"call stack is too deep. ",
			len1,
			" analyzer call frames and ",
			len2,
			" lua call stack frames ",
		}
	end

	function error_messages.recursion_limit_reached()
		return {"recursion limit reached"}
	end
end

return error_messages
