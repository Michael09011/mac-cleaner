import SwiftUI
import AppKit
import CleanCore
import UniformTypeIdentifiers

enum Page: String, CaseIterable, Identifiable {
    case dashboard,smart,system,developer,ai,apps,disk,monitor,startup,history,settings
    var id:String{rawValue}
    var icon:String{switch self{case .dashboard:return "square.grid.2x2";case .smart:return "sparkle.magnifyingglass";case .system:return "internaldrive";case .developer:return "hammer";case .ai:return "cpu";case .apps:return "square.stack";case .disk:return "chart.bar.xaxis";case .monitor:return "waveform.path.ecg";case .startup:return "power";case .history:return "clock.arrow.circlepath";case .settings:return "gearshape"}}
    var labels:[String]{switch self{case .dashboard:return ["Overview","대시보드","概要"];case .smart:return ["Smart Scan","스마트 스캔","スマートスキャン"];case .system:return ["System","시스템 정리","システム"];case .developer:return ["Developer","개발 환경","開発環境"];case .ai:return ["AI Workspace","AI 환경","AI 環境"];case .apps:return ["Applications","애플리케이션","アプリ"];case .disk:return ["Disk Analysis","디스크 분석","ディスク分析"];case .monitor:return ["System Monitor","시스템 모니터","モニター"];case .startup:return ["Startup Items","시작 프로그램","起動項目"];case .history:return ["Activity & Recovery","정리 및 복구 기록","履歴と復元"];case .settings:return ["Settings","설정","設定"]}}
}
@MainActor final class Model: ObservableObject {
    @Published var page:Page? = .dashboard
    @Published var query=""
    @Published var showPlan=false
    @Published var showCleanup=false
    @Published var cleanupPlan:CachePlan?
    @Published var recoveries=[MoveReceipt]()
    @Published var restoring:MoveReceipt?
    @Published var confirmRestore=false
    @Published var notice=""
    @Published var showNotice=false
    private let cleaner:CacheCleaner
    let scanHome:String
    init(){
        #if DEBUG
        if Bundle.main.bundleIdentifier=="com.michael09011.macclean.fixture" {
            let h="/private/tmp/MacCleanFixture-"+UUID().uuidString
            let fm=FileManager.default
            do {
                try fm.createDirectory(atPath:h,withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
                try fm.createDirectory(atPath:h+"/Library/Application Support",withIntermediateDirectories:true)
                try fm.createDirectory(atPath:h+"/.Trash",withIntermediateDirectories:false,attributes:[.posixPermissions:0o700])
                try fm.createDirectory(atPath:h+"/.npm/_cacache",withIntermediateDirectories:true)
                let f=h+"/.npm/_cacache/fixture-cache"
                try Data("synthetic fixture only".utf8).write(to:URL(fileURLWithPath:f))
                try fm.setAttributes([.modificationDate:Date(timeIntervalSinceNow:-172800)],ofItemAtPath:f)
                cleaner=try CacheCleaner(testHome:h,busy:false);scanHome=h;return
            }catch{fatalError("Fixture initialization refused")}
        }
        #endif
        cleaner=CacheCleaner();scanHome=NSHomeDirectory()
    }
    func eligible(_ path:String)->Bool{CacheCleaner.isEligible(path,home:scanHome)}
    func prepareCleanup(){
        guard !running else{return}
        let roots=results.filter{selected.contains($0.id) && $0.exists && !$0.partial && eligible($0.target.path)}.map{$0.target.path}
        guard !roots.isEmpty else{showPlan=true;return}
        let token=StopToken();stop=token;running=true;status="Preparing safe cleanup";completed=0;total=1
        Task.detached{
            let plan=self.cleaner.prepare(roots:roots,token:token)
            await MainActor.run{self.cleanupPlan=plan;self.running=false;self.status="";self.showCleanup=true}
        }
    }
    func cleanApproved(){
        guard !running,let p=cleanupPlan,!p.files.isEmpty else{return}
        let token=StopToken();stop=token;showCleanup=false;running=true;status="Moving approved cache files to Trash";completed=0;total=1
        Task.detached{
            let outcome=self.cleaner.execute(p,token:token)
            let receipts=self.cleaner.history().filter{self.cleaner.canRestore($0)}
            await MainActor.run{
                self.running=false;self.status="";self.cleanupPlan=nil;self.selected=[];self.results=[];self.recoveries=receipts
                self.notice="Trash: \(outcome.moved) files · \(ByteCountFormatter.string(fromByteCount:outcome.bytes,countStyle:.file))"+(token.stopped ? " (cancelled)":"")+(outcome.failures.isEmpty ? "":"\n"+outcome.failures.prefix(12).joined(separator:"\n"))
                self.history.insert("\(Date().formatted()) • "+self.notice,at:0);self.showNotice=true;self.refresh()
            }
        }
    }
    func refreshRecovery(){
        guard !running else{return}
        Task.detached{
            let list=self.cleaner.history().filter{self.cleaner.canRestore($0)}
            await MainActor.run{self.recoveries=list}
        }
    }
    func restoreApproved(){
        guard !running,let receipt=restoring else{return}
        running=true;status="Restoring cache file";completed=0;total=1
        Task.detached{
            let message:String
            do{try self.cleaner.restore(receipt);message="Restored: "+receipt.file.path}catch{message=error.localizedDescription}
            let list=self.cleaner.history().filter{self.cleaner.canRestore($0)}
            await MainActor.run{self.running=false;self.status="";self.recoveries=list;self.restoring=nil;self.notice=message;self.history.insert("\(Date().formatted()) • "+message,at:0);self.showNotice=true}
        }
    }
    @Published var oldOnly=false
    @Published var results:[CleanCore.Result]=[]
    @Published var running=false
    @Published var status=""
    @Published var count=0
    @Published var completed=0
    @Published var total=0
    @Published var metrics=Metrics()
    @Published var processRows=[String]()
    @Published var selected=Set<String>()
    @Published var history=[String]()
    @Published var duplicates=[[FileSample]]()
    @Published var folder:String?
    @Published var diskSamples=[FileSample]()
    @Published var details:[CleanCore.Result]=[]
    private var stop:StopToken?
    func refresh(){Task.detached {let m=Monitor.snapshot();await MainActor.run {self.metrics=m}}}
    func processRefresh(){Task.detached{let p=Monitor.processes();await MainActor.run{self.processRows=p}}}
    func cancel(){stop?.cancel()}
    func scan(_ page:Page){
        guard !running else{return}
        if page == .disk {chooseFolder();return}
        let h=scanHome
        let targets:[Target]
        switch page{
        case .apps:targets=Catalog.apps(home:h)
        case .startup:targets=Catalog.startup(home:h)
        case .system:targets=Catalog.targets(home:h).filter{$0.group == .system || $0.group == .trash}
        case .developer:targets=Catalog.targets(home:h).filter{$0.group == .developer}
        case .ai:targets=Catalog.targets(home:h).filter{$0.group == .ai}
        default:targets=Catalog.targets(home:h)
        }
        start(targets)
    }
    func chooseFolder(){
        let panel=NSOpenPanel();panel.canChooseDirectories=true;panel.canChooseFiles=false;panel.allowsMultipleSelection=false
        panel.message="Select a folder for local, read-only analysis. No files are changed."
        if panel.runModal() == .OK,let u=panel.url {
            folder=u.path;diskSamples=[];duplicates=[];start([Target(u.lastPathComponent,u.path,.disk,.protected,"User-selected analysis; no deletion.")],samples:true)
        }
    }
    func start(_ targets:[Target],samples:Bool=false){
        guard !running else{return}
        let token=StopToken();stop=token;results=[];selected=[];details=[];running=true;completed=0;total=targets.count;status="";count=0
        Task.detached {
            for t in targets {
                if token.stopped{break}
                await MainActor.run{self.status=t.name;self.count=0}
                let r=Scan.run(t,token:token,captureSamples:samples){c in Task{@MainActor in self.count=c}}
                await MainActor.run{self.results.append(r);self.completed+=1;if samples {self.diskSamples=r.samples}}
            }
            await MainActor.run{self.running=false;self.status="";self.history.insert("\(Date().formatted()) • Read-only scan: \(self.completed)/\(self.total)"+(token.stopped ? " (cancelled)":""),at:0);self.refresh()}
        }
    }
    func hash(){
        guard !running,let f=folder,!diskSamples.isEmpty else{return};let token=StopToken();stop=token;running=true;status="SHA-256";let s=diskSamples
        Task.detached{let groups=Scan.duplicates(s,root:f,token:token);await MainActor.run{self.duplicates=groups;self.running=false;self.status="";self.history.insert("\(Date().formatted()) • SHA-256 groups: \(groups.count)",at:0)}}
    }
    func appDetails(_ r:CleanCore.Result){
        guard !running, Scan.noLinks(r.target.path),let id=Bundle(url:URL(fileURLWithPath:r.target.path))?.bundleIdentifier else{return}
        let targets=Catalog.related(bundleID:id,home:NSHomeDirectory()); running=true;let token=StopToken();stop=token
        Task.detached{let d=targets.map{Scan.run($0,token:token)};await MainActor.run{self.details=d;self.running=false}}
    }
}

@main struct MacCleanApp: App {
    @StateObject var model=Model()
    var body:some Scene {WindowGroup("MacClean · Alpha"){Content(model:model).frame(minWidth:920,minHeight:640)}.defaultSize(width:1150,height:760)}
}
struct Content:View {
    @ObservedObject var model:Model
    @AppStorage("language") var lang="system"
    @AppStorage("appearance") var appearance="system"
    var query:String{model.query}
    var oldOnly:Bool{model.oldOnly}
    var index:Int {let l=lang=="system" ? Locale.preferredLanguages.first ?? "en":lang;return l.hasPrefix("ko") ? 1:l.hasPrefix("ja") ? 2:0}
    func tr(_ en:String,_ ko:String,_ ja:String)->String{[en,ko,ja][index]}
    var page:Page{model.page ?? .dashboard}
    let accent=Color(red:0.15,green:0.63,blue:0.79)
    func bytes(_ n:Int64?)->String{guard let n else{return "—"};return ByteCountFormatter.string(fromByteCount:n,countStyle:.file)}
    var filtered:[CleanCore.Result] {model.results.filter{ r in
        let group=r.target.group
        let match:Bool
        switch page{case .system:match=group == .system || group == .trash;case .developer:match=group == .developer;case .ai:match=group == .ai;case .apps:match=group == .apps;case .startup:match=group == .startup;case .disk:match=group == .disk;default:match=true}
        return match && (query.isEmpty || r.target.name.localizedCaseInsensitiveContains(query) || r.target.path.localizedCaseInsensitiveContains(query))
    }.sorted{$0.bytes>$1.bytes}}
    var body:some View{
        NavigationSplitView{
            VStack(alignment:.leading,spacing:12){
                HStack(spacing:10){Image(systemName:"sparkles").font(.system(size:26,weight:.semibold)).foregroundStyle(accent);VStack(alignment:.leading,spacing:2){Text(Bundle.main.bundleIdentifier=="com.michael09011.macclean.fixture" ? "MacClean Fixture":"MacClean").font(.title2.bold());Text("0.1.1 · ALPHA").font(.system(size:10,weight:.semibold,design:.monospaced)).foregroundStyle(.secondary)}}.padding(.horizontal,14).padding(.top,16)
                List(Page.allCases,selection:$model.page){p in Label(p.labels[index],systemImage:p.icon).tag(p)}.listStyle(.sidebar)
                Label(tr("Local only · Safe Trash","로컬 전용 · 안전 정리","ローカル専用・ゴミ箱"),systemImage:"lock.shield").font(.caption).foregroundStyle(.secondary).padding(14)
            }.navigationSplitViewColumnWidth(min:205,ideal:235,max:265)
        }detail:{
            ScrollView{
                VStack(alignment:.leading,spacing:18){
                    HStack{VStack(alignment:.leading,spacing:5){Text(page.labels[index]).font(.system(size:32,weight:.bold));Text(tr("Native tools. Your files stay yours.","네이티브 관리 도구. 파일은 내 맥에만.","ネイティブ管理。ファイルはローカルに。")).foregroundStyle(.secondary)};Spacer();Text("ARM64").font(.system(.caption,design:.monospaced)).padding(8).background(accent.opacity(0.12),in:Capsule())}
                    if model.running{VStack(alignment:.leading){ProgressView(value:Double(model.completed),total:Double(max(1,model.total)));HStack{Text(model.status+" · "+String(model.count)).lineLimit(1);Spacer();Button(tr("Cancel","취소","キャンセル")){model.cancel()}}.font(.caption)}}
                    switch page{
                    case .dashboard: overview
                    case .monitor:monitor
                    case .history:history
                    case .settings:settings
                    default:scanPage
                    }
                }.padding(28).frame(maxWidth:1250,alignment:.leading)
            }.background(Color(nsColor:.windowBackgroundColor))
        }.preferredColorScheme(appearance=="dark" ? .dark : appearance=="light" ? .light:nil)
        .onAppear{model.refresh()}
        .onChange(of:model.page){ _,p in if p == .history { model.refreshRecovery() }}
        .sheet(isPresented:$model.showCleanup){cleanupSheet}
        .overlay(alignment:.bottom){Color.clear.frame(width:1,height:1).alert(tr("Operation result","작업 결과","操作結果"),isPresented:$model.showNotice){Button("OK",role:.cancel){}}message:{Text(model.notice)}}
        .alert(tr("Review only","검토 전용","確認のみ"),isPresented:$model.showPlan){Button("OK",role:.cancel){}}message:{Text("\(model.selected.count) · "+tr("Selected paths remain untouched. Only approved cache paths can be moved to Trash; permanent deletion is disabled.","선택 경로는 변경하지 않았어. 허용된 캐시만 휴지통으로 이동할 수 있고 영구 삭제는 비활성화되어 있어.","選択されたファイルは変更されません。許可済みキャッシュのみゴミ箱へ移動できます。完全削除は無効です。"))}
    }
    var cleanupSheet:some View {
        VStack(alignment:.leading,spacing:16) {
            Text(tr("Confirm move to Trash","휴지통 이동 확인","ゴミ箱への移動を確認")).font(.title2.bold())
            if let p=model.cleanupPlan {
                Text(tr("Only listed cache files older than 24 hours. Related tools must be closed. No permanent deletion.","아래에 표시된 24시간 이상 지난 캐시 파일만 이동해. 관련 개발 도구를 종료해야 해. 영구 삭제하지 않아.","24時間以上前の一覧のキャッシュのみ。関連ツールを終了してください。完全削除しません。"))
                Text("\(p.files.count) · "+bytes(p.files.reduce(Int64(0)){$0+$1.bytes})).font(.headline)
                if !p.warnings.isEmpty {Text(p.warnings.joined(separator:"\n")).font(.caption).foregroundStyle(.orange)}
                ScrollView{LazyVStack(alignment:.leading){ForEach(p.files){f in HStack{Text(f.path.replacingOccurrences(of:NSHomeDirectory(),with:"~")).lineLimit(2).textSelection(.enabled);Spacer();Text(bytes(f.bytes)).monospacedDigit()}.font(.caption).padding(.vertical,3)}}}
                Text(tr("Trash space is reclaimed only after you empty Trash yourself. Recovery is available while items remain and the original path is free.","실제 공간 확보는 직접 휴지통을 비워야 해. 항목이 남아 있고 원래 경로가 비어 있으면 복구할 수 있어.","空き容量はゴミ箱を空にした後に増えます。項目が残り元のパスが空いていれば復元できます。")).font(.caption).foregroundStyle(.secondary)
                HStack{Button(tr("Cancel","취소","キャンセル")){model.showCleanup=false;model.cleanupPlan=nil};Spacer();Button(tr("Move listed files to Trash","표시된 파일을 휴지통으로 이동","一覧をゴミ箱へ移動"),role:.destructive){model.cleanApproved()}.buttonStyle(.borderedProminent).disabled(p.files.isEmpty)}
            }
        }.padding(24).frame(width:750,height:530)
    }
    func card(_ title:String,_ value:String,_ symbol:String)->some View {
        VStack(alignment:.leading,spacing:9){Image(systemName:symbol).font(.title2).foregroundStyle(accent);Text(value).font(.system(.title2,design:.rounded).weight(.semibold)).lineLimit(2);Text(title).font(.caption).foregroundStyle(.secondary)}
        .frame(maxWidth:.infinity,alignment:.leading).padding(18).background(.regularMaterial,in:RoundedRectangle(cornerRadius:17))
    }
    var overview:some View {VStack(alignment:.leading,spacing:18){
        HStack{card(tr("Available storage","사용 가능 공간","空き容量"),bytes(model.metrics.free),"internaldrive");card(tr("Physical memory","설치 메모리","物理メモリ"),bytes(model.metrics.ram),"memorychip");card(tr("Hardware","하드웨어","ハードウェア"),model.metrics.chip,"cpu")}
        if let total=model.metrics.total,let free=model.metrics.free,total>0 {VStack(alignment:.leading){Text(tr("Data volume","데이터 볼륨","データボリューム")).font(.headline);ProgressView(value:Double(max(0,total-free)),total:Double(total)).tint(accent);Text(bytes(total-free)+" / "+bytes(total)).font(.caption).foregroundStyle(.secondary)}.padding(20).background(.regularMaterial,in:RoundedRectangle(cornerRadius:16))}
        VStack(alignment:.leading,spacing:14){Label(tr("Scan before making changes","변경 전에 스캔","変更前にスキャン"),systemImage:"checkmark.shield").font(.title2.bold());Text(tr("Inspect caches, developer tools and local AI storage. Category totals overlap; they are not reclaimable space.","캐시·개발 도구·AI 저장소를 분석해. 항목별 용량은 중복될 수 있으며 확보 가능 용량이 아니야.","キャッシュ、開発ツール、AI ストレージを検査。カテゴリの容量は重複する場合があります。")).foregroundStyle(.secondary);Button{model.page = .smart;model.scan(.smart)}label:{Label(tr("Run Smart Scan","스마트 스캔 시작","スマートスキャン"),systemImage:"magnifyingglass")}.buttonStyle(.borderedProminent).tint(accent).disabled(model.running)}.padding(24).frame(maxWidth:.infinity,alignment:.leading).background(accent.opacity(0.09),in:RoundedRectangle(cornerRadius:20))
    }}
    var scanPage:some View {VStack(alignment:.leading,spacing:12){
        HStack{Button{model.scan(page)}label:{Label(page == .disk ? tr("Choose folder","폴더 선택","フォルダ選択"):tr("Scan","스캔","スキャン"),systemImage:"magnifyingglass")}.buttonStyle(.borderedProminent).tint(accent).disabled(model.running)
            TextField(tr("Search paths","경로 검색","パス検索"),text:$model.query).textFieldStyle(.roundedBorder).frame(maxWidth:270)
            Spacer();Button(tr("Review selected cleanup","선택 정리 검토","選択した整理を確認")){model.prepareCleanup()}.disabled(model.selected.isEmpty||model.running)
        }
        if !filtered.isEmpty {
            VStack(alignment:.leading,spacing:6){Text(tr("Largest scan targets","사용량 상위 대상","容量上位")).font(.headline);ForEach(Array(filtered.filter{$0.exists}.prefix(5))){r in HStack{Text(r.target.name).font(.caption).frame(width:170,alignment:.leading).lineLimit(1);ProgressView(value:Double(r.bytes),total:Double(max(1,filtered.first?.bytes ?? 1))).tint(accent);Text(bytes(r.bytes)).font(.caption.monospacedDigit()).frame(width:95,alignment:.trailing)}}}.padding(12).background(.thinMaterial,in:RoundedRectangle(cornerRadius:12))
        }
        Text(tr("Read-only • logical file sizes • up to 250,000 entries per target • skipped links and protected names • no automatic removal","읽기 전용 · 논리 크기 · 대상당 최대 25만 항목 · 링크 및 보호 이름 제외 · 자동 삭제 없음","読み取り専用・論理サイズ・対象ごと25万件まで・リンク保護・自動削除なし")).font(.caption).foregroundStyle(.secondary)
        if page == .disk {HStack{
            Button(tr("Check sampled duplicates","표본 중복 검사","重複サンプル検査")){model.hash()}.disabled(model.running || model.diskSamples.isEmpty)
            Toggle(tr("Older than 90 days","90일 이상","90日以上"),isOn:$model.oldOnly).toggleStyle(.switch)
            Spacer();Text(tr("Top 500 files; SHA-256 up to 2 GB","상위 500개 파일 · SHA-256 최대 2GB","上位500件・SHA-256最大2GB")).font(.caption).foregroundStyle(.secondary)
        }}
        if filtered.isEmpty{Text(tr("No results. Start a scan.","스캔을 시작해.","スキャンを開始してください。")).foregroundStyle(.secondary).padding(30)}
        ForEach(filtered){r in resultRow(r)}
        if page == .disk {
            ForEach(model.results.flatMap{$0.projects},id:\.self){p in Label(p,systemImage:"hammer").font(.caption).textSelection(.enabled)}
            Text(tr("Largest files (sample)","대용량 파일 표본","大容量ファイル")).font(.headline)
            ForEach(model.diskSamples.filter{!oldOnly || Date().timeIntervalSince($0.modified)>90*86400}.filter{query.isEmpty || $0.path.localizedCaseInsensitiveContains(query)}){f in
                HStack{Text(f.path).lineLimit(1).truncationMode(.middle);Spacer();Text(bytes(f.bytes)).monospacedDigit()}.font(.caption).padding(5)
            }
            ForEach(Array(model.duplicates.enumerated()),id:\.offset){i,g in VStack(alignment:.leading){Text("SHA-256 #\(i+1) · "+bytes(g.first?.bytes)).font(.headline);ForEach(g){f in Text(f.path).font(.caption).textSelection(.enabled)}}.padding(12).frame(maxWidth:.infinity,alignment:.leading).background(.thinMaterial,in:RoundedRectangle(cornerRadius:12))}
        }
        if !model.details.isEmpty && page == .apps {Text(tr("Exact bundle ID matches","정확한 번들 ID 일치 항목","バンドルID一致")).font(.headline);ForEach(model.details){resultRow($0)}}
    }}
    @ViewBuilder func resultRow(_ r:CleanCore.Result)->some View{
        HStack(spacing:12){
            Toggle("",isOn:Binding(get:{model.selected.contains(r.id)},set:{v in if v{model.selected.insert(r.id)}else{model.selected.remove(r.id)}})).labelsHidden().disabled(!r.exists)
            Image(systemName:r.target.risk == .protected ? "lock.shield":"folder").foregroundStyle(r.target.risk == .protected ? .secondary:accent)
            VStack(alignment:.leading,spacing:4){Text(r.target.name).font(.headline);Text(r.target.path.replacingOccurrences(of:NSHomeDirectory(),with:"~")).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle);Text(r.target.reason).font(.caption2).foregroundStyle(.secondary).lineLimit(2)}
            Spacer()
            VStack(alignment:.trailing){Text(r.exists ? bytes(r.bytes):tr("Unavailable","없음/접근 불가","利用不可")).font(.system(.headline,design:.monospaced))
                Text(r.partial ? tr("Partial","일부만 스캔","一部のみ"):model.eligible(r.target.path) ? tr("Trash eligible","정리 가능","整理可能"):tr("Protected / review","보호 / 검토","保護・確認")).font(.caption).foregroundStyle(r.partial ? .orange:.secondary)
            }
            if page == .apps,r.target.path.hasSuffix(".app"){Button(tr("Related","관련 파일","関連")){model.appDetails(r)}.disabled(model.running)}
        }.padding(12).background(.regularMaterial,in:RoundedRectangle(cornerRadius:12))
    }
    var monitor:some View{VStack(alignment:.leading,spacing:14){
        HStack{card(tr("CPU utilization","CPU 사용률","CPU使用率"),model.metrics.cpuPercent.map{String(format:"%.1f%%",$0)} ?? "—","cpu");card(tr("Active + wired + compressed","활성·고정·압축 메모리","使用メモリ"),bytes(model.metrics.used),"memorychip");card(tr("Swap","스왑","スワップ"),bytes(model.metrics.swap),"arrow.left.arrow.right")}
        HStack{card(tr("Battery","배터리","バッテリー"),model.metrics.battery.map{String($0)+"%"} ?? "—","battery.75percent");card(tr("Memory pressure","메모리 압력","メモリ負荷"),model.metrics.pressure,"gauge.with.dots.needle.50percent");card(tr("Battery cycles","배터리 사이클","充電サイクル"),model.metrics.cycles.map{String($0)} ?? "—","bolt.circle")}
        HStack{Button(tr("Refresh metrics","지표 새로고침","指標を更新")){model.refresh()};Button(tr("Sample processes","프로세스 조회","プロセス表示")){model.processRefresh()}}
        Text("PID · CPU % · RSS KiB · COMMAND").font(.caption.monospaced()).foregroundStyle(.secondary)
        ForEach(Array(model.processRows.enumerated()),id:\.offset){_,s in Text(s).font(.caption.monospaced()).textSelection(.enabled).lineLimit(1)}
    }}
    var history:some View{VStack(alignment:.leading,spacing:10){
        HStack{Label(tr("Recoverable cache files","복구 가능한 캐시 파일","復元可能なキャッシュ"),systemImage:"arrow.uturn.backward.circle").font(.headline);Spacer();Button(tr("Refresh","새로고침","更新")){model.refreshRecovery()}.disabled(model.running);Button(tr("Open Trash","휴지통 열기","ゴミ箱を開く")){NSWorkspace.shared.open(URL(fileURLWithPath:model.scanHome+"/.Trash",isDirectory:true))}}
        Text(tr("Only files still present in MacClean Trash folders. Restore never overwrites another file.","MacClean 휴지통 폴더에 남아 있는 파일만 표시해. 복구 시 기존 파일은 덮어쓰지 않아.","MacClean のゴミ箱に残るファイルのみ。復元時に上書きしません。")).foregroundStyle(.secondary)
        ForEach(Array(model.recoveries.prefix(200))){r in HStack{VStack(alignment:.leading){Text(r.file.path.replacingOccurrences(of:NSHomeDirectory(),with:"~")).font(.caption).textSelection(.enabled);Text(bytes(r.file.bytes)+" · "+r.date.formatted()).font(.caption2).foregroundStyle(.secondary)};Spacer();Button(tr("Restore","복구","復元")){model.restoring=r;model.confirmRestore=true}.disabled(model.running)}.padding(8)}
        Text(tr("Showing up to 200 recent recoverable items","최근 복구 가능 항목 최대 200개 표시","最新200件まで表示")).font(.caption).foregroundStyle(.secondary)
        Divider()
        ForEach(Array(model.history.enumerated()),id:\.offset){_,s in Text(s).font(.caption).padding(6)}
    }.alert(tr("Restore selected file?","선택 파일 복구?","選択したファイルを復元しますか？"),isPresented:$model.confirmRestore){Button(tr("Cancel","취소","キャンセル"),role:.cancel){};Button(tr("Restore","복구","復元")){model.restoreApproved()}}message:{Text(model.restoring?.file.path ?? "")}}
    var settings:some View{VStack(alignment:.leading,spacing:18){
        Picker(tr("Language","언어","言語"),selection:$lang){Text("System").tag("system");Text("English").tag("en");Text("한국어").tag("ko");Text("日本語").tag("ja")}.pickerStyle(.segmented)
        Picker(tr("Appearance","테마","外観"),selection:$appearance){Text("System").tag("system");Text("Light").tag("light");Text("Dark").tag("dark")}.pickerStyle(.segmented)
        Label(tr("No account • No telemetry • No sudo","계정 없음 · 텔레메트리 없음 · sudo 없음","アカウントなし・通信なし・sudoなし"),systemImage:"lock")
        Text(tr("Alpha: selected allowlisted caches may move to Trash; permanent deletion, uninstall, Docker prune and startup modification are disabled.","알파: 선택한 허용 캐시는 휴지통 이동 가능. 영구 삭제, 앱 제거, Docker 및 시작 항목 변경은 잠금 상태야.","アルファ版：許可済みキャッシュのみゴミ箱へ。完全削除、アンインストール、Docker、起動項目変更は無効。")).foregroundStyle(.secondary)
    }}
}
