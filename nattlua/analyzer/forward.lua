-- types that are declared before what they are is, as the files that say it refer to each other: variables and tables
-- have a mutator, which has mutations in scopes, which have variables. The file that has all of one says what it is, and
-- what was made with it is that from then on, like TypeObject in type_object.lua
local forward = {}
--[[#local type LexicalScope = deferred]]
--[[#local type VariableMutator = deferred]]
--[[#local type TableMutator = deferred]]
-- what Snapshot of the mutator of a table gives
--[[#local type MutatorSnapshot = deferred]]
-- what refinement.lua keeps of a variable, and of the table that is the environment
--[[#local type RefinementPath = deferred]]
-- what the changes of a field are kept by, which GetHashForMutationTracking gives of its key
--[[#local type MutationKey = deferred]]
--[[#type forward.LexicalScope = LexicalScope]]
--[[#type forward.VariableMutator = VariableMutator]]
--[[#type forward.TableMutator = TableMutator]]
--[[#type forward.MutatorSnapshot = MutatorSnapshot]]
--[[#type forward.RefinementPath = RefinementPath]]
--[[#type forward.MutationKey = MutationKey]]
return forward
