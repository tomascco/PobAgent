// Runs agent/src/main.lua on the LuaJIT of the installed Path of Building, which reads the
// syntax that PoB is written in (+=, !=, ?.) and that the official LuaJIT does not.
// setup.ps1 compiles it to vendor/pob-agent-host.exe.
using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

static class Host
{
    const CallingConvention C = CallingConvention.Cdecl;
    const int GlobalsIndex = -10002;

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern bool SetDllDirectory(string path);
    [DllImport("lua51.dll", CallingConvention = C)] static extern IntPtr luaL_newstate();
    [DllImport("lua51.dll", CallingConvention = C)] static extern void luaL_openlibs(IntPtr state);
    [DllImport("lua51.dll", CallingConvention = C)] static extern int luaL_loadstring(IntPtr state, string code);
    [DllImport("lua51.dll", CallingConvention = C)] static extern int lua_pcall(IntPtr state, int args, int results, int handler);
    [DllImport("lua51.dll", CallingConvention = C)] static extern void lua_createtable(IntPtr state, int array, int fields);
    [DllImport("lua51.dll", CallingConvention = C)] static extern void lua_pushlstring(IntPtr state, byte[] text, UIntPtr length);
    [DllImport("lua51.dll", CallingConvention = C)] static extern void lua_rawseti(IntPtr state, int index, int position);
    [DllImport("lua51.dll", CallingConvention = C)] static extern void lua_setfield(IntPtr state, int index, string name);
    [DllImport("lua51.dll", CallingConvention = C)] static extern IntPtr lua_tolstring(IntPtr state, int index, IntPtr length);

    static int Main(string[] args)
    {
        string pob = Environment.GetEnvironmentVariable("POB_AGENT_POB_DIR");
        if (String.IsNullOrEmpty(pob))
            pob = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData),
                "Path of Building Community (PoE2)");
        if (!File.Exists(Path.Combine(pob, "lua51.dll")))
        {
            Console.Error.WriteLine("pob-agent: Path of Building (PoE2) not found in " + pob
                + "; install it or set POB_AGENT_POB_DIR");
            return 1;
        }
        SetDllDirectory(pob);
        return Run(args);
    }

    // Apart from Main, so that lua51.dll is looked up only after SetDllDirectory.
    static int Run(string[] args)
    {
        IntPtr state = luaL_newstate();
        luaL_openlibs(state);
        lua_createtable(state, args.Length, 0);
        for (int index = 0; index < args.Length; index++)
        {
            // The system's code page, which Lua's file functions read.
            byte[] bytes = Encoding.Default.GetBytes(args[index]);
            lua_pushlstring(state, bytes, (UIntPtr)bytes.Length);
            lua_rawseti(state, -2, index + 1);
        }
        lua_setfield(state, GlobalsIndex, "arg");
        string code = "local ok, err = xpcall(function() dofile(os.getenv('POB_AGENT_ROOT') .. '/agent/src/main.lua') end,"
            + " debug.traceback) if not ok then io.stderr:write('pob-agent: ', tostring(err), '\\n') os.exit(1) end";
        if (luaL_loadstring(state, code) != 0 || lua_pcall(state, 0, 0, 0) != 0)
        {
            Console.Error.WriteLine("pob-agent: " + Marshal.PtrToStringAnsi(lua_tolstring(state, -1, IntPtr.Zero)));
            return 1;
        }
        return 0;
    }
}
