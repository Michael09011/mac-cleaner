import Foundation
import Darwin
import CleanCore

// This executable creates its own private test root. Never accepts an external target.
let fm=FileManager.default
let root=URL(fileURLWithPath:"/private/tmp",isDirectory:true).appendingPathComponent("MacCleanFixture-"+UUID().uuidString,isDirectory:true)
try fm.createDirectory(at:root,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
defer {try? fm.removeItem(at:root)} // exclusively the synthetic test tree
let source=root.appendingPathComponent("source",isDirectory:true)
let quarantine=root.appendingPathComponent("quarantine",isDirectory:true)
try fm.createDirectory(at:source,withIntermediateDirectories:false)
try fm.createDirectory(at:quarantine,withIntermediateDirectories:false)
func write(_ name:String,_ value:String)throws{try Data(value.utf8).write(to:source.appendingPathComponent(name),options:.withoutOverwriting)}
try write("a.txt","fixture");try write("b.txt","fixture");try write("c.txt","different")
try fm.createDirectory(at:source.appendingPathComponent(".git"),withIntermediateDirectories:false)
try Data("protected".utf8).write(to:source.appendingPathComponent(".git/history"))
let outside=root.appendingPathComponent("outside.txt");try Data("outside".utf8).write(to:outside)
try fm.createSymbolicLink(at:source.appendingPathComponent("link"),withDestinationURL:outside)
var passed=0
func check(_ condition:@autoclosure()->Bool,_ name:String){if condition(){passed+=1;print("PASS "+name)}else{print("FAIL "+name);exit(1)}}
let target=Target("Fixture",source.path,.disk,.protected,"synthetic")
let result=Scan.run(target,captureSamples:true)
check(result.files==3 && result.bytes==23,"logical sizes, skip symlink and Git history")
check(result.skipped>=2,"protected names and symlink accounted")
check(!Scan.contained(root.path+"/source-other/a",in:source.path),"prefix boundary")
check(!Scan.contained(source.path+"/../outside.txt",in:source.path),"path traversal")
check(!Scan.noLinks(source.path+"/link"),"symlink rejection")
let groups=Scan.duplicates(result.samples,root:source.path)
check(groups.count==1 && groups[0].count==2,"hash duplicate group")
let stop=StopToken();stop.cancel()
check(Scan.run(target,token:stop).partial,"cancelled scan")
check(Scan.run(target,maxEntries:1).partial,"bounded scan")
let nonexistent=Target("Missing",root.path+"/missing",.disk,.protected,"synthetic")
check(!Scan.run(nonexistent).exists,"missing root reported")
let bad=Target("Link",source.path+"/link",.disk,.protected,"synthetic")
check(Scan.run(bad).partial,"linked root blocked")
check(Catalog.related(bundleID:"../../tmp",home:root.path).isEmpty,"bundle ID traversal blocked")
// Fixture-only reversible move using held directory descriptors and exclusive rename.
// No app target can invoke this code; real Trash integration remains disabled.
let input=open(source.path,O_RDONLY|O_DIRECTORY|O_NOFOLLOW)
let output=open(quarantine.path,O_RDONLY|O_DIRECTORY|O_NOFOLLOW)
guard input>=0,output>=0 else{fatalError("Fixture directory open")}
defer {close(input);close(output)}
func move(_ n:String,active:Bool,from:Int32,to:Int32,expected:stat)->Bool{
    guard !active,!n.contains("/"),n != ".",n != "..",!Scan.protectedName(n) else{return false}
    var actual=stat()
    guard fstatat(from,n,&actual,AT_SYMLINK_NOFOLLOW)==0,Scan.kind(actual)==S_IFREG,actual.st_nlink==1,
          actual.st_dev==expected.st_dev,actual.st_ino==expected.st_ino,actual.st_size==expected.st_size,
          actual.st_mtimespec.tv_sec==expected.st_mtimespec.tv_sec,actual.st_mtimespec.tv_nsec==expected.st_mtimespec.tv_nsec else{return false}
    return renameatx_np(from,n,to,n,UInt32(RENAME_EXCL))==0
}
let original=Scan.statAt(source.path+"/a.txt")!
check(!move("a.txt",active:true,from:input,to:output,expected:original),"active-process policy blocks move")
check(!move("../outside.txt",active:false,from:input,to:output,expected:original),"escape blocked")
check(!move("link",active:false,from:input,to:output,expected:original),"symlink move blocked")
check(move("a.txt",active:false,from:input,to:output,expected:original),"exclusive fixture quarantine")
check(!fm.fileExists(atPath:source.path+"/a.txt") && fm.fileExists(atPath:quarantine.path+"/a.txt"),"quarantine state")
try write("a.txt","collision")
let stored=Scan.statAt(quarantine.path+"/a.txt")!
check(!move("a.txt",active:false,from:output,to:input,expected:stored),"restore refuses overwrite")
try fm.removeItem(at:source.appendingPathComponent("a.txt")) // only generated collision fixture
check(move("a.txt",active:false,from:output,to:input,expected:stored),"exclusive fixture restore")
check((try! String(contentsOf:source.appendingPathComponent("a.txt"),encoding:.utf8))=="fixture","restored original")
let changed=Scan.statAt(source.path+"/c.txt")!
try Data("changed length".utf8).write(to:source.appendingPathComponent("c.txt"))
check(!move("c.txt",active:false,from:input,to:output,expected:changed),"changed-file snapshot refused")
let big=root.appendingPathComponent("bulk",isDirectory:true);try fm.createDirectory(at:big,withIntermediateDirectories:false)
for i in 0..<10000 {try Data(repeating:0,count:64).write(to:big.appendingPathComponent("file-\(i)"))}
let now=CFAbsoluteTimeGetCurrent()
let scale=Scan.run(Target("Synthetic bulk",big.path,.disk,.protected,"synthetic"),captureSamples:true)
let elapsed=CFAbsoluteTimeGetCurrent()-now
check(scale.files==10000 && scale.bytes==640000 && scale.samples.count==500 && !scale.partial,"10,000-file bounded sample")
print(String(format:"SYNTHETIC SCAN: %.3f sec, %d files, retained samples %d",elapsed,scale.files,scale.samples.count))
print("PASS BASELINE \(passed); no real user files touched")

// Production cleanup API with fixture-only guard: same code, no real Trash.
let fixtureHome=root.path
try fm.createDirectory(atPath:fixtureHome+"/Library/Application Support",withIntermediateDirectories:true)
try fm.createDirectory(atPath:fixtureHome+"/.Trash",withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
let cache=fixtureHome+"/.npm/_cacache"
try fm.createDirectory(atPath:cache,withIntermediateDirectories:true)
let cacheFile=cache+"/old-data"
try Data("cache".utf8).write(to:URL(fileURLWithPath:cacheFile))
try fm.setAttributes([.modificationDate:Date(timeIntervalSinceNow:-172800)],ofItemAtPath:cacheFile)
try Data("fresh".utf8).write(to:URL(fileURLWithPath:cache+"/fresh"))
try Data("secret".utf8).write(to:URL(fileURLWithPath:cache+"/token.txt"))
try fm.setAttributes([.modificationDate:Date(timeIntervalSinceNow:-172800)],ofItemAtPath:cache+"/token.txt")
try fm.createSymbolicLink(atPath:cache+"/pointer",withDestinationPath:outside.path)
let live=try CacheCleaner(testHome:fixtureHome,busy:false)
let busy=try CacheCleaner(testHome:fixtureHome,busy:true)
let plan=live.prepare(roots:[cache,source.path])
check(plan.files.count==1 && plan.files[0].path==cacheFile,"production plan: only old allowlisted regular file")
check(busy.execute(plan).moved==0 && fm.fileExists(atPath:cacheFile),"production busy guard blocks")
let executed=live.execute(plan)
if executed.moved != 1 {print("production move failure",executed.failures)}
check(executed.moved==1 && executed.bytes==5 && !fm.fileExists(atPath:cacheFile),"production Trash transaction")
check(fm.fileExists(atPath:cache+"/fresh") && fm.fileExists(atPath:cache+"/token.txt"),"production preserves fresh and protected items")
let history=live.history();guard let receipt=history.first(where:{live.canRestore($0)}) else{fatalError("Receipt missing")}
check(live.canRestore(receipt),"persistent receipt reload")
try Data("collision".utf8).write(to:URL(fileURLWithPath:cacheFile))
do{try live.restore(receipt);check(false,"production collision refused")}catch{check(true,"production collision refused")}
try fm.removeItem(atPath:cacheFile) // synthetic collision only
try live.restore(receipt)
check((try! String(contentsOfFile:cacheFile,encoding:.utf8))=="cache" && !live.canRestore(receipt),"production restore verified")
let next=live.prepare(roots:[cache])
try Data("changed".utf8).write(to:URL(fileURLWithPath:cacheFile))
check(live.execute(next).moved==0,"production stale plan refused")
let blockedDir=cache+"/blocked"
try fm.createDirectory(atPath:blockedDir,withIntermediateDirectories:false)
let blockedFile=blockedDir+"/old"
try Data("old".utf8).write(to:URL(fileURLWithPath:blockedFile))
try fm.setAttributes([.modificationDate:Date(timeIntervalSinceNow:-172800)],ofItemAtPath:blockedFile)
let permissionPlan=live.prepare(roots:[cache])
try fm.setAttributes([.posixPermissions:0o000],ofItemAtPath:blockedDir)
let permissionOutcome=live.execute(permissionPlan)
try fm.setAttributes([.posixPermissions:0o700],ofItemAtPath:blockedDir)
check(permissionOutcome.moved==0 && fm.fileExists(atPath:blockedFile),"production permission error preserves file")
let linkPlan=live.prepare(roots:[cache])
try fm.moveItem(atPath:blockedDir,toPath:cache+"/original-dir")
try fm.createSymbolicLink(atPath:blockedDir,withDestinationPath:cache+"/original-dir")
check(live.execute(linkPlan).moved==0 && fm.fileExists(atPath:cache+"/original-dir/old"),"production ancestor swap to symlink refused")
print("ALL CHECKS PASSED: \(passed)")
