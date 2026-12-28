-- adapted from examples/projects/filesystem, with only what nattlua uses.
-- anything that is not a directory is a file here, like a pipe
--[[#local type EntryType = "directory" | "file"]]
--[[#local type Attributes = {
	type = EntryType,
	size = number,
	-- seconds since 1970
	last_modified = number,
}]]
--[[#local type Entry = {name = string, type = EntryType}]]
-- what each platform implements
--[[#local type Platform = {
	-- a link is followed to what it points to
	get_attributes = function=(path: string)>(ErrorReturn<|Attributes|>),
	-- without "." and "..", a link to a directory is a file so that it is not walked into
	read_directory = function=(path: string)>(ErrorReturn<|List<|Entry|>|>),
	create_directory = function=(path: string)>(ErrorReturn<|true|>),
	remove_file = function=(path: string)>(ErrorReturn<|true|>),
	remove_directory = function=(path: string)>(ErrorReturn<|true|>),
	get_current_directory = function=()>(string),
	read = function=(path: string)>(ErrorReturn<|string|>),
	write = function=(path: string, content: string)>(ErrorReturn<|true|>),
}]]
local ipairs = _G.ipairs
local DOT = string.byte(".")
local platform--[[#: Platform]]

if (not jit)--[[# as boolean]] then
	-- the web playground runs in plain lua and has no files
	local function unavailable()--[[#: (nil, string)]]
		return nil, "there is no file system without LuaJIT"
	end

	platform = {
		get_attributes = unavailable,
		read_directory = unavailable,
		create_directory = unavailable,
		remove_file = unavailable,
		remove_directory = unavailable,
		get_current_directory = function()--[[#: string]]
			return "."
		end,
		read = unavailable,
		write = unavailable,
	}
elseif jit.os == "Windows" then
	-- paths are utf-8 and given to the wide (W) functions, the A functions and io.open use the ansi code page
	local ffi = require("ffi")
	local bit = require("bit")
	ffi.cdef([[
		uint32_t GetLastError(void);
		uint32_t FormatMessageA(uint32_t flags, const void *source, uint32_t message_id, uint32_t language_id, char *buffer, uint32_t size, void *arguments);
		int MultiByteToWideChar(uint32_t code_page, uint32_t flags, const char *str, int str_length, uint16_t *out, int out_length);
		int WideCharToMultiByte(uint32_t code_page, uint32_t flags, const uint16_t *str, int str_length, char *out, int out_length, const char *default_char, int *used_default_char);
		int CreateDirectoryW(const uint16_t *path, void *security);
		int RemoveDirectoryW(const uint16_t *path);
		int DeleteFileW(const uint16_t *path);
		uint32_t GetCurrentDirectoryW(uint32_t length, uint16_t *buffer);
		void *CreateFileW(const uint16_t *path, uint32_t access, uint32_t share, void *security, uint32_t disposition, uint32_t flags, void *template_file);
		int ReadFile(void *handle, void *buffer, uint32_t size, uint32_t *read, void *overlapped);
		int WriteFile(void *handle, const char *buffer, uint32_t size, uint32_t *written, void *overlapped);
		int CloseHandle(void *handle);
	]])
	local INVALID_HANDLE = ffi.cast("void *", -1)
	local CP_UTF8 = 65001
	local FILE_ATTRIBUTE_DIRECTORY = 0x10
	local FILE_ATTRIBUTE_REPARSE_POINT = 0x400
	local FILE_ATTRIBUTE_NORMAL = 0x80
	local FILE_FLAG_BACKUP_SEMANTICS = 0x02000000
	local FILE_SHARE_ALL = 7
	local GENERIC_READ = 0x80000000
	local GENERIC_WRITE = 0x40000000
	local CREATE_ALWAYS = 2
	local OPEN_EXISTING = 3

	local function last_error()--[[#: string]]
		local code = ffi.C.GetLastError()
		local buffer = ffi.new("char[?]", 1024)
		-- FORMAT_MESSAGE_FROM_SYSTEM | FORMAT_MESSAGE_IGNORE_INSERTS
		local length = ffi.C.FormatMessageA(0x1200, nil, code, 0, buffer, 1024, nil)

		if length == 0 then return "error " .. code end

		return (ffi.string(buffer, length):gsub("[\r\n]+$", ""))
	end

	local function to_wide(str--[[#: string]])--[[#: cdata]]
		local length = ffi.C.MultiByteToWideChar(CP_UTF8, 0, str, #str, nil, 0)
		local out = ffi.new("uint16_t[?]", length + 1)
		ffi.C.MultiByteToWideChar(CP_UTF8, 0, str, #str, out, length)
		out[length] = 0
		return out
	end

	-- length is in characters, -1 when the string ends with a zero
	local function from_wide(ptr--[[#: ffi.get_type<|"const uint16_t *"|>]], length--[[#: number]])--[[#: string]]
		local size = ffi.C.WideCharToMultiByte(CP_UTF8, 0, ptr, length, nil, 0, nil, nil)

		if size <= 0 then return "" end

		local out = ffi.new("char[?]", size)
		ffi.C.WideCharToMultiByte(CP_UTF8, 0, ptr, length, out, size, nil, nil)
		-- with -1 the size counts the zero
		return ffi.string(out, length == -1 and size - 1 or size)
	end

	local filetime = ffi.typeof("struct { uint32_t low; uint32_t high; }")
	local get_attributes

	do
		local attribute_data = ffi.typeof(
			[[
			struct {
				uint32_t attributes;
				$ creation_time;
				$ last_access_time;
				$ last_write_time;
				uint32_t size_high;
				uint32_t size_low;
			}
		]],
			filetime,
			filetime,
			filetime
		)
		local handle_information = ffi.typeof(
			[[
			struct {
				uint32_t attributes;
				$ creation_time;
				$ last_access_time;
				$ last_write_time;
				uint32_t volume_serial_number;
				uint32_t size_high;
				uint32_t size_low;
				uint32_t number_of_links;
				uint32_t index_high;
				uint32_t index_low;
			}
		]],
			filetime,
			filetime,
			filetime
		)
		ffi.cdef(
			[[
			int GetFileAttributesExW(const uint16_t *path, int level, $ *out);
			int GetFileInformationByHandle(void *handle, $ *out);
		]],
			attribute_data,
			handle_information
		)
		local attribute_box = ffi.typeof("$[1]", attribute_data)
		local information_box = ffi.typeof("$[1]", handle_information)

		local function to_attributes(
			attributes--[[#: number]],
			size_high--[[#: number]],
			size_low--[[#: number]],
			time_high--[[#: number]],
			time_low--[[#: number]]
		)--[[#: Attributes]]
			return {
				type = bit.band(attributes, FILE_ATTRIBUTE_DIRECTORY) ~= 0 and "directory" or "file",
				size = size_high * 4294967296 + size_low,
				-- 100 nanosecond intervals since 1601
				last_modified = (time_high * 4294967296 + time_low) / 10000000 - 11644473600,
			}
		end

		get_attributes = function(path--[[#: string]])--[[#: ErrorReturn<|Attributes|>]]
			local wide = to_wide(path)
			local box = attribute_box()

			if ffi.C.GetFileAttributesExW(wide, 0, box) == 0 then return nil, last_error() end

			local s = box[0]

			if bit.band(s.attributes, FILE_ATTRIBUTE_REPARSE_POINT) == 0 then
				return to_attributes(
					s.attributes,
					s.size_high,
					s.size_low,
					s.last_write_time.high,
					s.last_write_time.low
				)
			end

			-- opening the path goes through the link, reading the attributes of the path does not
			local handle = ffi.C.CreateFileW(wide, 0, FILE_SHARE_ALL, nil, OPEN_EXISTING, FILE_FLAG_BACKUP_SEMANTICS, nil)

			if handle == INVALID_HANDLE then return nil, last_error() end

			local info = information_box()
			local err = ffi.C.GetFileInformationByHandle(handle, info) == 0 and last_error()
			ffi.C.CloseHandle(handle)

			if err then return nil, err end

			local t = info[0]
			return to_attributes(
				t.attributes,
				t.size_high,
				t.size_low,
				t.last_write_time.high,
				t.last_write_time.low
			)
		end
	end

	local read_directory

	do
		local find_data = ffi.typeof(
			[[
			struct {
				uint32_t attributes;
				$ creation_time;
				$ last_access_time;
				$ last_write_time;
				uint32_t size_high;
				uint32_t size_low;
				uint32_t reserved0;
				uint32_t reserved1;
				uint16_t name[260];
				uint16_t alternate_name[14];
			}
		]],
			filetime,
			filetime,
			filetime
		)
		ffi.cdef(
			[[
			void *FindFirstFileW(const uint16_t *pattern, $ *out);
			int FindNextFileW(void *handle, $ *out);
			int FindClose(void *handle);
		]],
			find_data,
			find_data
		)
		local find_box = ffi.typeof("$[1]", find_data)
		local ERROR_FILE_NOT_FOUND = 2
		local ERROR_NO_MORE_FILES = 18

		read_directory = function(path--[[#: string]])--[[#: ErrorReturn<|List<|Entry|>|>]]
			local box = find_box()
			local handle = ffi.C.FindFirstFileW(to_wide(path:sub(-1) == "/" and path .. "*" or path .. "/*"), box)

			if handle == INVALID_HANDLE then
				-- a directory with nothing in it, not even "." (the root of a drive)
				if ffi.C.GetLastError() == ERROR_FILE_NOT_FOUND then return {} end

				return nil, last_error()
			end

			local out = {}--[[# as List<|Entry|>]]

			repeat
				local data = box[0]
				local name = data.name

				if not (name[0] == DOT and (name[1] == 0 or (name[1] == DOT and name[2] == 0))) then
					table.insert(
						out,
						{
							name = from_wide(name, -1),
							type = bit.band(data.attributes, FILE_ATTRIBUTE_DIRECTORY) ~= 0 and
								bit.band(data.attributes, FILE_ATTRIBUTE_REPARSE_POINT) == 0 and
								"directory" or
								"file",
						}
					)
				end			
			until ffi.C.FindNextFileW(handle, box) == 0

			local err = ffi.C.GetLastError() ~= ERROR_NO_MORE_FILES and last_error()
			ffi.C.FindClose(handle)

			if err then return nil, err end

			return out
		end
	end

	platform = {
		get_attributes = get_attributes,
		read_directory = read_directory,
		create_directory = function(path--[[#: string]])--[[#: ErrorReturn<|true|>]]
			if ffi.C.CreateDirectoryW(to_wide(path), nil) == 0 then return nil, last_error() end

			return true
		end,
		remove_file = function(path--[[#: string]])--[[#: ErrorReturn<|true|>]]
			if ffi.C.DeleteFileW(to_wide(path)) == 0 then return nil, last_error() end

			return true
		end,
		remove_directory = function(path--[[#: string]])--[[#: ErrorReturn<|true|>]]
			if ffi.C.RemoveDirectoryW(to_wide(path)) == 0 then return nil, last_error() end

			return true
		end,
		get_current_directory = function()--[[#: string]]
			-- the first size counts the zero
			local size = ffi.C.GetCurrentDirectoryW(0, nil)
			local buffer = ffi.new("uint16_t[?]", size + 1)
			local length = ffi.C.GetCurrentDirectoryW(size, buffer)

			if length == 0 then error(last_error()) end

			return (from_wide(buffer, length):gsub("\\", "/"))
		end,
		read = function(path--[[#: string]])--[[#: ErrorReturn<|string|>]]
			local handle = ffi.C.CreateFileW(
				to_wide(path),
				GENERIC_READ,
				FILE_SHARE_ALL,
				nil,
				OPEN_EXISTING,
				FILE_ATTRIBUTE_NORMAL,
				nil
			)

			if handle == INVALID_HANDLE then return nil, path .. ": " .. last_error() end

			local size = 65536
			local buffer = ffi.new("char[?]", size)
			local count = ffi.new("uint32_t[1]")
			local chunks = {}--[[# as List<|string|>]]
			local err

			while true do
				if ffi.C.ReadFile(handle, buffer, size, count, nil) == 0 then
					err = path .. ": " .. last_error()

					break
				end

				if count[0] == 0 then break end

				table.insert(chunks, ffi.string(buffer, count[0]))
			end

			ffi.C.CloseHandle(handle)

			if err then return nil, err end

			return table.concat(chunks)
		end,
		write = function(path--[[#: string]], content--[[#: string]])--[[#: ErrorReturn<|true|>]]
			local handle = ffi.C.CreateFileW(
				to_wide(path),
				GENERIC_WRITE,
				FILE_SHARE_ALL,
				nil,
				CREATE_ALWAYS,
				FILE_ATTRIBUTE_NORMAL,
				nil
			)

			if handle == INVALID_HANDLE then return nil, path .. ": " .. last_error() end

			local count = ffi.new("uint32_t[1]")
			local err = ffi.C.WriteFile(handle, content, #content, count, nil) == 0 and last_error()
			ffi.C.CloseHandle(handle)

			if err then return nil, path .. ": " .. err end

			return true
		end,
	}
else
	local ffi = require("ffi")
	local bit = require("bit")
	ffi.cdef([[
		char *strerror(int errnum);
		int mkdir(const char *path, uint32_t mode);
		int rmdir(const char *path);
		int unlink(const char *path);
		char *getcwd(char *buf, size_t size);
		void *opendir(const char *name);
		int closedir(void *dir);
	]])

	local function last_error()--[[#: string]]
		local num = ffi.errno()
		local str = ffi.string(ffi.C.strerror(num))
		return str == "" and tostring(num) or str
	end

	-- the functions with a struct have a name of their own (nattlua_), as a program that is run by nattlua can
	-- declare the same ones with its own struct
	local stat_type
	local stat
	local lstat

	if jit.os == "OSX" then
		-- the struct stat of 64 bit inodes, the only one on arm64
		stat_type = ffi.typeof([[
			struct {
				int32_t st_dev;
				uint16_t st_mode;
				uint16_t st_nlink;
				uint64_t st_ino;
				uint32_t st_uid;
				uint32_t st_gid;
				int32_t st_rdev;
				int64_t st_atime;
				int64_t st_atime_nsec;
				int64_t st_mtime;
				int64_t st_mtime_nsec;
				int64_t st_ctime;
				int64_t st_ctime_nsec;
				int64_t st_birthtime;
				int64_t st_birthtime_nsec;
				int64_t st_size;
				int64_t st_blocks;
				int32_t st_blksize;
				uint32_t st_flags;
				uint32_t st_gen;
				int32_t st_lspare;
				int64_t st_qspare[2];
			}
		]])
	elseif jit.arch == "x64" then
		stat_type = ffi.typeof([[
			struct {
				uint64_t st_dev;
				uint64_t st_ino;
				uint64_t st_nlink;
				uint32_t st_mode;
				uint32_t st_uid;
				uint32_t st_gid;
				uint32_t __pad0;
				uint64_t st_rdev;
				int64_t st_size;
				int64_t st_blksize;
				int64_t st_blocks;
				int64_t st_atime;
				uint64_t st_atime_nsec;
				int64_t st_mtime;
				uint64_t st_mtime_nsec;
				int64_t st_ctime;
				uint64_t st_ctime_nsec;
				int64_t __unused[3];
			}
		]])
	elseif jit.arch == "x86" or jit.arch == "arm" then
		-- struct stat64
		stat_type = ffi.typeof([[
			struct {
				uint64_t st_dev;
				uint8_t __pad0[4];
				uint32_t __st_ino;
				uint32_t st_mode;
				uint32_t st_nlink;
				uint32_t st_uid;
				uint32_t st_gid;
				uint64_t st_rdev;
				uint8_t __pad3[4];
				int64_t st_size;
				uint32_t st_blksize;
				uint64_t st_blocks;
				uint32_t st_atime;
				uint32_t st_atime_nsec;
				uint32_t st_mtime;
				uint32_t st_mtime_nsec;
				uint32_t st_ctime;
				uint32_t st_ctime_nsec;
				uint64_t st_ino;
			}
		]])
	elseif jit.arch == "arm64" then
		stat_type = ffi.typeof([[
			struct {
				uint64_t st_dev;
				uint64_t st_ino;
				uint32_t st_mode;
				uint32_t st_nlink;
				uint32_t st_uid;
				uint32_t st_gid;
				uint64_t st_rdev;
				uint64_t __pad1;
				int64_t st_size;
				int32_t st_blksize;
				int32_t __pad2;
				int64_t st_blocks;
				int64_t st_atime;
				uint64_t st_atime_nsec;
				int64_t st_mtime;
				uint64_t st_mtime_nsec;
				int64_t st_ctime;
				uint64_t st_ctime_nsec;
				uint32_t __unused4;
				uint32_t __unused5;
			}
		]])
	else
		error("no struct stat layout for " .. jit.os .. " " .. jit.arch)
	end

	if jit.os == "Linux" and jit.arch ~= "arm64" then
		-- glibc before 2.33 does not export stat, only __xstat, so the kernel is called directly
		ffi.cdef("long syscall(long number, ...);")
		local SYS_stat = jit.arch == "x64" and 4 or 195
		local SYS_lstat = jit.arch == "x64" and 6 or 196
		stat = function(path--[[#: string]], buf--[[#: cdata]])--[[#: number]]
			return tonumber(ffi.C.syscall(SYS_stat, path, buf))
		end
		lstat = function(path--[[#: string]], buf--[[#: cdata]])--[[#: number]]
			return tonumber(ffi.C.syscall(SYS_lstat, path, buf))
		end
	else
		if jit.os == "OSX" and jit.arch == "x64" then
			-- the 64 bit inode variant has its own symbol
			ffi.cdef([[
				int nattlua_stat(const char *path, void *buf) asm("stat$INODE64");
				int nattlua_lstat(const char *path, void *buf) asm("lstat$INODE64");
			]])
		else
			ffi.cdef([[
				int nattlua_stat(const char *path, void *buf) asm("stat");
				int nattlua_lstat(const char *path, void *buf) asm("lstat");
			]])
		end

		stat = function(path--[[#: string]], buf--[[#: cdata]])--[[#: number]]
			return ffi.C.nattlua_stat(path, buf)
		end
		lstat = function(path--[[#: string]], buf--[[#: cdata]])--[[#: number]]
			return ffi.C.nattlua_lstat(path, buf)
		end
	end

	local stat_box = ffi.typeof("$[1]", stat_type)

	local function entry_type(mode--[[#: number]])--[[#: EntryType]]
		-- S_IFMT and S_IFDIR
		return bit.band(mode, 0xF000) == 0x4000 and "directory" or "file"
	end

	local dirent_type

	if jit.os == "OSX" then
		dirent_type = ffi.typeof([[
			struct {
				uint64_t d_ino;
				uint64_t d_seekoff;
				uint16_t d_reclen;
				uint16_t d_namlen;
				uint8_t d_type;
				char d_name[1024];
			}
		]])

		if jit.arch == "x64" then
			ffi.cdef([[$ *nattlua_readdir(void *dir) asm("readdir$INODE64");]], dirent_type)
		else
			ffi.cdef([[$ *nattlua_readdir(void *dir) asm("readdir");]], dirent_type)
		end
	else
		-- struct dirent64, the same on every linux arch
		dirent_type = ffi.typeof([[
			struct {
				uint64_t d_ino;
				int64_t d_off;
				uint16_t d_reclen;
				uint8_t d_type;
				char d_name[256];
			}
		]])
		ffi.cdef([[$ *nattlua_readdir(void *dir) asm("readdir64");]], dirent_type)
	end

	local DT_UNKNOWN = 0
	local DT_DIR = 4
	platform = {
		get_attributes = function(path--[[#: string]])--[[#: ErrorReturn<|Attributes|>]]
			local buf = stat_box()

			if stat(path, buf) ~= 0 then return nil, last_error() end

			local s = buf[0]
			return {
				type = entry_type(s.st_mode),
				size = tonumber(s.st_size),
				last_modified = tonumber(s.st_mtime),
			}
		end,
		read_directory = function(path--[[#: string]])--[[#: ErrorReturn<|List<|Entry|>|>]]
			local dir = ffi.C.opendir(path)

			if dir == nil then return nil, last_error() end

			local out = {}--[[# as List<|Entry|>]]

			while true do
				local entry = ffi.C.nattlua_readdir(dir)

				if entry == nil then break end

				local name = entry.d_name

				if not (name[0] == DOT and (name[1] == 0 or (name[1] == DOT and name[2] == 0))) then
					local str = ffi.string(name)
					local type = entry.d_type == DT_DIR and "directory" or "file"--[[# as EntryType]]

					if entry.d_type == DT_UNKNOWN then
						-- some filesystems do not fill in d_type
						local buf = stat_box()

						if lstat(path .. "/" .. str, buf) == 0 then type = entry_type(buf[0].st_mode) end
					end

					table.insert(out, {name = str, type = type})
				end
			end

			ffi.C.closedir(dir)
			return out
		end,
		create_directory = function(path--[[#: string]])--[[#: ErrorReturn<|true|>]]
			-- rwxr-xr-x, minus the umask
			if ffi.C.mkdir(path, 493) ~= 0 then return nil, last_error() end

			return true
		end,
		remove_file = function(path--[[#: string]])--[[#: ErrorReturn<|true|>]]
			if ffi.C.unlink(path) ~= 0 then return nil, last_error() end

			return true
		end,
		remove_directory = function(path--[[#: string]])--[[#: ErrorReturn<|true|>]]
			if ffi.C.rmdir(path) ~= 0 then return nil, last_error() end

			return true
		end,
		get_current_directory = function()--[[#: string]]
			local buf = ffi.new("char[?]", 4096)

			if ffi.C.getcwd(buf, 4096) == nil then error(last_error()) end

			return ffi.string(buf)
		end,
		read = function(path--[[#: string]])--[[#: ErrorReturn<|string|>]]
			local file, err = io.open(path, "rb")

			if not file then return nil, err end

			local content = file:read("*a")
			file:close()

			-- a directory can be opened but not read
			if not content then return nil, path .. ": could not read" end

			return content
		end,
		write = function(path--[[#: string]], content--[[#: string]])--[[#: ErrorReturn<|true|>]]
			local file, err = io.open(path, "wb")

			if not file then return nil, err end

			local ok, err = file:write(content)
			file:close()

			if not ok then return nil, err end

			return true
		end,
	}
end

local fs = {
	get_attributes = platform.get_attributes,
	create_directory = platform.create_directory,
	remove_file = platform.remove_file,
	remove_directory = platform.remove_directory,
	get_current_directory = platform.get_current_directory,
	read = platform.read,
	write = platform.write,
}

function fs.is_directory(path--[[#: string]])--[[#: boolean]]
	local attributes = platform.get_attributes(path)
	return attributes ~= nil and attributes.type == "directory"
end

function fs.is_file(path--[[#: string]])--[[#: boolean]]
	local attributes = platform.get_attributes(path)
	return attributes ~= nil and attributes.type == "file"
end

-- the names in a directory, sorted
function fs.get_files(path--[[#: string]])--[[#: ErrorReturn<|List<|string|>|>]]
	local entries, err = platform.read_directory(path)

	if not entries then return nil, err end

	local out = {}--[[# as List<|string|>]]

	for i, entry in ipairs(entries) do
		out[i] = entry.name
	end

	table.sort(out)
	return out
end

do
	local function by_name(a--[[#: Entry]], b--[[#: Entry]])--[[#: boolean]]
		return a.name < b.name
	end

	local function walk(
		prefix--[[#: string]],
		entries--[[#: List<|Entry|>]],
		enter--[[#: nil | function=(path: string)>(boolean)]],
		out--[[#: List<|string|>]]
	)--[[#: nil]]
		table.sort(entries, by_name)

		for _, entry in ipairs(entries) do
			local path = prefix .. entry.name

			if entry.type == "file" then
				table.insert(out, path)
			elseif not enter or enter(path) then
				local entries = platform.read_directory(path)

				if entries then walk(path .. "/", entries, enter, out) end
			end
		end
	end

	-- the paths of the files in a directory and the ones in it, without the ones that can't be read. enter is called
	-- for each directory in it, false skips it
	function fs.get_files_recursive(root--[[#: string]], enter--[[#: nil | function=(path: string)>(boolean)]])--[[#: ErrorReturn<|List<|string|>|>]]
		if root == "" then root = "." end

		local entries, err = platform.read_directory(root)

		if not entries then return nil, err end

		local out = {}--[[# as List<|string|>]]
		walk(root:sub(-1) == "/" and root or root .. "/", entries, enter, out)
		return out
	end
end

-- "." when there is none
function fs.get_parent_directory(path--[[#: string]])--[[#: string]]
	return path:gsub("\\", "/"):match("^(.*[^/])/+[^/]+/*$") or path:sub(1, 1) == "/" and "/" or "."
end

-- like mkdir -p
function fs.create_directory_recursive(path--[[#: string]])--[[#: ErrorReturn<|true|>]]
	path = path:gsub("\\", "/")
	local current = path:sub(1, 1) == "/" and "/" or ""

	for part in path:gmatch("[^/]+") do
		current = current .. part

		-- a drive letter like C: is there already
		if not current:match("^%a:$") and not fs.is_directory(current) then
			local ok, err = platform.create_directory(current)

			if not ok then return nil, current .. ": " .. err end
		end

		current = current .. "/"
	end

	return true
end

return fs
