using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Runtime.InteropServices.ComTypes;
using System.Text;

namespace Margin {
    // Keep IShellLinkW slots in Windows SDK order, including unused methods.
    [ComImport, Guid("000214F9-0000-0000-C000-000000000046")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface IShellLinkW {
        void GetPath([Out, MarshalAs(UnmanagedType.LPWStr)] StringBuilder path, int size, IntPtr data, uint flags);
        void GetIDList();
        void SetIDList();
        void GetDescription();
        void SetDescription([MarshalAs(UnmanagedType.LPWStr)] string value);
        void GetWorkingDirectory();
        void SetWorkingDirectory([MarshalAs(UnmanagedType.LPWStr)] string path);
        void GetArguments();
        void SetArguments([MarshalAs(UnmanagedType.LPWStr)] string value);
        void GetHotkey();
        void SetHotkey();
        void GetShowCmd();
        void SetShowCmd();
        void GetIconLocation();
        void SetIconLocation([MarshalAs(UnmanagedType.LPWStr)] string path, int index);
        void SetRelativePath();
        void Resolve();
        void SetPath([MarshalAs(UnmanagedType.LPWStr)] string path);
    }

    public static class UnicodeShortcut {
        static IShellLinkW Create() {
            var clsid = new Guid("00021401-0000-0000-C000-000000000046");
            return (IShellLinkW)Activator.CreateInstance(Type.GetTypeFromCLSID(clsid));
        }

        public static void Save(string file, string target, string args, string icon, string description) {
            if (!File.Exists(target)) throw new FileNotFoundException("Shortcut target missing", target);
            var link = Create();
            try {
                link.SetPath(target);
                link.SetWorkingDirectory(Path.GetDirectoryName(target));
                if (!String.IsNullOrEmpty(args)) link.SetArguments(args);
                if (!String.IsNullOrEmpty(icon)) link.SetIconLocation(icon, 0);
                if (!String.IsNullOrEmpty(description)) link.SetDescription(description);
                ((IPersistFile)link).Save(file, true);
            } finally { Marshal.ReleaseComObject(link); }
        }

        public static string Target(string file) {
            var link = Create();
            try {
                ((IPersistFile)link).Load(file, 0);
                var path = new StringBuilder(32768);
                link.GetPath(path, path.Capacity, IntPtr.Zero, 4); // SLGP_RAWPATH
                return path.ToString();
            } finally { Marshal.ReleaseComObject(link); }
        }
    }
}
