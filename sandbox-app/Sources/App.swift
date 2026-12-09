
import SwiftUI
import WebKit
import UniformTypeIdentifiers
import Network

@main struct IPAToolApp: App { var body: some Scene { WindowGroup { ContentView() } } }

struct ContentView: View {
    var body: some View {
        TabView {
            WebScreen(title:"IPATool", url:"https://getipa.storeios.net")
                .tabItem{Label("IPATool",systemImage:"arrow.down.app.fill")}
            TestFlightView()
                .tabItem{Label("TestFlight",systemImage:"airplane.circle.fill")}
            PairingView()
                .tabItem{Label("Cài gốc",systemImage:"iphone.radiowaves.left.and.right")}
        }.tint(.orange)
    }
}

// MARK: Web sandbox (login session shared via cookie store)
struct WebScreen: View {
    let title:String; let url:String
    @StateObject private var model=WebModel()
    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                WebView(url: url, model: model)
                if model.progress < 1 {
                    ProgressView(value: model.progress).tint(.orange)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { model.reload() } label: { Image(systemName: "arrow.clockwise") }
                }
            }
        }
    }
}
final class WebModel:ObservableObject{@Published var progress:Double=0;weak var webView:WKWebView?;func reload(){webView?.reload()}}
struct WebView:UIViewRepresentable{
    let url:String;let model:WebModel
    func makeCoordinator()->Coordinator{Coordinator(model:model)}
    func makeUIView(context:Context)->WKWebView{let c=WKWebViewConfiguration();c.websiteDataStore = .default()
        let v=WKWebView(frame:.zero,configuration:c);v.navigationDelegate=context.coordinator
        v.allowsBackForwardNavigationGestures=true;model.webView=v
        if let u=URL(string:url){v.load(URLRequest(url:u))};return v}
    func updateUIView(_ v:WKWebView,context:Context){}
    final class Coordinator:NSObject,WKNavigationDelegate{let model:WebModel;private var obs:NSKeyValueObservation?
        init(model:WebModel){self.model=model}
        func webView(_ w:WKWebView,didStartProvisionalNavigation n:WKNavigation!){
            obs=w.observe(\.estimatedProgress){[weak self]v,_ in DispatchQueue.main.async{self?.model.progress=v.estimatedProgress}}}
        func webView(_ w:WKWebView,decidePolicyFor a:WKNavigationAction,decisionHandler:@escaping(WKNavigationActionPolicy)->Void){
            if let u=a.request.url,let s=u.scheme,s != "http", s != "https", s != "about"{UIApplication.shared.open(u);decisionHandler(.cancel);return}
            decisionHandler(.allow)}}}

// MARK: Sandbox API using cookies from web login
enum Sandbox {
    static let base="https://getipa.storeios.net"
    static func request(_ path:String,method:String="GET",body:[String:Any]?=nil) async throws -> Data {
        let cookies=await WKWebsiteDataStore.default().httpCookieStore.allCookies()
        var req=URLRequest(url:URL(string:base+path)!);req.httpMethod=method
        let mine=cookies.filter{$0.domain.contains("storeios.net")}
        if !mine.isEmpty{req.setValue(mine.map{"\($0.name)=\($0.value)"}.joined(separator:"; "),forHTTPHeaderField:"Cookie")}
        if let body{req.setValue("application/json",forHTTPHeaderField:"Content-Type")
            req.httpBody=try JSONSerialization.data(withJSONObject:body)}
        let (data,resp)=try await URLSession.shared.data(for:req)
        if let h=resp as? HTTPURLResponse,h.statusCode>=400{
            let j=(try? JSONSerialization.jsonObject(with:data)) as? [String:Any]
            throw NSError(domain:"sandbox",code:h.statusCode,userInfo:[NSLocalizedDescriptionKey:(j?["error"] as? String) ?? "HTTP \(h.statusCode)"])}
        return data
    }
}

struct TFBuild:Decodable{let id:String?;let version:String?;let buildNumber:String?;let fileSize:Int64?;let expiration:String?}
struct TFApp:Decodable,Identifiable{let appId:String;let name:String?;let bundleId:String?;let icon:String?;let live:Bool?;let build:TFBuild?
    var id:String{appId}}
struct TFList:Decodable{let success:Bool;let apps:[TFApp]?;let error:String?}
struct TFDownload:Decodable{let success:Bool;let url:String?;let name:String?;let error:String?}

struct TestFlightView:View{
    @State private var apps:[TFApp]=[]
    @State private var status="Đăng nhập GrandSlam ở tab IPATool trước, rồi bấm Tải danh sách."
    @State private var busy=false
    @State private var downloaded:[String:String]=[:]
    var body:some View{NavigationStack{List{
        Section{Text(status).font(.footnote).foregroundStyle(.secondary)
            Button(busy ? "Đang tải…" : "Tải danh sách beta"){Task{await load()}}.disabled(busy)}
        ForEach(apps){a in HStack(spacing:12){
            AsyncImage(url: URL(string: a.icon ?? ""), content: { img in img.resizable() }, placeholder: { RoundedRectangle(cornerRadius: 10).fill(.orange.opacity(0.2)) })
                .frame(width:48,height:48).clipShape(RoundedRectangle(cornerRadius:10))
            VStack(alignment:.leading){Text(a.name ?? a.appId).font(.headline)
                Text("\(a.build?.version ?? "--") (\(a.build?.buildNumber ?? "--")) · \(fmt(a.build?.fileSize))")
                    .font(.caption).foregroundStyle(.secondary)
                if let f=downloaded[a.appId]{Text("Đã tải: \(f)").font(.caption2).foregroundStyle(.green)}}
            Spacer()
            Button("Nhận"){Task{await download(a)}}.buttonStyle(.borderedProminent).disabled(busy || a.live != true)
        }}
    }.navigationTitle("TestFlight")}}
    func fmt(_ b:Int64?)->String{guard let b else{return "--"};return String(format:"%.1f MB",Double(b)/1048576)}
    func load()async{busy=true;defer{busy=false}
        do{let d=try await Sandbox.request("/api/testflight/apps")
            let r=try JSONDecoder().decode(TFList.self,from:d);apps=r.apps ?? []
            status=apps.isEmpty ? "Không có beta nào." : "\(apps.count) beta đã tham gia."
        }catch{status="Lỗi: \(error.localizedDescription). Cần phiên GrandSlam ở tab IPATool."}}
    func download(_ a:TFApp)async{busy=true;defer{busy=false};status="Đang tải IPA \(a.name ?? "")…"
        do{let d=try await Sandbox.request("/api/testflight/download",method:"POST",body:["appId":a.appId])
            let r=try JSONDecoder().decode(TFDownload.self,from:d)
            guard let u=r.url,let url=URL(string:u) else{status="Lỗi: \(r.error ?? "không có link")";return}
            let (tmp,_)=try await URLSession.shared.download(from:url)
            let name=url.lastPathComponent
            let dest=FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent(name)
            try? FileManager.default.removeItem(at:dest);try FileManager.default.moveItem(at:tmp,to:dest)
            downloaded[a.appId]=name;status="Đã tải IPA về máy. Sang tab Cài gốc để cài."
        }catch{status="Lỗi tải: \(error.localizedDescription)"}}
}

// MARK: Pairing / native install preparation
struct PairingView:View{
    @State private var showImporter=false
    @State private var status="Chưa nhập file RPPairing."
    @State private var tunnel="Chưa kiểm tra LocalDevVPN."
    var pairingURL:URL{FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].appendingPathComponent("RPPairing.plist")}
    var ipaFiles:[String]{(try? FileManager.default.contentsOfDirectory(atPath:FileManager.default.urls(for:.documentDirectory,in:.userDomainMask)[0].path))?.filter{$0.hasSuffix(".ipa")} ?? []}
    var body:some View{NavigationStack{Form{
        Section("File ghép nối"){Text(status).font(.footnote)
            Button("Nhập file RPPairing"){showImporter=true}}
        Section("Đường hầm LocalDevVPN"){Text(tunnel).font(.footnote)
            Button("Kiểm tra kết nối 10.7.0.1"){checkTunnel()}}
        Section("IPA đã tải"){if ipaFiles.isEmpty{Text("Chưa có IPA. Tải ở tab TestFlight.").font(.footnote)}
            ForEach(ipaFiles,id:\.self){f in HStack{Text(f).font(.caption);Spacer()
                Button("Cài gốc"){status="Chưa cài được: engine native install (idevice/Rust FFI) chưa gắn vào bản này. IPA và file ghép nối đã sẵn sàng trên máy."}}}}
        Section{Text("Bản thử nghiệm: danh sách/tải TestFlight và nhập ghép nối chạy thật. Bước cài gốc qua installation_proxy cần gắn thư viện idevice (MIT) dạng Rust FFI, chưa hoàn tất trong bản này.")
            .font(.footnote).foregroundStyle(.secondary)}
    }.navigationTitle("Cài gốc")
    .onAppear{if FileManager.default.fileExists(atPath:pairingURL.path){status="Đã có file RPPairing trên máy."}}
    .fileImporter(isPresented:$showImporter,allowedContentTypes:[.data]){res in
        if case .success(let url)=res{let ok=url.startAccessingSecurityScopedResource();defer{if ok{url.stopAccessingSecurityScopedResource()}}
            do{try? FileManager.default.removeItem(at:pairingURL);try FileManager.default.copyItem(at:url,to:pairingURL)
                status="Đã nhập file ghép nối."}catch{status="Lỗi nhập: \(error.localizedDescription)"}}}}}
    func checkTunnel(){tunnel="Đang kiểm tra…"
        let conn=NWConnection(host:"10.7.0.1",port:62078,using:.tcp)
        conn.stateUpdateHandler={s in DispatchQueue.main.async{switch s{
            case .ready:tunnel="Đường hầm LocalDevVPN đã thông (10.7.0.1:62078).";conn.cancel()
            case .failed(let e):tunnel="Chưa thông: \(e.localizedDescription). Mở LocalDevVPN bấm Connect."
            default:break}}}
        conn.start(queue:.global())
        DispatchQueue.global().asyncAfter(deadline:.now()+5){conn.cancel()
            DispatchQueue.main.async{if tunnel=="Đang kiểm tra…"{tunnel="Chưa thông. Mở LocalDevVPN bấm Connect rồi thử lại."}}}}
}
