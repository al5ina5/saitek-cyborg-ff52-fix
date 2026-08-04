Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class DirectInputAxisCheck {
  const uint DI8DEVCLASS_GAMECTRL=4, DIEDFL_ATTACHEDONLY=1, DIDFT_AXIS=3, DIDFT_ANYINSTANCE=0x00FFFF00, DIDF_ABSAXIS=1, DIDOI_ASPECTPOSITION=1;
  const uint DISCL_BACKGROUND=8, DISCL_NONEXCLUSIVE=2;
  static List<Tuple<Guid,string>> devices = new List<Tuple<Guid,string>>();
  static EnumCallback enumCallback = EnumProc;

  [DllImport("dinput8.dll", EntryPoint="DirectInput8Create")]
  static extern int DirectInput8Create(IntPtr hinst, uint version, ref Guid riid, out IntPtr outPtr, IntPtr outer);
  [DllImport("kernel32.dll", CharSet=CharSet.Unicode)]
  static extern IntPtr GetModuleHandle(string name);
  [DllImport("kernel32.dll")] static extern IntPtr GetConsoleWindow();
  [UnmanagedFunctionPointer(CallingConvention.StdCall)]
  delegate int EnumCallback(IntPtr instance, IntPtr context);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)]
  delegate int EnumDevicesFn(IntPtr self, uint type, EnumCallback cb, IntPtr ctx, uint flags);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)]
  delegate int CreateDeviceFn(IntPtr self, ref Guid guid, out IntPtr dev, IntPtr outer);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)]
  delegate int SetDataFormatFn(IntPtr self, ref DIDATAFORMAT fmt);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)]
  delegate int SetCoopFn(IntPtr self, IntPtr hwnd, uint flags);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)]
  delegate int SimpleFn(IntPtr self);
  [UnmanagedFunctionPointer(CallingConvention.StdCall)]
  delegate int GetStateFn(IntPtr self, uint size, IntPtr data);

  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)]
  struct DIDEVICEINSTANCE {
    public uint dwSize; public Guid guidInstance; public Guid guidProduct;
    public uint dwDevType, dwFFDriverVersion, dwFFDriverRevision, dwFFDriverFlags, dwUsagePage, dwUsage;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst=260)] public string tszInstanceName;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst=260)] public string tszProductName;
  }
  [StructLayout(LayoutKind.Sequential)]
  struct DIDATAFORMAT { public uint dwSize,dwObjSize,dwFlags,dwDataSize,dwNumObjs; public IntPtr rgodf; }
  [StructLayout(LayoutKind.Sequential)]
  struct DIOBJECTDATAFORMAT { public IntPtr pguid; public uint dwOfs,dwType,dwFlags; }

  static IntPtr V(IntPtr obj,int index) {
    return Marshal.ReadIntPtr(Marshal.ReadIntPtr(obj), index*IntPtr.Size);
  }
  static T D<T>(IntPtr obj,int index) where T:class {
    return (T)(object)Marshal.GetDelegateForFunctionPointer(V(obj,index), typeof(T));
  }
  static int EnumProc(IntPtr p, IntPtr ctx) {
    var d=Marshal.PtrToStructure<DIDEVICEINSTANCE>(p);
    devices.Add(Tuple.Create(d.guidInstance, d.tszProductName));
    Console.WriteLine("device="+d.tszProductName+" guid="+d.guidInstance+" product="+d.guidProduct);
    return 1;
  }
  static Guid G(string s){return new Guid(s);}
  public static void Run() {
    Guid iid=G("BF798031-483A-4DA2-AA99-5D64ED369700");
    IntPtr di; int hr=DirectInput8Create(GetModuleHandle(null),0x0800,ref iid,out di,IntPtr.Zero);
    Console.WriteLine("create hr=0x"+hr.ToString("X8"));
    if(hr<0)return;
    var en=D<EnumDevicesFn>(di,4);
    hr=en(di,DI8DEVCLASS_GAMECTRL,enumCallback,IntPtr.Zero,DIEDFL_ATTACHEDONLY);
    Console.WriteLine("enum hr=0x"+hr.ToString("X8"));
    if(devices.Count==0)return;
    Guid chosen=devices[0].Item1;
    for(int i=0;i<devices.Count;i++) if(devices[i].Item2.IndexOf("Saitek",StringComparison.OrdinalIgnoreCase)>=0 || devices[i].Item2.IndexOf("Cyborg",StringComparison.OrdinalIgnoreCase)>=0){chosen=devices[i].Item1;break;}
    IntPtr dev; var cd=D<CreateDeviceFn>(di,3);
    hr=cd(di,ref chosen,out dev,IntPtr.Zero);
    Console.WriteLine("create-device hr=0x"+hr.ToString("X8"));
    if(hr<0)return;

    string[] gs={
      "A36D02E0-C9F3-11CF-BFC7-444553540000",
      "A36D02E1-C9F3-11CF-BFC7-444553540000",
      "A36D02E2-C9F3-11CF-BFC7-444553540000",
      "A36D02E3-C9F3-11CF-BFC7-444553540000"
    };
    int n=4; int objSize=Marshal.SizeOf<DIOBJECTDATAFORMAT>();
    IntPtr objs=Marshal.AllocHGlobal(objSize*n);
    var ptrs=new List<IntPtr>();
    for(int i=0;i<n;i++){
      IntPtr gp=Marshal.AllocHGlobal(16); ptrs.Add(gp);
      Marshal.StructureToPtr(G(gs[i]),gp,false);
      var od=new DIOBJECTDATAFORMAT{pguid=gp,dwOfs=(uint)(i*4),dwType=DIDFT_AXIS|DIDFT_ANYINSTANCE,dwFlags=DIDOI_ASPECTPOSITION};
      Marshal.StructureToPtr(od,IntPtr.Add(objs,i*objSize),false);
    }
    var fmt=new DIDATAFORMAT{dwSize=(uint)Marshal.SizeOf<DIDATAFORMAT>(),dwObjSize=(uint)objSize,dwFlags=DIDF_ABSAXIS,dwDataSize=16,dwNumObjs=4,rgodf=objs};
    var sdf=D<SetDataFormatFn>(dev,11); hr=sdf(dev,ref fmt); Console.WriteLine("set-format hr=0x"+hr.ToString("X8"));
    var scl=D<SetCoopFn>(dev,13); hr=scl(dev,GetConsoleWindow(),DISCL_BACKGROUND|DISCL_NONEXCLUSIVE); Console.WriteLine("set-coop hr=0x"+hr.ToString("X8"));
    var acq=D<SimpleFn>(dev,7); hr=acq(dev); Console.WriteLine("acquire hr=0x"+hr.ToString("X8"));
    var poll=D<SimpleFn>(dev,25); var gsfn=D<GetStateFn>(dev,9);
    for(int i=0;i<40;i++){
      poll(dev);
      IntPtr buf=Marshal.AllocHGlobal(16); hr=gsfn(dev,16,buf);
      int x=Marshal.ReadInt32(buf,0), y=Marshal.ReadInt32(buf,4), z=Marshal.ReadInt32(buf,8), r=Marshal.ReadInt32(buf,12);
      Console.WriteLine("state hr=0x"+hr.ToString("X8")+" x="+x+" y="+y+" z="+z+" r="+r);
      Marshal.FreeHGlobal(buf); System.Threading.Thread.Sleep(100);
    }
    D<SimpleFn>(dev,8)(dev);
    D<SimpleFn>(dev,2)(dev); D<SimpleFn>(di,2)(di);
    Marshal.FreeHGlobal(objs); foreach(var p in ptrs)Marshal.FreeHGlobal(p);
  }
}
'@
[DirectInputAxisCheck]::Run()
