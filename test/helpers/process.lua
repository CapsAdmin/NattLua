-- a child process with a pipe for each of stdin, stdout and stderr, which is what an editor has of a
-- language server. Reading waits for a time, as nothing here is allowed to wait forever
local ffi = require("ffi")
ffi.cdef[[
typedef int pid_t;
typedef long ssize_t;
typedef unsigned long nfds_t;
struct pollfd {
	int fd;
	short events;
	short revents;
};
int pipe(int fds[2]);
int close(int fd);
ssize_t read(int fd, void *buf, size_t count);
ssize_t write(int fd, const void *buf, size_t count);
int poll(struct pollfd *fds, nfds_t nfds, int timeout);
int kill(pid_t pid, int sig);
pid_t waitpid(pid_t pid, int *status, int options);
int posix_spawnp(pid_t *pid, const char *file, const void *file_actions, const void *attrp, char *const argv[], char *const envp[]);
int posix_spawn_file_actions_init(void *file_actions);
int posix_spawn_file_actions_adddup2(void *file_actions, int fd, int newfd);
int posix_spawn_file_actions_addclose(void *file_actions, int fd);
int posix_spawn_file_actions_destroy(void *file_actions);
extern char **environ;
int fcntl(int fd, int cmd, ...);
struct timespec_t {
	long sec;
	long nsec;
};
int clock_gettime(int clk, struct timespec_t *ts);
]]
local POLLIN = 0x001
local POLLHUP = 0x010
local SIGKILL = 9
local WNOHANG = 1
local META = {}
META.__index = META

local function now()
	local ts = ffi.new("struct timespec_t[1]")
	ffi.C.clock_gettime(1, ts)
	return tonumber(ts[0].sec) + tonumber(ts[0].nsec) / 1e9
end

local function pipe()
	local fds = ffi.new("int[2]")

	if ffi.C.pipe(fds) ~= 0 then error("pipe failed") end

	return fds[0], fds[1]
end

local function set_nonblocking(fd)
	local F_GETFL, F_SETFL, O_NONBLOCK = 3, 4, 2048
	local flags = ffi.C.fcntl(fd, F_GETFL)
	ffi.C.fcntl(fd, F_SETFL, ffi.cast("int", bit.bor(flags, O_NONBLOCK)))
end

-- args is the program and its arguments, env is what is added to the environment of this process
local function spawn(args, env)
	local stdin_r, stdin_w = pipe()
	local stdout_r, stdout_w = pipe()
	local stderr_r, stderr_w = pipe()
	-- sized for any platform, it is a struct of different sizes
	local actions = ffi.new("char[1024]")
	ffi.C.posix_spawn_file_actions_init(actions)
	ffi.C.posix_spawn_file_actions_adddup2(actions, stdin_r, 0)
	ffi.C.posix_spawn_file_actions_adddup2(actions, stdout_w, 1)
	ffi.C.posix_spawn_file_actions_adddup2(actions, stderr_w, 2)

	for _, fd in ipairs{stdin_r, stdin_w, stdout_r, stdout_w, stderr_r, stderr_w} do
		ffi.C.posix_spawn_file_actions_addclose(actions, fd)
	end

	local argv = ffi.new("char *[?]", #args + 1)
	local keep = {}

	for i, arg in ipairs(args) do
		keep[i] = ffi.new("char[?]", #arg + 1, arg)
		argv[i - 1] = keep[i]
	end

	argv[#args] = nil
	-- what is added is put in front of the environment that this process has
	local envp_list = {}

	for name, value in pairs(env or {}) do
		table.insert(envp_list, name .. "=" .. value)
	end

	local i = 0

	while ffi.C.environ[i] ~= nil do
		local entry = ffi.string(ffi.C.environ[i])
		local name = entry:match("^([^=]*)=")

		if not (env and env[name]) then table.insert(envp_list, entry) end

		i = i + 1
	end

	local envp = ffi.new("char *[?]", #envp_list + 1)
	local envp_keep = {}

	for i, entry in ipairs(envp_list) do
		envp_keep[i] = ffi.new("char[?]", #entry + 1, entry)
		envp[i - 1] = envp_keep[i]
	end

	envp[#envp_list] = nil
	local pid = ffi.new("pid_t[1]")
	local err = ffi.C.posix_spawnp(pid, args[1], actions, nil, argv, envp)
	ffi.C.posix_spawn_file_actions_destroy(actions)
	-- the ends that are for the child
	ffi.C.close(stdin_r)
	ffi.C.close(stdout_w)
	ffi.C.close(stderr_w)

	if err ~= 0 then
		ffi.C.close(stdin_w)
		ffi.C.close(stdout_r)
		ffi.C.close(stderr_r)
		error("could not start " .. args[1] .. ": error " .. err)
	end

	set_nonblocking(stdout_r)
	set_nonblocking(stderr_r)
	set_nonblocking(stdin_w)
	return setmetatable(
		{
			pid = pid[0],
			stdin = stdin_w,
			stdout_fd = stdout_r,
			stderr_fd = stderr_r,
			stdout = "",
			stderr = "",
			stdout_closed = false,
			stderr_closed = false,
			exit_status = nil,
		},
		META
	)
end

-- writes what the child reads. While the child does not read, what it says is read, as it can not read while
-- it waits for what it says to be read and both would wait for ever. Returns false if it could not be written
function META:Write(data)
	if not self.stdin then return false end

	local written = 0
	local errno_again = 11

	while written < #data do
		local n = tonumber(ffi.C.write(self.stdin, ffi.cast("const char *", data) + written, #data - written))

		if n > 0 then
			written = written + n
		elseif ffi.errno() == errno_again then
			-- the pipe is full
			self:Pump(0.01)
		else
			return false
		end
	end

	return true
end

-- closes what the child reads from, which is the end of its input
function META:CloseInput()
	if self.stdin then
		ffi.C.close(self.stdin)
		self.stdin = nil
	end
end

local chunk = ffi.new("char[65536]")

-- reads what there is on stdout and stderr, waiting at most the timeout in seconds for something. Returns
-- true if something was read
function META:Pump(timeout)
	local fds = ffi.new("struct pollfd[2]")
	local count = 0
	local which = {}

	if not self.stdout_closed then
		fds[count].fd = self.stdout_fd
		fds[count].events = POLLIN
		count = count + 1
		which[count] = "stdout"
	end

	if not self.stderr_closed then
		fds[count].fd = self.stderr_fd
		fds[count].events = POLLIN
		count = count + 1
		which[count] = "stderr"
	end

	if count == 0 then return false end

	local ready = ffi.C.poll(fds, count, math.floor(timeout * 1000))

	if ready <= 0 then return false end

	local got = false

	for i = 1, count do
		if fds[i - 1].revents ~= 0 then
			local name = which[i]

			while true do
				local n = tonumber(ffi.C.read(fds[i - 1].fd, chunk, 65536))

				if n > 0 then
					self[name] = self[name] .. ffi.string(chunk, n)
					got = true
				elseif n == 0 then
					self[name .. "_closed"] = true

					break
				else
					break
				end
			end
		end
	end

	return got
end

-- waits for the child to end, returns its exit code, or nil if it was still running
function META:Wait(timeout)
	if self.exit_status ~= nil then return self.exit_status end

	local deadline = now() + timeout
	local status = ffi.new("int[1]")

	while true do
		local result = ffi.C.waitpid(self.pid, status, WNOHANG)

		if result == self.pid then
			local code = status[0]
			-- exited normally: the code is in the second byte, killed by a signal: the signal is in the first
			self.exit_status = bit.band(code, 0x7f) == 0 and bit.band(bit.rshift(code, 8), 0xff) or
				("signal " .. bit.band(code, 0x7f))
			return self.exit_status
		end

		if result < 0 then
			self.exit_status = "unknown"

			return self.exit_status
		end

		if now() >= deadline then return nil end

		-- the output of a process that ends has to be read or it can not end
		self:Pump(0.01)
	end
end

function META:IsRunning()
	return self:Wait(0) == nil
end

function META:Kill()
	if self.exit_status == nil then
		ffi.C.kill(self.pid, SIGKILL)
		self:Wait(5)
	end

	self:CloseInput()

	if self.stdout_fd then
		ffi.C.close(self.stdout_fd)
		ffi.C.close(self.stderr_fd)
		self.stdout_fd = nil
		self.stderr_fd = nil
	end
end

return {Spawn = spawn, Now = now}
