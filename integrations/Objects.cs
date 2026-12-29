// Local, read-only x64 diagnostics. Never open, duplicate or close another process's handles.
// Kernel object identities are transient deduplication keys. Do not expose or persist them.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Linq;
using System.Runtime.InteropServices;

namespace Wing {
    public sealed class Owner {
        public int Pid;
        public string Name;
        public int ProcessHandles;
        public int UniqueTargets;
        public int DuplicateReferences;
        public int ExclusiveTargets;
        public int MinimumInactiveTargets;
        public string Pattern;
    }
    public sealed class Snapshot {
        public int ActiveBefore, ActiveAfter, VisibleTargets, ProcessHandles, HiddenIdentities;
        public Owner[] Holders;
    }
    public static class Objects {
        [DllImport("ntdll.dll")]
        static extern int NtQuerySystemInformation(int info, IntPtr buffer, int size, out int required);
        static Dictionary<int,string> Live() {
            var live = new Dictionary<int,string>();
            foreach(var p in Process.GetProcesses()) using(p) {
                try { live[p.Id]=p.ProcessName; } catch { }
            }
            return live;
        }
        public static Snapshot Inspect() {
            if(IntPtr.Size!=8) throw new PlatformNotSupportedException("Requires 64-bit Windows.");
            var before=Live();
            var result=new Snapshot {ActiveBefore=before.Count};
            using(var current=Process.GetCurrentProcess()) {
                long own=current.Handle.ToInt64();
                int bytes=4*1024*1024;
                IntPtr buffer=IntPtr.Zero;
                try {
                    for(;;) {
                        if(bytes>128*1024*1024) throw new InvalidOperationException("Handle table too large.");
                        buffer=Marshal.AllocHGlobal(bytes);
                        int required;
                        int status=NtQuerySystemInformation(64,buffer,bytes,out required);
                        if(status==0) break;
                        if(status!=unchecked((int)0xc0000004)) throw new InvalidOperationException("Windows object information unavailable.");
                        Marshal.FreeHGlobal(buffer); buffer=IntPtr.Zero;
                        bytes=checked(Math.Max(required+65536,bytes*2));
                    }
                    long count=Marshal.ReadInt64(buffer);
                    if(count<=0 || count>(bytes-16)/40) throw new InvalidOperationException("Unrecognized handle table.");
                    int type=-1;
                    for(int n=0;n<count;n++) {
                        int p=16+n*40;
                        if(Marshal.ReadInt64(buffer,p+8)==current.Id && Marshal.ReadInt64(buffer,p+16)==own) {
                            type=Marshal.ReadInt16(buffer,p+30);break;
                        }
                    }
                    if(type<=0) throw new InvalidOperationException("Windows suppressed object types.");
                    var counts=new Dictionary<int,int>();
                    var targets=new Dictionary<int,HashSet<long>>();
                    var refs=new Dictionary<long,int>();
                    for(int n=0;n<count;n++) {
                        int p=16+n*40;
                        if(Marshal.ReadInt16(buffer,p+30)!=type) continue;
                        int pid=(int)Marshal.ReadInt64(buffer,p+8);
                        long identity=Marshal.ReadInt64(buffer,p);
                        result.ProcessHandles++;
                        if(identity==0){result.HiddenIdentities++;continue;}
                        if(!counts.ContainsKey(pid)){counts[pid]=0;targets[pid]=new HashSet<long>();}
                        counts[pid]++;
                        if(targets[pid].Add(identity)){
                            int c;refs.TryGetValue(identity,out c);refs[identity]=c+1;
                        }
                    }
                    if(result.HiddenIdentities>0) throw new InvalidOperationException("Windows redacted process identities. No reliable target counts.");
                    var after=Live();
                    result.ActiveAfter=after.Count;
                    result.VisibleTargets=refs.Count;
                    int liveBound=before.Keys.Union(after.Keys).Count();
                    var owners=new List<Owner>();
                    foreach(var item in targets) {
                        int pid=item.Key;
                        if(!before.ContainsKey(pid)||!after.ContainsKey(pid)||before[pid]!=after[pid]) continue;
                        int total=counts[pid], unique=item.Value.Count;
                        owners.Add(new Owner{Pid=pid,Name=before[pid],ProcessHandles=total,UniqueTargets=unique,
                          DuplicateReferences=total-unique,ExclusiveTargets=item.Value.Count(id=>refs[id]==1),
                          MinimumInactiveTargets=Math.Max(0,unique-liveBound),
                          Pattern=unique>liveBound?"retained-targets-likely":(total>=1000 && total>unique*10)?"repeated-references":"observe"});
                    }
                    result.Holders=owners.OrderByDescending(x=>x.ProcessHandles).ToArray();
                    return result;
                } finally { if(buffer!=IntPtr.Zero) Marshal.FreeHGlobal(buffer); }
            }
        }
    }
}
