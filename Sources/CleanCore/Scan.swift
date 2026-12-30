import Foundation
import Darwin
import CryptoKit

public enum Group: String, CaseIterable, Sendable { case system, developer, ai, apps, disk, startup, trash }
public enum Risk: String, Sendable { case review, protected }
public struct Target: Identifiable, Sendable {
    public let name: String; public let path: String; public let group: Group; public let risk: Risk; public let reason: String
    public var id: String { path }
    public init(_ name: String, _ path: String, _ group: Group, _ risk: Risk, _ reason: String) { self.name=name; self.path=path; self.group=group; self.risk=risk; self.reason=reason }
}
public struct FileSample: Identifiable, Sendable {
    public let path: String; public let bytes: Int64; public let modified: Date
    public var id: String { path }
}
public struct Result: Identifiable, Sendable {
    public let target: Target; public var bytes: Int64=0; public var files=0; public var skipped=0; public var partial=false; public var exists=false; public var samples: [FileSample]=[]; public var projects: [String]=[]
    public var id: String { target.id }
}
public final class StopToken: @unchecked Sendable {
    private let lock=NSLock(); private var value=false
    public init() {}
    public func cancel(){ lock.lock(); value=true; lock.unlock() }
    public var stopped: Bool { lock.lock(); defer {lock.unlock()}; return value }
}
public enum Scan {
    public static let maxEntries=250_000
    public static func statAt(_ path:String)->stat? { var s=stat(); return lstat(path,&s)==0 ? s:nil }
    public static func kind(_ s:stat)->mode_t { s.st_mode & S_IFMT }
    public static func normalized(_ path:String)->String {
        guard path.hasPrefix("/") else{return ""}
        var parts=[Substring]()
        for p in path.split(separator:"/") {
            if p=="." {continue}
            if p==".." {if !parts.isEmpty {parts.removeLast()};continue}
            parts.append(p)
        }
        return "/"+parts.joined(separator:"/")
    }
    public static func contained(_ path:String, in root:String)->Bool {
        let p=normalized(path), r=normalized(root)
        return r != "/" && p.hasPrefix(r+"/")
    }
    // Deny symlinks at every component, including ancestor components.
    public static func noLinks(_ path:String)->Bool {
        let p=normalized(path)
        guard p.hasPrefix("/") else {return false}
        var cursor=""
        for part in p.split(separator:"/") {
            cursor += "/"+part
            guard let s=statAt(cursor), kind(s) != S_IFLNK else {return false}
        }
        return true
    }
    private static func openRegularNoLinks(_ path:String)->Int32 {
        var d=open("/",O_RDONLY|O_DIRECTORY)
        guard d>=0 else{return -1}
        let parts=normalized(path).split(separator:"/")
        guard !parts.isEmpty else{close(d);return -1}
        for (i,p) in parts.enumerated() {
            let flags:Int32 = i==parts.count-1 ? O_RDONLY|O_NOFOLLOW|O_NONBLOCK : O_RDONLY|O_DIRECTORY|O_NOFOLLOW
            let n=openat(d,String(p),flags);close(d);guard n>=0 else{return -1};d=n
        }
        return d
    }
    public static func protectedName(_ name:String)->Bool {
        let n=name.lowercased()
        return [".git",".ssh",".gnupg",".aws",".kube",".env",".codex",".claude","keychains","mail","messages","photos library.photoslibrary"].contains(n) || n.hasPrefix(".env.") || n.hasSuffix(".keychain-db")
    }
    public static func run(_ target:Target, token:StopToken=StopToken(), maxEntries:Int=Scan.maxEntries, captureSamples:Bool=false, onProgress:(Int)->Void={_ in})->Result {
        var r=Result(target:target)
        let path=normalized(target.path)
        if captureSamples && statAt(path+"/.git") != nil {r.projects.append(path)}
        guard path != "/", let root=statAt(path) else {return r}
        guard noLinks(path) else {r.partial=true;r.skipped=1;return r}
        r.exists=true
        let limit=max(1,min(maxEntries,Scan.maxEntries)); var visited=0
        var hardlinks=Set<String>(); var sampleBuffer=[FileSample]()
        func account(_ p:String,_ s:stat) {
            if kind(s) != S_IFREG {r.skipped+=1;return}
            if s.st_nlink>1 {
                guard hardlinks.insert("\(s.st_dev):\(s.st_ino)").inserted else {r.skipped+=1;return}
            }
            let size=max(0,Int64(s.st_size)); r.bytes += size; r.files+=1
            if captureSamples {
                sampleBuffer.append(FileSample(path:p,bytes:size,modified:Date(timeIntervalSince1970:Double(s.st_mtimespec.tv_sec))))
                if sampleBuffer.count>=2000 {sampleBuffer=Array(sampleBuffer.sorted{$0.bytes>$1.bytes}.prefix(500))}
            }
        }
        if kind(root)==S_IFREG {account(path,root);r.samples=sampleBuffer;return r}
        guard kind(root)==S_IFDIR else {r.skipped=1;r.partial=true;return r}
        let url=URL(fileURLWithPath:path,isDirectory:true)
        var errors=0
        guard let iter=FileManager.default.enumerator(at:url,includingPropertiesForKeys:nil,options:[],errorHandler:{_,_ in errors+=1;return !token.stopped}) else {r.partial=true;return r}
        while let child=iter.nextObject() as? URL {
            if token.stopped || visited>=limit {r.partial=true;break}
            visited+=1
            if visited % 256 == 0 {onProgress(visited)}
            guard contained(child.path,in:path), let s=statAt(child.path), s.st_dev==root.st_dev else {iter.skipDescendants();r.skipped+=1;continue}
            if kind(s)==S_IFLNK || protectedName(child.lastPathComponent) {iter.skipDescendants();r.skipped+=1;continue}
            if kind(s)==S_IFDIR {
                if captureSamples && r.projects.count<100 {
                    let markers=["node_modules","build","dist","target",".build","DerivedData"]
                    if markers.contains(child.lastPathComponent) || Scan.statAt(child.path+"/.git") != nil {r.projects.append(child.path)}
                }
                continue
            }
            account(child.path,s)
        }
        r.skipped+=errors; r.partial = r.partial || errors>0
        r.samples=Array(sampleBuffer.sorted{$0.bytes>$1.bytes}.prefix(500)); onProgress(visited)
        return r
    }
    // Explicit opt-in folder only, regular files and same metadata before/after hashing.
    public static func duplicates(_ samples:[FileSample], root:String, token:StopToken=StopToken(), cap:Int64=2_000_000_000)->[[FileSample]] {
        let sameSize=Dictionary(grouping:samples.filter{$0.bytes>0},by:{$0.bytes})
        var remaining=cap; var out=[[FileSample]]()
        for group in sameSize.values where group.count>1 {
            var hashes=[String:[FileSample]]()
            for f in group {
                if token.stopped {return out}
                guard f.bytes<=remaining, contained(f.path,in:root), noLinks(f.path), !f.path.split(separator:"/").contains(where:{protectedName(String($0))}), let before=statAt(f.path),kind(before)==S_IFREG,before.st_nlink==1,before.st_size==f.bytes else {continue}
                let fd=openRegularNoLinks(f.path)
                guard fd>=0 else {continue}
                var opened=stat()
                guard fstat(fd,&opened)==0, kind(opened)==S_IFREG, opened.st_ino==before.st_ino, opened.st_dev==before.st_dev else {close(fd);continue}
                let handle=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
                var sha=SHA256(); var readBytes:Int64=0; var good=true
                do {
                    while let data=try handle.read(upToCount:1<<20), !data.isEmpty {
                        readBytes+=Int64(data.count);remaining-=Int64(data.count);sha.update(data:data)
                        if token.stopped || remaining<0 || readBytes>f.bytes {good=false;break}
                    }
                } catch {good=false}
                var after=stat(); let stable=fstat(fd,&after)==0 && after.st_size==before.st_size && after.st_mtimespec.tv_sec==before.st_mtimespec.tv_sec && after.st_mtimespec.tv_nsec==before.st_mtimespec.tv_nsec
                try? handle.close()
                if good && stable && readBytes==f.bytes {hashes[sha.finalize().map{String(format:"%02x",$0)}.joined(),default:[]].append(f)}
            }
            out.append(contentsOf:hashes.values.filter{$0.count>1})
        }
        return out
    }
}
public enum Catalog {
    public static func targets(home:String)->[Target] {
        var a=[Target]()
        func add(_ n:String,_ p:String,_ g:Group,_ risk:Risk = .review,_ reason:String="Regenerable cache candidate; review and close related apps first.") {a.append(Target(n,home+"/"+p,g,risk,reason))}
        add("User caches","Library/Caches",.system,.protected,"Aggregate only; includes app-specific state. Not additive with other categories.")
        add("User logs","Library/Logs",.system,.review,"Logs may be needed for diagnosis; review only.")
        add("Trash"," .Trash".trimmingCharacters(in:.whitespaces),.trash,.protected,"Never empty automatically.")
        add("Safari cache","Library/Caches/com.apple.Safari",.system)
        add("Chrome cache","Library/Caches/Google/Chrome",.system)
        add("Firefox cache","Library/Caches/Firefox",.system)
        for (n,p) in [("npm",".npm/_cacache"),("pnpm","Library/pnpm/store"),("pnpm (cache)","Library/Caches/pnpm"),("Yarn","Library/Caches/Yarn"),("pip","Library/Caches/pip"),("uv",".cache/uv"),("Gradle",".gradle/caches"),("Maven",".m2/repository"),("Homebrew","Library/Caches/Homebrew"),("Electron","Library/Caches/electron"),("electron-builder","Library/Caches/electron-builder"),("Xcode DerivedData","Library/Developer/Xcode/DerivedData")] {add(n,p,.developer)}
        add("Docker local data","Library/Containers/com.docker.docker/Data/vms",.developer,.protected,"Disk image includes containers and volumes; never clean. Daemon inventory is not implemented.")
        for (n,p) in [("Codex configuration / history",".codex"),("Claude Code configuration / history",".claude"),("LM Studio models",".lmstudio/models"),("Legacy LM Studio models",".cache/lm-studio/models"),("Ollama models",".ollama/models"),("Codex runtime cache",".cache/codex-runtimes"),("Codex projects","Documents/Codex")] {add(n,p,.ai,.protected,"Read-only aggregate; preserve models, authentication, conversations, projects and active runtimes.")}
        // Only immediate runtime-install directories; older ones are review candidates, never auto-clean.
        let base=home+"/.cache/codex-runtimes"
        if Scan.noLinks(base), let list=try? FileManager.default.contentsOfDirectory(atPath:base) {
            for n in list.sorted().prefix(500) where n.hasPrefix("codex-runtime-install-") {
                let p=base+"/"+n
                guard let s=Scan.statAt(p),Scan.kind(s)==S_IFDIR else {continue}
                let stale=Date().timeIntervalSince1970-Double(s.st_mtimespec.tv_sec)>7*86400
                a.append(Target(n,p,.ai,.protected,stale ? "Older than 7 days; active tool protection required. Review only.":"Recent runtime; protected."))
            }
        }
        for base in [home+"/.lmstudio/models",home+"/.cache/lm-studio/models",home+"/.ollama/models/blobs"] where Scan.noLinks(base) {
            if let children=try? FileManager.default.contentsOfDirectory(atPath:base) {
                for n in children.sorted().prefix(200) {a.append(Target(n,base+"/"+n,.ai,.protected,"Model or model storage group; never auto-clean."))}
            }
        }
        return a
    }
    public static func apps(home:String)->[Target] {
        var a=[Target]()
        for base in ["/Applications",home+"/Applications","/System/Applications"] where Scan.noLinks(base) {
            for n in (try? FileManager.default.contentsOfDirectory(atPath:base)) ?? [] where n.hasSuffix(".app") {
                let p=base+"/"+n
                a.append(Target(String(n.dropLast(4)),p,.apps,.protected,"App inventory only; uninstall is disabled."))
            }
        }
        return a.sorted{$0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending}
    }
    public static func startup(home:String)->[Target] {
        var a=[Target]()
        for base in [home+"/Library/LaunchAgents","/Library/LaunchAgents","/Library/LaunchDaemons","/System/Library/LaunchAgents","/System/Library/LaunchDaemons"] where Scan.noLinks(base) {
            for n in (try? FileManager.default.contentsOfDirectory(atPath:base)) ?? [] where n.hasSuffix(".plist") {
                a.append(Target(n,base+"/"+n,.startup,.protected,"Launch configuration inventory only; no unload or modification."))
            }
        }
        return a
    }
    public static func related(bundleID:String,home:String)->[Target] {
        guard !bundleID.isEmpty,bundleID.range(of:"^[A-Za-z0-9][A-Za-z0-9.-]+$",options:.regularExpression) != nil, !bundleID.contains("..") else {return []}
        return ["Library/Caches/","Library/Preferences/","Library/Application Support/","Library/Containers/","Library/Saved Application State/"].map {prefix in
            let suffix=prefix.contains("Preferences") ? ".plist":prefix.contains("Saved Application") ? ".savedState":""
            return Target(prefix+bundleID,home+"/"+prefix+bundleID+suffix,.apps,.protected,"Exact bundle-ID match; ownership/dependencies not proven.")
        }.filter{Scan.noLinks($0.path)}
    }
}
