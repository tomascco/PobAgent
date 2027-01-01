-- The one function of lua-zlib that the loader uses, on the zlib1.dll that comes with PoB.
local ffi = require("ffi")
local platform = require("platform")

ffi.cdef([[
	typedef struct {
		const uint8_t *next_in;
		unsigned int avail_in;
		unsigned long total_in;
		uint8_t *next_out;
		unsigned int avail_out;
		unsigned long total_out;
		const char *msg;
		void *state;
		void *zalloc, *zfree, *opaque;
		int data_type;
		unsigned long adler, reserved;
	} PA_z_stream;
	const char *zlibVersion(void);
	int deflateInit2_(PA_z_stream *s, int level, int method, int windowBits, int memLevel,
		int strategy, const char *version, int size);
	unsigned long deflateBound(PA_z_stream *s, unsigned long length);
	int deflate(PA_z_stream *s, int flush);
	int deflateEnd(PA_z_stream *s);
]])

local zlib = {}

function zlib.deflate(_, window_bits)
	return function(text)
		local library = ffi.load(platform.installed_pob() .. "/zlib1.dll")
		local stream = ffi.new("PA_z_stream")
		-- The default level, the deflate method, the default memory level and strategy.
		assert(library.deflateInit2_(stream, -1, 8, window_bits, 8, 0, library.zlibVersion(),
			ffi.sizeof(stream)) == 0, "zlib did not start")
		local size = tonumber(library.deflateBound(stream, #text)) + 32
		local output = ffi.new("uint8_t[?]", size)
		stream.next_in, stream.avail_in = ffi.cast("const uint8_t *", text), #text
		stream.next_out, stream.avail_out = output, size
		-- Z_FINISH, which ends in Z_STREAM_END.
		local status = library.deflate(stream, 4)
		local length = tonumber(stream.total_out)
		library.deflateEnd(stream)
		assert(status == 1, "zlib could not compress")
		return ffi.string(output, length)
	end
end

return zlib
