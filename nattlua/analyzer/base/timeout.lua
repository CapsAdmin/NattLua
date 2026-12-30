--[[#local type { Analyzer } = import("~/nattlua/analyzer/meta.lua")]]

local ipairs = ipairs
local pairs = pairs
local tostring = tostring
local io = io
local table = _G.table
local analyzer_state = require("nattlua.analyzer.base.analyzer_state")
local error_handling = require("nattlua.analyzer.base.error_handling")
local error_messages = require("nattlua.error_messages")
local memory = require("nattlua.other.memory")
local timeout = {}
local default_max_iterations = 200000
local default_max_time_seconds = 20
local checkpoint_iterations = 1024
local checkpoint_seconds = 0.01

local function sort(a, b)
	return a.count > b.count
end

local os_clock = os.clock

-- the analyzer is used again after its analysis, to show the types it made. The limits of the analysis are not the ones of
-- that, and it can have ended at one of them
function timeout.Restart(self--[[#: Analyzer]], max_time_seconds--[[#: number]])--[[#: nil]]
	self.start_time = false
	self.check_count = 0
	self.last_checkpoint_count = 0
	self.last_checkpoint_time = false
	self.timeout = false
	self.out_of_memory = false
	self.config.max_time_seconds = max_time_seconds
	self.config.max_memory_mb = nil
end

function timeout.CheckTimeout(self--[[#: Analyzer]])
	local start_prof = os_clock()

	if not self.start_time then
		self.start_time = start_prof
		self.last_checkpoint_time = start_prof
	end

	-- how much work is too much depends on what is analyzed, the whole project is a lot more
	-- than a file
	local max_iterations = self.config.max_iterations or default_max_iterations
	local max_time_seconds = self.config.max_time_seconds or default_max_time_seconds
	self.check_count = (self.check_count or 0) + 1
	local count = self.check_count
	local elapsed = start_prof - self.start_time
	local callback = self.config.check_timeout

	if
		callback and
		(
			count - (
				self.last_checkpoint_count or
				0
			) >= checkpoint_iterations or
			start_prof - (
				self.last_checkpoint_time or
				start_prof
			) >= checkpoint_seconds
		)
	then
		self.last_checkpoint_count = count
		self.last_checkpoint_time = start_prof
		callback(self, count, elapsed)
	end

	-- what catches the error goes on, to the next statement where it is raised again
	if self.out_of_memory then error(self.out_of_memory, 0) end

	if
		self.config.max_memory_mb and
		memory.is_heap_over(self.config.max_memory_mb--[[# as number]])
	then
		self.out_of_memory = "out of memory (the limit is " .. self.config.max_memory_mb .. "MB), stopping execution"
		error_handling.FatalError(self, self.out_of_memory)
	end

	if count < max_iterations and elapsed < max_time_seconds then return end

	local crawled = self.timeout or {}
	self.timeout = crawled
	local node = analyzer_state.GetCurrentStatement(self)

	if not node then return end

	crawled[node] = (crawled[node] or 0) + 1

	if count < max_iterations and elapsed < max_time_seconds then return end

	local top = {}

	for node, count in pairs(crawled) do
		if count > 5 then table.insert(top, {node = node, count = count}) end
	end

	table.sort(top, sort)

	for i, info in ipairs(top) do
		if i > 10 then break end

		error_handling.Warning(self, error_messages.analyzer_timeout(info.count, info.node))
		io.write(tostring(info.node), " was crawled ", info.count, " times\n")
	end

	error_handling.FatalError(
		self,
		"too many iterations (" .. count .. ") or timeout (" .. elapsed .. "s > " .. max_time_seconds .. "s), stopping execution"
	)
end

return timeout
