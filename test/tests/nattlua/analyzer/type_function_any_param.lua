-- generic functions whose return type is a type function of their type parameters, also through a module table
-- ============================================================
-- BASELINE: single file, direct call — should work
-- ============================================================
analyze[[
    local type function Wrapper<|T: any, E: any|>
        return {
            ["ok"] = true,
            ["value"] = T,
        } | {
            ["ok"] = false,
            ["error"] = E,
        }
    end

    local function ok<|T: any|>(value: T): Wrapper<|T, any|>
        return {ok = true, value = value}
    end

    local r = ok<|number|>(42)
    attest.equal<|r, Wrapper<|number, any|>|>
]]
-- ============================================================
-- BASELINE: exported through a module table, called in same file
-- ============================================================
analyze[[
    local type function Wrapper<|T: any, E: any|>
        return {
            ["ok"] = true,
            ["value"] = T,
        } | {
            ["ok"] = false,
            ["error"] = E,
        }
    end

    local M = {}

    local function ok<|T: any|>(value: T): Wrapper<|T, any|>
        return {ok = true, value = value}
    end
    M.ok = ok

    -- Call through the module table
    local r = M.ok<|number|>(42)
]]
-- ============================================================
-- BUG: type param in return type annotation of generic function
-- resolves to _G lookup instead of the type function's scope
-- ============================================================
-- Test A: Existing passing test from generics.lua — no return type annotation, the body sees a and b as any
analyze[[
    local function foo<|A: any, B: any|>(a: A, b: B)
        return a, b
    end
    local x,y = foo<|number, number|>(1, 2)
    attest.equal(x, _ as any)
    attest.equal(y, _ as any)
]]
-- Test B: Copy of existing passing test from generics.lua — WITH return type
analyze[[
    local function sorted_keys<|A: any, B: any|>(m: {[A] = B}): ({[number] = A})
        local keys = {}
        for k, _ in pairs(m) do
            table.insert(keys, k)
        end
        table.sort(keys)
        return keys
    end

    local keys = sorted_keys<|string, string|>({foo = "123", bar = "123", faz = "123"})
    attest.equal<|keys, {[number] = string}|>
]]
-- Test C: Bare T as return type
analyze[[
    local function identity<|T: any|>(value: T): T
        return value
    end
    local x = identity(42)
    attest.equal(x, _ as number)
]]
-- Test D: Parenthesized (T) as return type
analyze[[
    local function identity<|T: any|>(value: T): (T)
        return value
    end
    local x = identity(42)
    attest.equal(x, _ as number)
]]
-- Test E: T inside a table in return type — like sorted_keys
analyze[[
    local function wrap<|T: any|>(value: T): ({["v"] = T})
        return {v = value}
    end
    local x = wrap(42)
    attest.equal(x.v, _ as number)
]]
-- Test F: Multiple return values with T
analyze[[
    local function dup<|T: any|>(value: T): (T, T)
        return value, value
    end
    local x, y = dup(42)
    attest.equal(x, _ as number)
    attest.equal(y, _ as number)
]]
-- ============================================================
-- Multiple generic params, only some used in return type
-- ============================================================
analyze[[
    local type function Wrapper<|T: any, E: any|>
        return {
            ["ok"] = true,
            ["value"] = T,
        } | {
            ["ok"] = false,
            ["error"] = E,
        }
    end

    local function ok<|T: any|>(value: T): Wrapper<|T, any|>
        return {ok = true, value = value}
    end

    local function err<|E: any|>(error: E): Wrapper<|any, E|>
        return {ok = false, error = error}
    end

    local function unwrap<|T: any, E: any|>(result: Wrapper<|T, E|>): T
        if result.ok then
            return result.value as T
        end
        error("unwrap failed" as any)
    end

    local r = ok<|number|>(42)
    local val = unwrap<|number, any|>(r)
    attest.equal(val, _ as number)
]]
-- ============================================================
-- Chaining: generic function that calls another generic function
-- internally, both using type function return types
-- ============================================================
analyze[[
    local type function Wrapper<|T: any, E: any|>
        return {
            ["ok"] = true,
            ["value"] = T,
        } | {
            ["ok"] = false,
            ["error"] = E,
        }
    end

    local function ok<|T: any|>(value: T): Wrapper<|T, any|>
        return {ok = true, value = value}
    end

    -- map calls ok internally with a different type parameter
    local function map<|T: any, U: any, E: any|>(
        result: Wrapper<|T, E|>,
        fn: function=(T)>(U)
    ): Wrapper<|U, E|>
        if result.ok then
            return ok<|U|>(fn(result.value))
        end
        return {ok = false, error = result.error}
    end

    local r = ok<|number|>(42)
    local r2 = map<|number, string, any|>(r, function(n: number): string
        return tostring(n)
    end)
]]
-- collect: passing multiple generic function results in a table
analyze[[
    local type function Wrapper<|T: any, E: any|>
        return {
            ["ok"] = true,
            ["value"] = T,
        } | {
            ["ok"] = false,
            ["error"] = E,
        }
    end

    local function ok<|T: any|>(value: T): Wrapper<|T, any|>
        return {ok = true, value = value}
    end

    local function collect<|T: any, E: any|>(
        results: List<|Wrapper<|T, E|>|>
    ): Wrapper<|List<|T|>, E|>
        local values = {} as List<|T|>
        for i = 1, #results do
            local r = assert(results[i])
            if not r.ok then
                return {ok = false, error = r.error}
            end
            values[i] = r.value
        end
        return ok<|List<|T|>|>(values)
    end

    local batch = collect<|number, string|>({
        [1] = ok<|number|>(1),
        [2] = ok<|number|>(2),
        [3] = ok<|number|>(3),
    })
    attest.equal(batch, _ as Wrapper<|List<|number|>, string|>)
]]
