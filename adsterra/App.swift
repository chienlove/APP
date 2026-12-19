import SwiftUI

struct Row: Identifiable {
    let id = UUID()
    var label: String
    var impressions: Double = 0
    var clicks: Double = 0
    var revenue: Double = 0
    var cpm: Double { impressions > 0 ? revenue / impressions * 1000 : 0 }
    var ctr: Double { impressions > 0 ? clicks / impressions * 100 : 0 }
}

@MainActor
final class Model: ObservableObject {
    @Published var today = Row(label: "Hôm nay")
    @Published var yesterday = Row(label: "Hôm qua")
    @Published var week = Row(label: "7 ngày")
    @Published var month = Row(label: "30 ngày")
    @Published var daily: [Row] = []
    @Published var placements: [Row] = []
    @Published var countries: [Row] = []
    @Published var error = ""
    @Published var loading = false
    @Published var updated = ""

    func num(_ v: Any?) -> Double {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s.replacingOccurrences(of: ",", with: "")) ?? 0 }
        return 0
    }

    func fetch(token: String, start: Date, end: Date, group: String) async throws -> [Row] {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.timeZone = TimeZone(identifier: "UTC")
        let url = URL(string: "https://api3.adsterratools.com/publisher/stats.json?start_date=\(f.string(from: start))&finish_date=\(f.string(from: end))&group_by=\(group)")!
        var req = URLRequest(url: url)
        req.setValue(token, forHTTPHeaderField: "X-API-Key")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200 else { throw NSError(domain: "api", code: code, userInfo: [NSLocalizedDescriptionKey: "Máy chủ trả lỗi \(code). Kiểm tra lại token."]) }
        let json = try JSONSerialization.jsonObject(with: data)
        var items: [[String: Any]] = []
        if let arr = json as? [[String: Any]] { items = arr }
        else if let dict = json as? [String: Any] {
            for key in ["data", "stats", "result", "items"] {
                if let arr = dict[key] as? [[String: Any]] { items = arr; break }
            }
            if items.isEmpty { items = [dict] }
        }
        return items.map { item in
            let rawLabel = item[group] ?? item["title"] ?? item["date"]
            let label = (rawLabel as? String) ?? (rawLabel as? NSNumber).map { $0.stringValue } ?? "—"
            var r = Row(label: label)
            r.impressions = num(item["impressions"] ?? item["impression"] ?? item["views"] ?? item["hits"])
            r.clicks = num(item["clicks"] ?? item["click"])
            r.revenue = num(item["revenue"] ?? item["income"] ?? item["earnings"])
            return r
        }
    }


    func placementNames(token: String) async throws -> [String: String] {
        let url = URL(string: "https://api3.adsterratools.com/publisher/placements.json")!
        var req = URLRequest(url: url)
        req.setValue(token, forHTTPHeaderField: "X-API-Key")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, _) = try await URLSession.shared.data(for: req)
        let json = try JSONSerialization.jsonObject(with: data)
        var items: [[String: Any]] = []
        if let arr = json as? [[String: Any]] { items = arr }
        else if let dict = json as? [String: Any], let arr = dict["data"] as? [[String: Any]] { items = arr }
        var map: [String: String] = [:]
        for item in items {
            let id = (item["id"] as? NSNumber)?.stringValue ?? (item["id"] as? String)
            let title = item["title"] as? String
            if let id, let title { map[id] = title }
        }
        return map
    }

    func sum(_ rows: [Row], _ label: String) -> Row {
        var r = Row(label: label)
        for x in rows { r.impressions += x.impressions; r.clicks += x.clicks; r.revenue += x.revenue }
        return r
    }

    func load(token: String) async {
        guard !token.isEmpty else { error = "Chưa nhập token API."; return }
        loading = true
        error = ""
        let cal = Calendar(identifier: .gregorian)
        let now = Date()
        do {
            let d30 = try await fetch(token: token, start: cal.date(byAdding: .day, value: -29, to: now)!, end: now, group: "date")
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = TimeZone(identifier: "UTC")
            let todayStr = f.string(from: now)
            let yStr = f.string(from: cal.date(byAdding: .day, value: -1, to: now)!)
            today = sum(d30.filter { $0.label == todayStr }, "Hôm nay")
            yesterday = sum(d30.filter { $0.label == yStr }, "Hôm qua")
            let last7 = Set((0..<7).map { f.string(from: cal.date(byAdding: .day, value: -$0, to: now)!) })
            week = sum(d30.filter { last7.contains($0.label) }, "7 ngày")
            month = sum(d30, "30 ngày")
            daily = d30.filter { last7.contains($0.label) }.sorted { $0.label < $1.label }
            var pls = try await fetch(token: token, start: cal.date(byAdding: .day, value: -6, to: now)!, end: now, group: "placement")
            if let names = try? await placementNames(token: token) {
                for i in pls.indices { if let n = names[pls[i].label] { pls[i].label = n } }
            }
            placements = pls.sorted { $0.revenue > $1.revenue }
            countries = try await fetch(token: token, start: cal.date(byAdding: .day, value: -6, to: now)!, end: now, group: "country").sorted { $0.revenue > $1.revenue }
            let tf = DateFormatter(); tf.dateFormat = "HH:mm dd/MM"
            updated = tf.string(from: now)
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}


let brand = Color(red: 0.05, green: 0.55, blue: 0.45)
let brand2 = Color(red: 0.02, green: 0.30, blue: 0.55)

func money(_ v: Double) -> String { String(format: "$%.2f", v) }
func compact(_ v: Double) -> String {
    if v >= 1_000_000 { return String(format: "%.1fM", v/1_000_000) }
    if v >= 1_000 { return String(format: "%.1fK", v/1_000) }
    return "\(Int(v))"
}

struct StatCard: View {
    let row: Row
    let icon: String
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon).foregroundColor(brand)
                Text(row.label).font(.caption).foregroundColor(.secondary)
            }
            Text(money(row.revenue)).font(.system(size: 24, weight: .bold, design: .rounded))
            Text("\(compact(row.impressions)) hiển thị · \(compact(row.clicks)) nhấp")
                .font(.caption2).foregroundColor(.secondary)
            Text(String(format: "CPM $%.2f · CTR %.2f%%", row.cpm, row.ctr))
                .font(.caption2).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.secondarySystemBackground))
        .cornerRadius(18)
    }
}

struct Chart7: View {
    let rows: [Row]
    var body: some View {
        let maxV = max(rows.map(\.revenue).max() ?? 1, 0.01)
        VStack(alignment: .leading, spacing: 12) {
            Text("Doanh thu 7 ngày").font(.headline)
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(rows) { r in
                    VStack(spacing: 6) {
                        Text(money(r.revenue)).font(.system(size: 9)).foregroundColor(.secondary)
                            .lineLimit(1).minimumScaleFactor(0.7)
                        RoundedRectangle(cornerRadius: 6)
                            .fill(LinearGradient(colors: [brand, brand2], startPoint: .top, endPoint: .bottom))
                            .frame(height: max(6, 110 * r.revenue / maxV))
                        Text(String(r.label.suffix(5))).font(.system(size: 9)).foregroundColor(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 160, alignment: .bottom)
        }
        .padding(16)
        .background(Color(.secondarySystemBackground))
        .cornerRadius(18)
    }
}

struct ListSection: View {
    let title: String
    let rows: [Row]
    let limit: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.headline).padding(.bottom, 10)
            ForEach(Array(rows.prefix(limit).enumerated()), id: \.element.id) { i, r in
                HStack(spacing: 10) {
                    Text("\(i+1)")
                        .font(.caption).bold().foregroundColor(.white)
                        .frame(width: 24, height: 24)
                        .background(i == 0 ? brand : Color.gray.opacity(0.5))
                        .clipShape(Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.label).font(.subheadline).lineLimit(1)
                        Text("\(compact(r.impressions)) hiển thị · CPM \(money(r.cpm))")
                            .font(.caption2).foregroundColor(.secondary)
                    }
                    Spacer()
                    Text(money(r.revenue)).font(.subheadline).bold()
                }
                .padding(.vertical, 8)
                if i < min(rows.count, limit) - 1 { Divider() }
            }
        }
        .padding(16)
        .background(Color(.secondarySystemBackground))
        .cornerRadius(18)
    }
}

struct ContentView: View {
    @AppStorage("adsterraToken") var token = ""
    @StateObject var model = Model()
    @State var showSettings = false

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Image(systemName: "chart.line.uptrend.xyaxis").foregroundColor(.white.opacity(0.85))
                            Text("Doanh thu hôm nay").font(.subheadline).foregroundColor(.white.opacity(0.85))
                            Spacer()
                            if model.loading { ProgressView().tint(.white) }
                        }
                        Text(money(model.today.revenue))
                            .font(.system(size: 44, weight: .bold, design: .rounded)).foregroundColor(.white)
                        HStack(spacing: 16) {
                            Label("\(compact(model.today.impressions)) hiển thị", systemImage: "eye")
                            Label("\(compact(model.today.clicks)) nhấp", systemImage: "cursorarrow.click")
                            Label(String(format: "CPM $%.2f", model.today.cpm), systemImage: "dollarsign.circle")
                        }
                        .font(.caption).foregroundColor(.white.opacity(0.9))
                        if !model.updated.isEmpty {
                            Text("Cập nhật \(model.updated)").font(.caption2).foregroundColor(.white.opacity(0.7))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
                    .background(LinearGradient(colors: [brand, brand2], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .cornerRadius(24)
                    .shadow(color: brand.opacity(0.35), radius: 14, y: 6)

                    if !model.error.isEmpty {
                        Label(model.error, systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote).foregroundColor(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .background(Color.red.opacity(0.1))
                            .cornerRadius(14)
                    }

                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        StatCard(row: model.yesterday, icon: "calendar.badge.clock")
                        StatCard(row: model.week, icon: "calendar")
                        StatCard(row: model.month, icon: "calendar.badge.plus")
                        StatCard(row: model.today, icon: "sun.max")
                    }

                    if !model.daily.isEmpty { Chart7(rows: model.daily) }
                    if !model.placements.isEmpty {
                        ListSection(title: "Theo vị trí quảng cáo · 7 ngày", rows: model.placements, limit: 10)
                    }
                    if !model.countries.isEmpty {
                        ListSection(title: "Theo quốc gia · 7 ngày", rows: model.countries, limit: 15)
                    }
                }
                .padding()
            }
            .navigationTitle("Adsterra")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { showSettings = true } label: { Image(systemName: "gearshape") }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button { Task { await model.load(token: token) } } label: { Image(systemName: "arrow.clockwise") }
                }
            }
            .refreshable { await model.load(token: token) }
            .task { if token.isEmpty { showSettings = true } else { await model.load(token: token) } }
            .sheet(isPresented: $showSettings) {
                NavigationView {
                    Form {
                        Section(header: Text("Token API Adsterra"),
                                footer: Text("Lấy token trong Adsterra: Settings, mục API, Generate new token. Token chỉ lưu trên máy này, không gửi đi đâu ngoài máy chủ Adsterra.")) {
                            TextField("Dán token vào đây", text: $token)
                                .autocapitalization(.none)
                                .disableAutocorrection(true)
                        }
                        Button("Lưu và tải doanh thu") {
                            showSettings = false
                            Task { await model.load(token: token) }
                        }
                    }
                    .navigationTitle("Cài đặt")
                }
            }
        }
    }
}

@main
struct AdsterraApp: App {
    var body: some Scene { WindowGroup { ContentView() } }
}
