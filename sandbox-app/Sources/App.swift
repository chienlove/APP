import SwiftUI
import WebKit

@main
struct IPAToolApp: App {
    var body: some Scene {
        WindowGroup { ContentView() }
    }
}

struct ContentView: View {
    var body: some View {
        TabView {
            WebScreen(title: "IPATool", url: "https://getipa.storeios.net")
                .tabItem { Label("IPATool", systemImage: "arrow.down.app.fill") }
            WebScreen(title: "Cài đặt IPA", url: "https://install.storeios.net")
                .tabItem { Label("Cài đặt", systemImage: "iphone") }
            AboutView()
                .tabItem { Label("Giới thiệu", systemImage: "info.circle.fill") }
        }
        .tint(.orange)
    }
}

struct WebScreen: View {
    let title: String
    let url: String
    @StateObject private var model = WebModel()
    var body: some View {
        NavigationStack {
            ZStack(alignment: .top) {
                WebView(url: url, model: model)
                if model.progress < 1 {
                    ProgressView(value: model.progress)
                        .tint(.orange)
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { model.goBack() } label: { Image(systemName: "chevron.left") }
                        .disabled(!model.canGoBack)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { model.reload() } label: { Image(systemName: "arrow.clockwise") }
                }
            }
        }
    }
}

final class WebModel: ObservableObject {
    @Published var progress: Double = 0
    @Published var canGoBack = false
    weak var webView: WKWebView?
    func reload() { webView?.reload() }
    func goBack() { webView?.goBack() }
}

struct WebView: UIViewRepresentable {
    let url: String
    let model: WebModel
    func makeCoordinator() -> Coordinator { Coordinator(model: model) }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = true
        model.webView = view
        if let u = URL(string: url) { view.load(URLRequest(url: u)) }
        return view
    }
    func updateUIView(_ view: WKWebView, context: Context) {}
    final class Coordinator: NSObject, WKNavigationDelegate {
        let model: WebModel
        private var observation: NSKeyValueObservation?
        init(model: WebModel) { self.model = model }
        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            observation = webView.observe(\.estimatedProgress) { [weak self] view, _ in
                DispatchQueue.main.async {
                    self?.model.progress = view.estimatedProgress
                    self?.model.canGoBack = view.canGoBack
                }
            }
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let u = navigationAction.request.url,
               let scheme = u.scheme, scheme != "http", scheme != "https", scheme != "about" {
                UIApplication.shared.open(u)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
        }
    }
}

struct AboutView: View {
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    Image(systemName: "arrow.down.app.fill")
                        .font(.system(size: 72))
                        .foregroundStyle(.orange)
                        .padding(.top, 40)
                    Text("IPATool").font(.largeTitle.bold())
                    Text("Tải file IPA gốc trực tiếp từ App Store, tải bản cũ, tải app đã gỡ và cài đặt trực tiếp ngay trên iPhone.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 14) {
                        Label("Tab IPATool: tìm kiếm, tải IPA và TestFlight", systemImage: "magnifyingglass")
                        Label("Tab Cài đặt: tạo link cài đặt IPA trực tiếp", systemImage: "link")
                        Label("Bản dùng thử bọc giao diện web sandbox", systemImage: "hammer")
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
                    .background(.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 16))
                    Text("StoreiOS · install.storeios.net")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding()
            }
            .navigationTitle("Giới thiệu")
        }
    }
}
