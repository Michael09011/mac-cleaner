import Foundation
import Darwin
import IOKit
import IOKit.ps

public struct Metrics: Sendable {
    public var chip="Apple Silicon"; public var cores=ProcessInfo.processInfo.processorCount
    public var ram=Int64(ProcessInfo.processInfo.physicalMemory);public var used:Int64?
    public var total:Int64?;public var free:Int64?;public var cpu:Double?;public var cpuPercent:Double?;public var swap:Int64?; public var battery:Int?;public var cycles:Int?
    public var pressure="Unknown"; public var thermal=ProcessInfo.processInfo.thermalState.rawValue
    public init(){}
}
public enum Monitor {
    private static func cpuTicks()->[UInt32]? {
        var c=host_cpu_load_info();var count=mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size/MemoryLayout<integer_t>.size)
        let res=withUnsafeMutablePointer(to:&c){$0.withMemoryRebound(to:integer_t.self,capacity:Int(count)){host_statistics(mach_host_self(),HOST_CPU_LOAD_INFO,$0,&count)}}
        return res==KERN_SUCCESS ? [c.cpu_ticks.0,c.cpu_ticks.1,c.cpu_ticks.2,c.cpu_ticks.3]:nil
    }
    public static func snapshot()->Metrics {
        var m=Metrics()
        let first=cpuTicks()
        let disk=try? FileManager.default.attributesOfFileSystem(forPath:NSHomeDirectory())
        m.total=(disk?[.systemSize] as? NSNumber)?.int64Value;m.free=(disk?[.systemFreeSize] as? NSNumber)?.int64Value
        var info=vm_statistics64();var count=mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size/MemoryLayout<integer_t>.size)
        let result=withUnsafeMutablePointer(to:&info){$0.withMemoryRebound(to:integer_t.self,capacity:Int(count)){host_statistics64(mach_host_self(),HOST_VM_INFO64,$0,&count)}}
        if result==KERN_SUCCESS {m.used=Int64(info.active_count+info.wire_count+info.compressor_page_count)*Int64(vm_kernel_page_size)}
        var swap=xsw_usage();var size=MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage",&swap,&size,nil,0)==0 {m.swap=Int64(swap.xsu_used)}
        var n=0
        if sysctlbyname("machdep.cpu.brand_string",nil,&n,nil,0)==0 && n>0 && n<4096 {
            var chars=[CChar](repeating:0,count:n);if sysctlbyname("machdep.cpu.brand_string",&chars,&n,nil,0)==0 {m.chip=String(cString:chars)}
        }
        var loads=[Double](repeating:0,count:3); if getloadavg(&loads,3)>0 {m.cpu=loads[0]}
        if let blob=IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),let sources=IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] {
            for source in sources {
                if let d=IOPSGetPowerSourceDescription(blob,source)?.takeUnretainedValue() as? [String:Any],
                   let current=d[kIOPSCurrentCapacityKey] as? Int,let max=d[kIOPSMaxCapacityKey] as? Int,max>0 {m.battery=Int(Double(current)*100/Double(max));break}
            }
        }
        var level:Int32=0;size=MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level",&level,&size,nil,0)==0 {m.pressure=[1:"Normal",2:"Warning",4:"Critical"][Int(level)] ?? "Unknown"}
        let svc=IOServiceGetMatchingService(kIOMainPortDefault,IOServiceMatching("AppleSmartBattery"))
        if svc != IO_OBJECT_NULL {
            defer {IOObjectRelease(svc)}
            if let v=IORegistryEntryCreateCFProperty(svc,"CycleCount" as CFString,kCFAllocatorDefault,0)?.takeRetainedValue() as? NSNumber {m.cycles=v.intValue}
        }
        if let first {
            Thread.sleep(forTimeInterval:0.25)
            if let second=cpuTicks(), zip(first,second).allSatisfy({$0.1 >= $0.0}) {
                let delta=zip(first,second).map{Double($0.1-$0.0)}
                let sum=delta.reduce(0,+)
                if sum>0 {m.cpuPercent=100*(sum-delta[Int(CPU_STATE_IDLE)])/sum}
            }
        }
        return m
    }
    public static func processes()->[String] {
        // Fixed read-only OS utility; no command arguments, no shell, no network.
        let p=Process();p.executableURL=URL(fileURLWithPath:"/bin/ps");p.arguments=["-axo","pid=,pcpu=,rss=,comm=","-r"]
        let pipe=Pipe();p.standardOutput=pipe;p.standardError=FileHandle.nullDevice
        do {try p.run();let data=pipe.fileHandleForReading.readDataToEndOfFile();p.waitUntilExit();guard p.terminationStatus==0 else{return []};return String(decoding:data,as:UTF8.self).split(separator:"\n").prefix(30).map{String($0)}} catch {return []}
    }
}
