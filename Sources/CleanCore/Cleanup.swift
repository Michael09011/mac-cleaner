import Foundation
import Darwin

public struct CleanupError: LocalizedError, Sendable {
    public let message:String
    public var errorDescription:String?{message}
    init(_ m:String){message=m}
}
public struct CacheFile: Codable,Identifiable,Sendable {
    public let root:String
    public let relative:String
    public let bytes:Int64
    let device:Int32
    let inode:UInt64
    let modified:Int
    let modifiedNS:Int
    let changed:Int
    let changedNS:Int
    public var id:String {root+"/"+relative}
    public var path:String{id}
    init(root:String,relative:String,s:stat){
        self.root=root;self.relative=relative;bytes=s.st_size;device=s.st_dev;inode=s.st_ino
        modified=s.st_mtimespec.tv_sec;modifiedNS=s.st_mtimespec.tv_nsec
        changed=s.st_ctimespec.tv_sec;changedNS=s.st_ctimespec.tv_nsec
    }
    func matches(_ s:stat,checkCTime:Bool)->Bool{
        Scan.kind(s)==S_IFREG && s.st_uid==geteuid() && s.st_nlink==1 && s.st_dev==device && s.st_ino==inode && s.st_size==bytes && s.st_mtimespec.tv_sec==modified && s.st_mtimespec.tv_nsec==modifiedNS && (!checkCTime || (s.st_ctimespec.tv_sec==changed && s.st_ctimespec.tv_nsec==changedNS))
    }
}
public struct CachePlan: Sendable {
    public let files:[CacheFile]
    public let warnings:[String]
    public let created:Date
}
public struct MoveReceipt:Codable,Identifiable,Sendable {
    public let id:String
    public let file:CacheFile
    public let date:Date
    public var trashName:String {"MacClean-"+id}
}
public struct CleanupOutcome:Sendable {
    public var moved=0
    public var bytes:Int64=0
    public var failures:[String]=[]
}
public final class CacheCleaner: @unchecked Sendable {
    private let home:String
    private let trash:String
    private let support:String
    private let fixture:Bool
    private let mockBusy:Bool
    private static let paths:[String:[String]]=[
        ".npm/_cacache":["node","npm","pnpm","yarn","codex","claude"],
        "Library/Caches/electron":["electron","node","codex"],
        "Library/Caches/electron-builder":["electron","node","codex"],
        "Library/Caches/pip":["python","pip","uv","codex"],
        ".cache/uv":["python","uv","codex"],
        "Library/Caches/Yarn":["node","yarn","npm","codex"],
        "Library/Caches/Homebrew":["brew","homebrew","ruby","codex"],
        "Library/Caches/com.apple.Safari":["safari","safaridavclient","webkit"],
        "Library/Caches/Google/Chrome":["google chrome","chrome"],
        "Library/Caches/Firefox":["firefox"],
        "Library/pnpm/store":["node","pnpm","npm","codex"],
        "Library/Caches/pnpm":["node","pnpm","npm","codex"]
    ]
    public init(){
        home=NSHomeDirectory();trash=home+"/.Trash";support=home+"/Library/Application Support/MacClean/Recovery";fixture=false;mockBusy=false
    }
    // The only testing override is confined to unique synthetic fixture roots.
    public init(testHome:String, busy:Bool)throws{
        guard testHome.hasPrefix("/private/tmp/MacCleanFixture-"),testHome.split(separator:"/").count==3,Scan.noLinks(testHome),let s=Scan.statAt(testHome),s.st_uid==geteuid(),Scan.kind(s)==S_IFDIR else{throw CleanupError("Invalid synthetic fixture root")}
        home=testHome;trash=home+"/.Trash";support=home+"/Library/Application Support/MacClean/Recovery";fixture=true;mockBusy=busy
    }
    public static func isEligible(_ p:String,home:String=NSHomeDirectory())->Bool {
        paths.keys.contains{p==home+"/"+$0}
    }
    private func key(_ root:String)->String? {Self.paths.keys.first{root==home+"/"+$0}}
    private static func safePart(_ p:String)->Bool {
        let n=p.lowercased()
        guard !p.isEmpty,p != ".",p != "..",!p.contains("/"),!Scan.protectedName(p) else{return false}
        let words=["credential","secret","token","history","keychain","session","password","identity"]
        return !words.contains(where:{n.contains($0)}) && ![".pem",".key",".p12",".keystore",".db",".sqlite",".sqlite3",".gguf",".safetensors",".cmo3",".moc3",".vrm",".blend"].contains(where:{n.hasSuffix($0)})
    }
    private func validatedParts(_ relative:String)throws->[String]{
        let parts=relative.split(separator:"/",omittingEmptySubsequences:false).map(String.init)
        guard !parts.isEmpty,parts.allSatisfy(Self.safePart),parts.count<100 else{throw CleanupError("Protected or invalid relative path")}
        return parts
    }
    private func dirFD(_ path:String)throws->Int32{
        guard path.hasPrefix("/"),path==Scan.normalized(path) else{throw CleanupError("Invalid directory")}
        var fd=open("/",O_RDONLY|O_DIRECTORY);guard fd>=0 else{throw CleanupError("Cannot open volume")}
        for part in path.split(separator:"/"){
            let n=openat(fd,String(part),O_RDONLY|O_DIRECTORY|O_NOFOLLOW)
            close(fd);guard n>=0 else{throw CleanupError("Directory missing, linked or inaccessible")};fd=n
        }
        return fd
    }
    private func parentFD(root:String,relative:String)throws->(Int32,String){
        let parts=try validatedParts(relative)
        var fd=try dirFD(root);var rootStat=stat()
        guard fstat(fd,&rootStat)==0,rootStat.st_uid==geteuid() else{close(fd);throw CleanupError("Unexpected root owner")}
        for part in parts.dropLast(){
            let n=openat(fd,part,O_RDONLY|O_DIRECTORY|O_NOFOLLOW);close(fd)
            guard n>=0 else{throw CleanupError("Ancestor changed")}
            var s=stat();guard fstat(n,&s)==0,s.st_dev==rootStat.st_dev,s.st_uid==geteuid() else{close(n);throw CleanupError("Ancestor on other volume or owned by another account")}
            fd=n
        }
        return(fd,parts.last!)
    }
    private func makeSubdir(_ fd:Int32,_ name:String)throws->Int32{
        if mkdirat(fd,name,0o700) != 0 && errno != EEXIST {throw CleanupError("Cannot create private recovery directory")}
        let opened=openat(fd,name,O_RDONLY|O_DIRECTORY|O_NOFOLLOW)
        guard opened>=0 else{throw CleanupError("Recovery directory inaccessible or linked")}
        var s=stat()
        guard fstat(opened,&s)==0,s.st_uid==geteuid(),s.st_mode & 0o022 == 0 else{close(opened);throw CleanupError("Unsafe recovery directory ownership or permissions")}
        return opened
    }
    private func receiptDir(create:Bool)throws->Int32{
        if !create{return try dirFD(support)}
        let base=try dirFD(home+"/Library/Application Support");defer{close(base)}
        let app=try makeSubdir(base,"MacClean");defer{close(app)}
        return try makeSubdir(app,"Recovery")
    }
    private func processCheck(_ root:String)throws{
        if fixture{if mockBusy{throw CleanupError("Fixture active-process guard")};return}
        guard let key=key(root),let blocked=Self.paths[key] else{throw CleanupError("Not an allowed cache")}
        // Only command executable names, not arguments or environment, are examined.
        let p=Process();p.executableURL=URL(fileURLWithPath:"/bin/ps");p.arguments=["-axo","uid=,comm="]
        let pipe=Pipe();p.standardOutput=pipe;p.standardError=FileHandle.nullDevice
        try p.run();let data=pipe.fileHandleForReading.readDataToEndOfFile();p.waitUntilExit()
        guard p.terminationStatus==0 else{throw CleanupError("Cannot check running processes")}
        for line in String(decoding:data,as:UTF8.self).split(separator:"\n"){
            let parts=line.split(maxSplits:1,whereSeparator:{$0.isWhitespace})
            guard parts.count==2,UInt32(parts[0])==geteuid() else{continue}
            let exec=URL(fileURLWithPath:String(parts[1])).lastPathComponent.lowercased()
            if blocked.contains(where:{exec==$0 || exec.hasPrefix($0+" ") || exec.hasPrefix($0+"-") || exec.hasPrefix($0+"." ) || ($0=="python" && exec.hasPrefix("python"))}) {
                throw CleanupError("Close related development tools before cleaning: "+exec)
            }
        }
        // lsof verifies accessible open files under the root. A warning or unknown result blocks cleanup.
        guard FileManager.default.isExecutableFile(atPath:"/usr/sbin/lsof") else{throw CleanupError("Open-file check unavailable")}
        let l=Process();l.executableURL=URL(fileURLWithPath:"/usr/sbin/lsof");l.arguments=["-nP","-t","+D",root]
        let out=Pipe(),err=Pipe();l.standardOutput=out;l.standardError=err
        let group=DispatchGroup();let sem=DispatchSemaphore(value:0);let state=PipeCapture()
        l.terminationHandler={_ in sem.signal()}
        try l.run()
        group.enter();DispatchQueue.global().async{state.setOut(out.fileHandleForReading.readDataToEndOfFile());group.leave()}
        group.enter();DispatchQueue.global().async{state.setErr(err.fileHandleForReading.readDataToEndOfFile());group.leave()}
        if sem.wait(timeout:.now()+20) == .timedOut {l.terminate();throw CleanupError("Open-file check timed out; no files moved")}
        guard group.wait(timeout:.now()+3) == .success else{throw CleanupError("Open-file result unavailable")}
        guard l.terminationStatus==1 || l.terminationStatus==0 else{throw CleanupError("Open-file check failed")}
        guard state.clear else{throw CleanupError("Cache in use or open-file check uncertain; no files moved")}
    }
    public func prepare(roots:[String],token:StopToken=StopToken())->CachePlan{
        var files=[CacheFile]();var warnings=[String]()
        for root in Set(roots).sorted(){
            if token.stopped{warnings.append("Cancelled");break}
            guard key(root) != nil,Scan.noLinks(root),let rs=Scan.statAt(root),Scan.kind(rs)==S_IFDIR,rs.st_uid==geteuid() else{warnings.append("Protected or unavailable: "+root);continue}
            var failed=false;var count=0
            guard let it=FileManager.default.enumerator(at:URL(fileURLWithPath:root),includingPropertiesForKeys:nil,options:[],errorHandler:{_,_ in failed=true;return false}) else{warnings.append("Cannot inspect "+root);continue}
            let start=files.count
            while let u=it.nextObject() as? URL {
                count+=1
                if count>250_000 || token.stopped || files.count>=2000 {warnings.append("Bounded plan; rescan later for remaining files");break}
                guard Scan.contained(u.path,in:root),let s=Scan.statAt(u.path),s.st_dev==rs.st_dev,s.st_uid==geteuid() else{it.skipDescendants();continue}
                guard let relative=u.path.hasPrefix(root+"/") ? String(u.path.dropFirst(root.count+1)):nil,(try? validatedParts(relative)) != nil else{it.skipDescendants();continue}
                if Scan.kind(s)==S_IFLNK{it.skipDescendants();continue}
                guard Scan.kind(s)==S_IFREG,s.st_nlink==1,s.st_size>0,Date().timeIntervalSince1970-Double(s.st_mtimespec.tv_sec)>=86400 else{continue}
                files.append(CacheFile(root:root,relative:relative,s:s))
            }
            if failed{files.removeSubrange(start..<files.count);warnings.append("Permission error: skipped entire target "+root)}
            if files.count>=2000{break}
        }
        if token.stopped{files=[]}
        return CachePlan(files:files,warnings:warnings,created:Date())
    }
    private func persist(_ receipt:MoveReceipt,fd:Int32)throws{
        let name=receipt.id+".json"
        let f=openat(fd,name,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW,0o600)
        guard f>=0 else{throw CleanupError("Cannot create recovery journal")}
        let handle=FileHandle(fileDescriptor:f,closeOnDealloc:true)
        defer{try? handle.close()}
        try handle.write(contentsOf:JSONEncoder().encode(receipt))
        guard fsync(f)==0,fsync(fd)==0 else{throw CleanupError("Cannot synchronize recovery journal")}
    }
    public func execute(_ plan:CachePlan,token:StopToken=StopToken())->CleanupOutcome{
        var out=CleanupOutcome()
        guard Date().timeIntervalSince(plan.created)<=600,!plan.files.isEmpty,plan.files.count<=2000 else{out.failures=["Plan empty, expired or invalid"];return out}
        do{
            let trashFD=try dirFD(trash);defer{close(trashFD)}
            var ts=stat();guard fstat(trashFD,&ts)==0,ts.st_uid==geteuid(),ts.st_mode & 0o022==0 else{throw CleanupError("Unsafe or inaccessible Trash")}
            let journal=try receiptDir(create:true);defer{close(journal)}
            for (root,files) in Dictionary(grouping:plan.files,by:{$0.root}).sorted(by:{$0.key<$1.key}) {
                if token.stopped {break}
                guard key(root) != nil else{out.failures.append("Protected target");continue}
                do{try processCheck(root)}catch{out.failures.append("\(root): \(error.localizedDescription)");continue}
                for (index,f) in files.enumerated() {
                    if token.stopped{break}
                    if index>0 && index%100==0 {do{try processCheck(root)}catch{out.failures.append(error.localizedDescription);break}}
                    do{
                        let (parent,name)=try parentFD(root:root,relative:f.relative);defer{close(parent)}
                        var before=stat()
                        guard fstatat(parent,name,&before,AT_SYMLINK_NOFOLLOW)==0,f.matches(before,checkCTime:true),before.st_dev==ts.st_dev,Date().timeIntervalSince1970-Double(before.st_mtimespec.tv_sec)>=86400 else{throw CleanupError("File changed, linked, recent or different volume")}
                        let receipt=MoveReceipt(id:UUID().uuidString,file:f,date:Date())
                        try persist(receipt,fd:journal)
                        // One exclusive directory per file holds the original filename and is recoverable.
                        guard mkdirat(trashFD,receipt.trashName,0o700)==0 else{throw CleanupError("Trash name collision")}
                        let box=openat(trashFD,receipt.trashName,O_RDONLY|O_DIRECTORY|O_NOFOLLOW)
                        guard box>=0 else{throw CleanupError("Trash directory unavailable")}
                        defer{close(box)}
                        var latest=stat()
                        guard fstatat(parent,name,&latest,AT_SYMLINK_NOFOLLOW)==0,f.matches(latest,checkCTime:true) else{throw CleanupError("File changed during confirmation")}
                        guard renameatx_np(parent,name,box,name,UInt32(RENAME_EXCL))==0 else{throw CleanupError("Trash move failed (no overwrite)")}
                        var after=stat()
                        guard fstatat(box,name,&after,AT_SYMLINK_NOFOLLOW)==0,f.matches(after,checkCTime:false) else{
                            _=renameatx_np(box,name,parent,name,UInt32(RENAME_EXCL))
                            throw CleanupError("Identity changed during move; attempted exclusive rollback")
                        }
                        out.moved+=1;out.bytes+=f.bytes
                    }catch{if out.failures.count<100{out.failures.append(f.path+": "+error.localizedDescription)}}
                }
            }
        }catch{out.failures.append(error.localizedDescription)}
        return out
    }
    private func validReceipt(_ r:MoveReceipt)->Bool{UUID(uuidString:r.id) != nil && key(r.file.root) != nil && (try? validatedParts(r.file.relative)) != nil}
    public func history()->[MoveReceipt]{
        guard let fd=try? receiptDir(create:false) else{return []};defer{close(fd)}
        let list=(try? FileManager.default.contentsOfDirectory(atPath:support)) ?? []
        var records=[MoveReceipt]()
        for name in list.sorted().prefix(10000) where name.hasSuffix(".json") && UUID(uuidString:String(name.dropLast(5))) != nil{
            let f=openat(fd,name,O_RDONLY|O_NOFOLLOW|O_NONBLOCK);guard f>=0 else{continue}
            var s=stat()
            guard fstat(f,&s)==0,Scan.kind(s)==S_IFREG,s.st_size<=16384,s.st_uid==geteuid() else{close(f);continue}
            let handle=FileHandle(fileDescriptor:f,closeOnDealloc:true)
            if let data=try? handle.readToEnd(),let r=try? JSONDecoder().decode(MoveReceipt.self,from:data),name==r.id+".json",validReceipt(r){records.append(r)}
            try? handle.close()
        }
        return records.sorted{$0.date>$1.date}
    }
    public func canRestore(_ r:MoveReceipt)->Bool{
        guard validReceipt(r),let name=try? validatedParts(r.file.relative).last,let box=try? dirFD(trash+"/"+r.trashName) else{return false}
        defer{close(box)};var s=stat();return fstatat(box,name,&s,AT_SYMLINK_NOFOLLOW)==0 && r.file.matches(s,checkCTime:false)
    }
    public func restore(_ r:MoveReceipt)throws{
        guard validReceipt(r),history().contains(where:{$0.id==r.id && $0.file.id==r.file.id}),canRestore(r) else{throw CleanupError("Recorded Trash item unavailable")}
        try processCheck(r.file.root)
        let (parent,name)=try parentFD(root:r.file.root,relative:r.file.relative);defer{close(parent)}
        let trashFD=try dirFD(trash);defer{close(trashFD)}
        let box=openat(trashFD,r.trashName,O_RDONLY|O_DIRECTORY|O_NOFOLLOW);guard box>=0 else{throw CleanupError("Trash item unavailable")};defer{close(box)}
        var s=stat();guard fstatat(box,name,&s,AT_SYMLINK_NOFOLLOW)==0,r.file.matches(s,checkCTime:false),renameatx_np(box,name,parent,name,UInt32(RENAME_EXCL))==0 else{throw CleanupError("Restore refused: original exists, changed file, or permission failure")}
    }
}
private final class PipeCapture:@unchecked Sendable{
    private let lock=NSLock();private var out=Data(),err=Data()
    func setOut(_ d:Data){lock.lock();out=d;lock.unlock()}
    func setErr(_ d:Data){lock.lock();err=d;lock.unlock()}
    var clear:Bool{lock.lock();defer{lock.unlock()};return out.isEmpty && err.isEmpty}
}
