-- The calls to Windows that stand in for the shell commands of the Linux version.
local bit = require("bit")
local ffi = require("ffi")

ffi.cdef([[
	typedef struct { uint32_t low, high; } PA_FILETIME;
	typedef struct {
		uint32_t attributes;
		PA_FILETIME created, accessed, written;
		uint32_t size_high, size_low;
	} PA_ATTRIBUTES;
	typedef struct {
		uint32_t attributes;
		PA_FILETIME created, accessed, written;
		uint32_t size_high, size_low, reserved0, reserved1;
		char name[260];
		char alternate[14];
	} PA_FIND_DATA;

	uint32_t GetLastError(void);
	int GetFileAttributesExA(const char *name, int level, PA_ATTRIBUTES *data);
	void *FindFirstFileA(const char *pattern, PA_FIND_DATA *data);
	int FindNextFileA(void *find, PA_FIND_DATA *data);
	int FindClose(void *find);
	uint32_t GetCurrentDirectoryA(uint32_t size, char *buffer);
	int SetCurrentDirectoryA(const char *path);
	int CreateDirectoryA(const char *path, void *security);
	int RemoveDirectoryA(const char *path);
	void *CreateFileA(const char *name, uint32_t access, uint32_t share, void *security,
		uint32_t disposition, uint32_t flags, void *template);
	int CloseHandle(void *handle);
	int MoveFileExA(const char *from, const char *to, uint32_t flags);
	uint32_t GetFullPathNameA(const char *path, uint32_t size, char *full_path, char **name);
	uint32_t GetFinalPathNameByHandleA(void *handle, char *path, uint32_t size, uint32_t flags);
	int setsockopt(uintptr_t socket, int level, int option, const void *value, int size);
	void Sleep(uint32_t milliseconds);
	void *ShellExecuteA(void *window, const char *operation, const char *file,
		const char *parameters, const char *directory, int show);
	long BCryptGenRandom(void *algorithm, uint8_t *buffer, uint32_t size, uint32_t flags);
]])

local kernel32 = ffi.load("kernel32")

local winapi = {}

local invalid_handle = ffi.cast("void *", -1)

local messages = {
	[2] = "No such file or directory",
	[3] = "No such file or directory",
	[5] = "Permission denied",
	[32] = "Resource temporarily unavailable",
	[80] = "File exists",
	[183] = "File exists",
}

local function last_error()
	local code = kernel32.GetLastError()
	return messages[code] or ("Windows error " .. code), code
end

local function succeeded(ok)
	if ok ~= 0 then
		return true
	end
	return nil, (last_error())
end

-- FILETIME counts 100 ns from 1601.
local function unix_time(filetime)
	return math.floor((filetime.high * 4294967296 + filetime.low) / 1e7 - 11644473600)
end

-- The attributes of a file or folder as lfs.attributes() gives them, or nil and the error.
function winapi.attributes(path)
	local data = ffi.new("PA_ATTRIBUTES")
	-- A trailing separator makes the call fail, except for the root of a drive.
	local trimmed = path:gsub("([^:/\\])[/\\]+$", "%1")
	if kernel32.GetFileAttributesExA(trimmed, 0, data) == 0 then
		return nil, (last_error())
	end
	local folder = bit.band(data.attributes, 0x10) ~= 0
	local read_only = bit.band(data.attributes, 0x01) ~= 0
	return {
		mode = folder and "directory" or "file",
		size = data.size_high * 4294967296 + data.size_low,
		access = unix_time(data.accessed),
		modification = unix_time(data.written),
		change = unix_time(data.created),
		permissions = read_only and "r--r--r--" or "rw-rw-rw-",
		dev = 0,
		ino = 0,
		nlink = 1,
	}
end

-- The names in a folder, `.` and `..` included, or nil and the error.
function winapi.list(path)
	local data = ffi.new("PA_FIND_DATA")
	local find = kernel32.FindFirstFileA(path .. "\\*", data)
	if find == invalid_handle then
		return nil, (last_error())
	end
	local names = {}
	repeat
		names[#names + 1] = ffi.string(data.name)
	until kernel32.FindNextFileA(find, data) == 0
	kernel32.FindClose(find)
	return names
end

function winapi.current_directory()
	local buffer = ffi.new("char[32768]")
	local length = kernel32.GetCurrentDirectoryA(32768, buffer)
	return ffi.string(buffer, length)
end

function winapi.change_directory(path)
	return succeeded(kernel32.SetCurrentDirectoryA(path))
end

function winapi.make_directory(path)
	return succeeded(kernel32.CreateDirectoryA(path, nil))
end

function winapi.remove_directory(path)
	return succeeded(kernel32.RemoveDirectoryA(path))
end

-- Makes the folder and the ones above it that are missing.
function winapi.make_path(path)
	local attributes = winapi.attributes(path)
	if attributes then
		if attributes.mode == "directory" then
			return true
		end
		return nil, path .. " is not a folder"
	end
	local parent = path:match("^(.+)[/\\][^/\\]+[/\\]*$")
	if parent and not parent:match("^%a:$") then
		local ok, err = winapi.make_path(parent)
		if not ok then
			return nil, err
		end
	end
	return winapi.make_directory(path)
end

local function open(path, share, disposition)
	-- GENERIC_WRITE and FILE_ATTRIBUTE_NORMAL.
	local handle = kernel32.CreateFileA(path, 0x40000000, share, nil, disposition, 0x80, nil)
	if handle == invalid_handle then
		return nil, last_error()
	end
	return handle
end

-- Creates an empty file, and never over another one.
function winapi.create_new(path)
	local handle, err = open(path, 0, 1)
	if not handle then
		return nil, err
	end
	kernel32.CloseHandle(handle)
	return true
end

-- Takes a lock that lasts until it is closed or the process ends. Returns an object with
-- close(), or nil, the error and whether another process has it.
function winapi.lock(path)
	-- No sharing, and OPEN_ALWAYS.
	local handle, err, code = open(path, 0, 4)
	if not handle then
		return nil, err, code == 32
	end
	return { close = function()
		kernel32.CloseHandle(handle)
	end }
end

-- Puts one file in the place of another in one step. Another program, such as an antivirus,
-- may have the old one open for a moment, and Windows then refuses: it tries for 2 s.
function winapi.replace(from, to)
	local err, code
	for _ = 1, 40 do
		-- MOVEFILE_REPLACE_EXISTING and MOVEFILE_WRITE_THROUGH.
		if kernel32.MoveFileExA(from, to, 0x1 + 0x8) ~= 0 then
			return true
		end
		err, code = last_error()
		if code ~= 5 and code ~= 32 then
			break
		end
		kernel32.Sleep(50)
	end
	return nil, err
end

-- The path as the system reads it: absolute, without `.` and `..`, nor dots and blanks at
-- the end. It does not look at the disk.
function winapi.full_path(path)
	local buffer = ffi.new("char[32768]")
	local length = kernel32.GetFullPathNameA(path, 32768, buffer, nil)
	if length == 0 or length >= 32768 then
		return path
	end
	return ffi.string(buffer, length)
end

-- The path of the file that a path opens, without its drive: with long names and with links
-- followed. Nil when it opens none.
function winapi.final_path(path)
	-- No access, only the attributes; all the sharing; OPEN_EXISTING;
	-- FILE_FLAG_BACKUP_SEMANTICS, for folders.
	local handle = kernel32.CreateFileA(path, 0, 0x7, nil, 3, 0x02000000, nil)
	if handle == invalid_handle then
		return nil
	end
	local buffer = ffi.new("char[32768]")
	-- VOLUME_NAME_NONE, which also works for a volume without a letter.
	local length = kernel32.GetFinalPathNameByHandleA(handle, buffer, 32768, 0x4)
	kernel32.CloseHandle(handle)
	if length == 0 or length >= 32768 then
		return nil
	end
	return ffi.string(buffer, length)
end

-- Keeps other programs from listening on the port of a socket, given by its handle, before
-- it is bound. Without this, one that sets SO_REUSEADDR may take the port.
function winapi.take_port_alone(handle)
	local on = ffi.new("int[1]", 1)
	-- SOL_SOCKET and SO_EXCLUSIVEADDRUSE.
	return ffi.load("ws2_32").setsockopt(handle, 0xffff, -5, on, ffi.sizeof(on)) == 0
end

-- Opens an address in the user's browser. No shell reads the address.
function winapi.open_address(address)
	local result = ffi.load("shell32").ShellExecuteA(nil, "open", address, nil, nil, 1)
	local code = tonumber(ffi.cast("intptr_t", result))
	if code > 32 then
		return true
	end
	return nil, "Windows error " .. code
end

function winapi.random_bytes(count)
	local buffer = ffi.new("uint8_t[?]", count)
	-- BCRYPT_USE_SYSTEM_PREFERRED_RNG.
	local status = ffi.load("bcrypt").BCryptGenRandom(nil, buffer, count, 0x2)
	if status ~= 0 then
		return nil, "BCryptGenRandom failed with status " .. status
	end
	return ffi.string(buffer, count)
end

return winapi
