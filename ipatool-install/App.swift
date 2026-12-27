import SwiftUI
import UniformTypeIdentifiers
import Compression
import Darwin

// MARK: - Loại IPA
enum IPAKind: String, Codable {
    case encryptedOriginal, decryptedUnsigned, decryptedSigned, encryptedResigned, unknown
    var label: String {
        switch self {
        case .encryptedOriginal: return "Mã hóa gốc App Store"
        case .decryptedUnsigned: return "Đã giải mã · chưa ký"
        case .decryptedSigned: return "Đã giải mã · đã ký chứng chỉ"
        case .encryptedResigned: return "Mã hóa · có dấu hiệu ký lại"
        case .unknown: return "Không xác định"
        }
    }
    var explain: String {
        switch self {
        case .encryptedOriginal: return "File gốc còn mã hóa FairPlay, gắn tài khoản Apple đã mua. Cài một chạm được, mở được khi đúng tài khoản đó."
        case .decryptedUnsigned: return "File đã giải mã sạch nhưng chưa ký chứng chỉ nên iOS không cài trực tiếp được. Hãy ký bằng SideStore hoặc chứng chỉ của bạn trước, rồi nhập lại bản đã ký."
        case .decryptedSigned: return "File đã giải mã và đã ký lại bằng chứng chỉ. Cài một chạm được nếu chứng chỉ còn hạn và máy đã tin cậy nhà phát triển."
        case .encryptedResigned: return "File còn mã hóa nhưng có provisioning profile, dấu hiệu đã ký lại hoặc không nhất quán. Cài có thể thất bại hoặc mở không được."
        case .unknown: return "Không đọc được cấu trúc mã hóa của file này."
        }
    }
    var canInstall: Bool { self == .encryptedOriginal || self == .decryptedSigned || self == .encryptedResigned }
    var color: Color {
        switch self {
        case .encryptedOriginal: return .green
        case .decryptedUnsigned: return .red
        case .decryptedSigned: return .blue
        case .encryptedResigned: return .orange
        case .unknown: return .gray
        }
    }
    var symbol: String {
        switch self {
        case .encryptedOriginal: return "lock.fill"
        case .decryptedUnsigned: return "lock.open.fill"
        case .decryptedSigned: return "checkmark.seal.fill"
        case .encryptedResigned: return "exclamationmark.triangle.fill"
        case .unknown: return "questionmark.circle.fill"
        }
    }
}

struct IPAItem: Identifiable, Codable {
    var id: String
    var fileName: String
    var name: String
    var version: String
    var bundleID: String
    var minOS: String
    var size: Int64
    var kind: IPAKind
    var iconFile: String?
    var addedAt: Date
}

// MARK: - Đọc ZIP tối thiểu (stored + deflate)
struct ZipEntry { var name: String; var method: UInt16; var compSize: Int; var size: Int; var offset: Int }

func zipEntries(_ data: Data) -> [ZipEntry] {
    // Đọc trực tiếp trên bộ đệm đã ánh xạ, không sao chép toàn bộ IPA vào mảng byte
    // (file lớn vài trăm MB sao chép kiểu cũ gây đứng hình/thiếu bộ nhớ trên máy yếu).
    return data.withUnsafeBytes { raw -> [ZipEntry] in
        let b = raw.bindMemory(to: UInt8.self)
        func u16(_ i: Int) -> Int { i + 1 < b.count ? Int(b[i]) | Int(b[i+1]) << 8 : 0 }
        func u32(_ i: Int) -> Int { i + 3 < b.count ? Int(b[i]) | Int(b[i+1]) << 8 | Int(b[i+2]) << 16 | Int(b[i+3]) << 24 : 0 }
        var eocd = -1
        if b.count >= 22 {
            for i in stride(from: b.count - 22, through: max(0, b.count - 22 - 65536), by: -1) {
                if u32(i) == 0x06054b50 { eocd = i; break }
            }
        }
        guard eocd >= 0 else { return [] }
        var pos = u32(eocd + 16)
        var out: [ZipEntry] = []
        while pos + 46 <= b.count, u32(pos) == 0x02014b50 {
            let method = UInt16(u16(pos + 10))
            let comp = u32(pos + 20), size = u32(pos + 24)
            let nameLen = u16(pos + 28), extraLen = u16(pos + 30), commentLen = u16(pos + 32)
            let local = u32(pos + 42)
            let nameEnd = min(b.count, pos + 46 + nameLen)
            let name = String(bytes: Array(b[(pos+46)..<nameEnd]), encoding: .utf8) ?? ""
            out.append(ZipEntry(name: name, method: method, compSize: comp, size: size, offset: local))
            pos += 46 + nameLen + extraLen + commentLen
        }
        return out
    }
}

func zipData(_ data: Data, _ e: ZipEntry) -> Data? {
    func u16(_ i: Int) -> Int {
        i + 1 < data.count ? Int(data[i]) | Int(data[i+1]) << 8 : 0
    }
    func u32(_ i: Int) -> Int {
        i + 3 < data.count ? Int(data[i]) | Int(data[i+1]) << 8 | Int(data[i+2]) << 16 | Int(data[i+3]) << 24 : 0
    }
    guard e.offset + 30 <= data.count, u32(e.offset) == 0x04034b50 else { return nil }
    let start = e.offset + 30 + u16(e.offset + 26) + u16(e.offset + 28)
    guard start + e.compSize <= data.count else { return nil }
    let comp = data.subdata(in: start..<(start + e.compSize))
    if e.method == 0 { return comp }
    guard e.method == 8, e.size > 0 else { return nil }
    var dst = Data(count: e.size)
    let n = dst.withUnsafeMutableBytes { dp -> Int in
        comp.withUnsafeBytes { sp -> Int in
            compression_decode_buffer(dp.bindMemory(to: UInt8.self).baseAddress!, e.size,
                                      sp.bindMemory(to: UInt8.self).baseAddress!, comp.count,
                                      nil, COMPRESSION_ZLIB)
        }
    }
    return n == e.size ? dst : nil
}

// MARK: - Mach-O cryptid
func machoCryptids(_ data: Data) -> [UInt32] {
    let b = [UInt8](data)
    func be32(_ i: Int) -> UInt32 { i + 3 < b.count ? UInt32(b[i]) << 24 | UInt32(b[i+1]) << 16 | UInt32(b[i+2]) << 8 | UInt32(b[i+3]) : 0 }
    var slices: [Range<Int>] = []
    if b.count >= 8, Array(b[0..<4]) == [0xCA, 0xFE, 0xBA, 0xBE] || Array(b[0..<4]) == [0xCA, 0xFE, 0xBA, 0xBF] {
        let is64 = b[3] == 0xBF
        let n = Int(be32(4)), step = is64 ? 32 : 20
        for i in 0..<n {
            let e = 8 + i * step
            guard e + 16 <= b.count else { break }
            let off = is64 ? Int(be32(e + 8)) << 32 | Int(be32(e + 12)) : Int(be32(e + 8))
            let size = is64 ? Int(be32(e + 16)) << 32 | Int(be32(e + 20)) : Int(be32(e + 12))
            if off >= 0, size > 0, off + size <= b.count { slices.append(off..<(off + size)) }
        }
    } else if !b.isEmpty { slices = [0..<b.count] }
    var out: [UInt32] = []
    for r in slices {
        let s = Array(b[r])
        guard s.count >= 28 else { continue }
        let magic = Array(s[0..<4])
        let little: Bool, hdr: Int
        if magic == [0xCF, 0xFA, 0xED, 0xFE] { little = true; hdr = 32 }
        else if magic == [0xCE, 0xFA, 0xED, 0xFE] { little = true; hdr = 28 }
        else if magic == [0xFE, 0xED, 0xFA, 0xCF] { little = false; hdr = 32 }
        else if magic == [0xFE, 0xED, 0xFA, 0xCE] { little = false; hdr = 28 }
        else { continue }
        func u32(_ i: Int) -> UInt32 {
            guard i + 3 < s.count else { return 0 }
            return little ? UInt32(s[i]) | UInt32(s[i+1]) << 8 | UInt32(s[i+2]) << 16 | UInt32(s[i+3]) << 24
                          : UInt32(s[i]) << 24 | UInt32(s[i+1]) << 16 | UInt32(s[i+2]) << 8 | UInt32(s[i+3])
        }
        let ncmds = Int(u32(16))
        var pos = hdr
        for _ in 0..<ncmds {
            guard pos + 8 <= s.count else { break }
            let cmd = u32(pos), size = Int(u32(pos + 4))
            if size < 8 { break }
            if cmd == 0x21 || cmd == 0x2C { out.append(u32(pos + 16)) }
            pos += size
        }
    }
    return out
}

struct IPAInfo {
    var name: String; var version: String; var bundleID: String; var minOS: String
    var kind: IPAKind; var icon: Data?
}

func inspectIPA(_ url: URL) -> (info: IPAInfo?, error: String?) {
    let data: Data
    do {
        data = try Data(contentsOf: url, options: .mappedIfSafe)
    } catch {
        return (nil, "không mở được file (\(error.localizedDescription))")
    }
    let entries = zipEntries(data)
    if entries.isEmpty {
        return (nil, "file không phải gói IPA/ZIP hợp lệ")
    }
    guard let infoEntry = entries.first(where: {
        let p = $0.name.split(separator: "/")
        return p.count == 3 && p[0] == "Payload" && p[1].hasSuffix(".app") && p[2] == "Info.plist"
    }) else {
        return (nil, "không thấy Payload/*.app/Info.plist, file không phải IPA ứng dụng")
    }
    guard let infoData = zipData(data, infoEntry),
          let plist = (try? PropertyListSerialization.propertyList(from: infoData, format: nil)) as? [String: Any]
    else {
        return (nil, "không đọc được Info.plist trong IPA")
    }
    let appDir = infoEntry.name.split(separator: "/")[1]
    let base = "Payload/\(appDir)/"
    var targets: [String] = []
    if let exe = plist["CFBundleExecutable"] as? String { targets.append(base + exe) }
    for e in entries where e.name.hasPrefix(base + "PlugIns/") && e.name.hasSuffix(".appex/Info.plist") {
        if let d = zipData(data, e),
           let p = (try? PropertyListSerialization.propertyList(from: d, format: nil)) as? [String: Any],
           let exe = p["CFBundleExecutable"] as? String {
            targets.append(String(e.name.dropLast("Info.plist".count)) + exe)
        }
    }
    var crypt: [UInt32] = []
    for t in targets {
        if let e = entries.first(where: { $0.name == t }), let d = zipData(data, e) {
            crypt += machoCryptids(d)
        }
    }
    let prov = entries.contains { $0.name == base + "embedded.mobileprovision" }
    let enc = crypt.contains { $0 != 0 }
    let dec = !crypt.isEmpty && crypt.allSatisfy { $0 == 0 }
    let kind: IPAKind
    if enc && prov { kind = .encryptedResigned }
    else if enc { kind = .encryptedOriginal }
    else if dec && prov { kind = .decryptedSigned }
    else if dec { kind = .decryptedUnsigned }
    else { kind = .unknown }
    var icon: Data? = nil
    let iconNames = entries.filter { $0.name.hasPrefix(base) && $0.name.lowercased().contains("appicon") && $0.name.hasSuffix(".png") }
        .sorted { $0.size > $1.size }
    if let first = iconNames.first { icon = zipData(data, first) }
    return (IPAInfo(
        name: (plist["CFBundleDisplayName"] as? String) ?? (plist["CFBundleName"] as? String) ?? String(appDir.dropLast(4)),
        version: (plist["CFBundleShortVersionString"] as? String) ?? "?",
        bundleID: (plist["CFBundleIdentifier"] as? String) ?? "?",
        minOS: (plist["MinimumOSVersion"] as? String) ?? "?",
        kind: kind, icon: icon), nil)
}

// MARK: - Máy chủ cục bộ + tệp kê khai
final class LocalInstallServer {
    static let shared = LocalInstallServer()
    private var fd: Int32 = -1
    private var path: String = ""
    private var token: String = ""
    private(set) var port: Int = 0
    private var bgTask: UIBackgroundTaskIdentifier = .invalid

    func start(fileURL: URL) -> String? {
        stop()
        path = fileURL.path
        token = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        var bound = false
        for p in 52301...52311 {
            addr.sin_port = in_port_t(p).bigEndian
            if withUnsafePointer(to: &addr, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }) == 0 { bound = true; break }
        }
        if !bound {
            addr.sin_port = 0
            bound = withUnsafePointer(to: &addr, { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }) == 0
        }
        guard bound, listen(fd, 8) == 0 else { stop(); return nil }
        var actual = sockaddr_in(); var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &actual) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { _ = getsockname(fd, $0, &len) } }
        port = Int(UInt16(bigEndian: actual.sin_port))
        let listenFD = fd
        DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = true
            self.bgTask = UIApplication.shared.beginBackgroundTask(withName: "IPAToolInstallServer") { self.stop() }
        }
        DispatchQueue.global(qos: .userInitiated).async {
            while self.fd == listenFD {
                var rf = fd_set(); fdZero(&rf); fdSet(listenFD, &rf)
                var tv = timeval(tv_sec: 1, tv_usec: 0)
                if select(listenFD + 1, &rf, nil, nil, &tv) <= 0 { continue }
                let c = accept(listenFD, nil, nil)
                if c < 0 { continue }
                DispatchQueue.global(qos: .userInitiated).async { self.handle(c) }
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1800) { [token] in
            if self.token == token { self.stop() }
        }
        return "http://127.0.0.1:\(port)/\(token).ipa"
    }

    func stop() {
        if fd >= 0 { shutdown(fd, SHUT_RDWR); close(fd); fd = -1 }
        DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = false
            if self.bgTask != .invalid { UIApplication.shared.endBackgroundTask(self.bgTask); self.bgTask = .invalid }
        }
    }

    private func sendAll(_ c: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw -> Bool in
            var sent = 0
            let base = raw.bindMemory(to: UInt8.self).baseAddress!
            while sent < data.count {
                let n = send(c, base + sent, data.count - sent, 0)
                if n <= 0 { return false }
                sent += n
            }
            return true
        }
    }

    private func handle(_ c: Int32) {
        var tv = timeval(tv_sec: 15, tv_usec: 0)
        setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        tv = timeval(tv_sec: 60, tv_usec: 0)
        setsockopt(c, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var req = Data(); var buf = [UInt8](repeating: 0, count: 4096)
        while req.count < 16384 {
            let n = recv(c, &buf, buf.count, 0)
            if n <= 0 { break }
            req.append(buf, count: n)
            if req.range(of: Data("\r\n\r\n".utf8)) != nil { break }
        }
        let head = String(data: req, encoding: .utf8) ?? ""
        let lines = head.components(separatedBy: "\r\n")
        let first = (lines.first ?? "").components(separatedBy: " ")
        let method = first.first ?? ""
        let reqPath = (first.count > 1 ? first[1] : "").components(separatedBy: "?").first ?? ""
        guard reqPath == "/\(token).ipa", method == "GET" || method == "HEAD",
              let fh = FileHandle(forReadingAtPath: path) else {
            _ = sendAll(c, Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8))
            close(c); return
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value ?? 0
        var start: Int64 = 0, end: Int64 = max(0, size - 1), ranged = false
        for line in lines where line.lowercased().hasPrefix("range:") {
            let v = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
            if v.hasPrefix("bytes=") {
                let parts = v.dropFirst(6).components(separatedBy: "-")
                if parts.count == 2 {
                    ranged = true
                    if !parts[0].isEmpty { start = Int64(parts[0]) ?? 0 }
                    if !parts[1].isEmpty {
                        if parts[0].isEmpty { start = max(0, size - (Int64(parts[1]) ?? 0)) }
                        else { end = min(Int64(parts[1]) ?? end, size - 1) }
                    }
                }
            }
        }
        guard size > 0, start < size, end >= start else {
            _ = sendAll(c, Data("HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(size)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8))
            close(c); fh.closeFile(); return
        }
        let length = end - start + 1
        var resp = "HTTP/1.1 \(ranged ? "206 Partial Content" : "200 OK")\r\nContent-Type: application/octet-stream\r\nContent-Length: \(length)\r\nAccept-Ranges: bytes\r\n"
        if ranged { resp += "Content-Range: bytes \(start)-\(end)/\(size)\r\n" }
        resp += "Connection: close\r\n\r\n"
        var ok = sendAll(c, Data(resp.utf8))
        if ok, method == "GET" {
            fh.seek(toFileOffset: UInt64(start))
            var remain = length
            while remain > 0 {
                let chunk = fh.readData(ofLength: Int(min(remain, 262144)))
                if chunk.isEmpty || !sendAll(c, chunk) { ok = false; break }
                remain -= Int64(chunk.count)
            }
        }
        fh.closeFile(); close(c)
        _ = ok
    }
}

func fdZero(_ set: inout fd_set) {
    withUnsafeMutableBytes(of: &set) { memset($0.baseAddress!, 0, $0.count) }
}
func fdSet(_ fd: Int32, _ set: inout fd_set) {
    let i = Int(fd) / 32, bit = Int32(1) << (fd % 32)
    withUnsafeMutablePointer(to: &set) { p in
        p.withMemoryRebound(to: Int32.self, capacity: 32) { $0[i] |= bit }
    }
}

// MARK: - Kho thư viện
@MainActor
final class Library: ObservableObject {
    @Published var items: [IPAItem] = []
    @Published var busy = ""
    @Published var message: String?
    @Published var tab = 0
    let dir: URL
    init() {
        dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("IPAs")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        load()
    }
    var metaURL: URL { dir.appendingPathComponent("library.json") }
    func load() {
        if let d = try? Data(contentsOf: metaURL),
           let v = try? JSONDecoder().decode([IPAItem].self, from: d) { items = v }
    }
    func save() {
        if let d = try? JSONEncoder().encode(items) { try? d.write(to: metaURL) }
    }
    func fileURL(_ item: IPAItem) -> URL { dir.appendingPathComponent(item.fileName) }
    func iconImage(_ item: IPAItem) -> UIImage? {
        guard let f = item.iconFile, let d = try? Data(contentsOf: dir.appendingPathComponent(f)) else { return nil }
        return UIImage(data: d)
    }
    func add(from src: URL) { add(fromMany: [src]) }
    func add(fromMany sources: [URL]) {
        guard !sources.isEmpty else {
            message = "Chưa chọn file IPA nào."
            return
        }
        busy = "Đang nhập \(sources.count) file IPA…"
        let dir = self.dir
        Task.detached(priority: .userInitiated) {
            var added: [String] = []
            var blocked: [String] = []
            var failed: [String] = []
            for (index, src) in sources.enumerated() {
                await MainActor.run {
                    self.busy = "Đang nhập IPA \(index + 1)/\(sources.count): \(src.lastPathComponent)"
                }
                let scoped = src.startAccessingSecurityScopedResource()
                defer { if scoped { src.stopAccessingSecurityScopedResource() } }
                guard src.pathExtension.lowercased() == "ipa" else {
                    failed.append("\(src.lastPathComponent): không phải file .ipa")
                    continue
                }
                let (info, inspectError) = inspectIPA(src)
                guard let info else {
                    failed.append("\(src.lastPathComponent): \(inspectError ?? "không đọc được cấu trúc IPA")")
                    continue
                }
                let id = UUID().uuidString
                let fileName = id + ".ipa"
                let dest = dir.appendingPathComponent(fileName)
                do {
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    if FileManager.default.fileExists(atPath: dest.path) {
                        try FileManager.default.removeItem(at: dest)
                    }
                    try FileManager.default.copyItem(at: src, to: dest)
                } catch {
                    failed.append("\(src.lastPathComponent): không sao chép được vào thư viện (\(error.localizedDescription))")
                    continue
                }
                var iconFile: String? = nil
                if let icon = info.icon {
                    iconFile = id + ".png"
                    try? icon.write(to: dir.appendingPathComponent(iconFile!))
                }
                let size = (try? FileManager.default.attributesOfItem(atPath: dest.path)[.size] as? NSNumber)?.int64Value ?? 0
                let item = IPAItem(id: id, fileName: fileName, name: info.name, version: info.version,
                                   bundleID: info.bundleID, minOS: info.minOS, size: size,
                                   kind: info.kind, iconFile: iconFile, addedAt: Date())
                await MainActor.run {
                    self.items.insert(item, at: 0); self.save()
                }
                if info.kind == .decryptedUnsigned { blocked.append(info.name) } else { added.append(info.name) }
                // Bản sao tạm do trình chọn file tạo ra: xóa sau khi đã chép vào thư viện
                if src.path.contains("/tmp/") || src.path.hasPrefix(FileManager.default.temporaryDirectory.path) {
                    try? FileManager.default.removeItem(at: src)
                }
            }
            await MainActor.run {
                self.busy = ""
                var lines: [String] = []
                if !added.isEmpty { lines.append("Đã thêm \(added.count) IPA vào thư viện: \(added.joined(separator: ", ")).") }
                if !blocked.isEmpty {
                    lines.append("Đã nhập nhưng bị chặn cài trực tiếp vì đã giải mã chưa ký (\(blocked.count)): \(blocked.joined(separator: ", ")). Hãy ký bằng SideStore hoặc chứng chỉ trước, rồi nhập lại bản đã ký.")
                }
                if !failed.isEmpty { lines.append("Không nhập được \(failed.count) file:\n" + failed.joined(separator: "\n")) }
                if lines.isEmpty { lines.append("Không nhập được file nào. Hãy thử chọn lại file .ipa.") }
                self.message = lines.joined(separator: "\n\n")
                if !added.isEmpty || !blocked.isEmpty { self.tab = 0 }
            }
        }
    }
    func download(from urlString: String) {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespaces)), url.scheme == "https" || url.scheme == "http" else {
            message = "Liên kết không hợp lệ. Hãy dán liên kết tải trực tiếp file .ipa."
            return
        }
        busy = "Đang tải IPA…"
        URLSession.shared.downloadTask(with: url) { tmp, _, err in
            DispatchQueue.main.async {
                if let err { self.busy = ""; self.message = "Tải thất bại: \(err.localizedDescription)"; return }
                guard let tmp else { self.busy = ""; return }
                let dest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".ipa")
                try? FileManager.default.moveItem(at: tmp, to: dest)
                self.add(from: dest)
            }
        }.resume()
    }
    func remove(_ item: IPAItem) {
        try? FileManager.default.removeItem(at: fileURL(item))
        if let f = item.iconFile { try? FileManager.default.removeItem(at: dir.appendingPathComponent(f)) }
        items.removeAll { $0.id == item.id }; save()
    }
    func install(_ item: IPAItem) {
        guard item.kind.canInstall else {
            message = "Không cài trực tiếp được file này.\n\n\(item.kind.explain)"
            return
        }
        busy = "Đang mở máy chủ cục bộ và tạo tệp kê khai…"
        guard let localURL = LocalInstallServer.shared.start(fileURL: fileURL(item)) else {
            busy = ""; message = "Không mở được máy chủ cục bộ trên máy này."
            return
        }
        let meta: [String: Any] = ["url": localURL, "bundleId": item.bundleID, "title": item.name, "version": item.version]
        func post(_ endpoint: String, _ done: @escaping ([String: Any]?) -> Void) {
            var r = URLRequest(url: URL(string: endpoint)!)
            r.httpMethod = "POST"; r.timeoutInterval = 30
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.setValue("IPAToolInstall/1.2", forHTTPHeaderField: "User-Agent")
            r.httpBody = try? JSONSerialization.data(withJSONObject: meta)
            URLSession.shared.dataTask(with: r) { data, resp, _ in
                let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
                let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
                DispatchQueue.main.async { done(code >= 200 && code < 300 ? json : nil) }
            }.resume()
        }
        func manifest(from json: [String: Any]?) -> String? {
            if let m = json?["manifestUrl"] as? String { return m }
            if let id = json?["id"] as? String { return "https://install.storeios.net/plist/\(id).plist" }
            return nil
        }
        post("https://install.storeios.net/api/local-manifest") { json in
            if let m = manifest(from: json) { self.openManifest(m); return }
            post("https://install.storeios.net/api/links") { json2 in
                if let m = manifest(from: json2) { self.openManifest(m) }
                else {
                    self.busy = ""
                    self.message = "Máy chủ cục bộ đã mở, nhưng install.storeios.net chưa tạo được tệp kê khai cho địa chỉ cục bộ. IPA chưa được tải lên máy chủ."
                }
            }
        }
    }
    func openManifest(_ manifest: String) {
        busy = ""
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=?")
        let enc = manifest.addingPercentEncoding(withAllowedCharacters: allowed) ?? manifest
        if let u = URL(string: "itms-services://?action=download-manifest&url=\(enc)") {
            UIApplication.shared.open(u)
            message = "Khi hộp hệ thống hiện, bấm Cài đặt. Giữ IPATool Install mở, không khóa màn hình cho tới khi tải xong."
        }
    }
}

// MARK: - Giao diện
struct LogoMark: View {
    var size: CGFloat = 44
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.24)
                .fill(LinearGradient(colors: [Color(red: 0.10, green: 0.45, blue: 1.0),
                                              Color(red: 0.45, green: 0.25, blue: 0.95)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: "arrow.down.to.line")
                .font(.system(size: size * 0.46, weight: .bold))
                .foregroundColor(.white)
        }
        .frame(width: size, height: size)
    }
}

func fmtSize(_ n: Int64) -> String {
    ByteCountFormatter.string(fromByteCount: n, countStyle: .file)
}

struct KindBadge: View {
    var kind: IPAKind
    var body: some View {
        Label(kind.label, systemImage: kind.symbol)
            .font(.caption2.weight(.semibold))
            .foregroundColor(kind.color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(kind.color.opacity(0.14))
            .clipShape(Capsule())
    }
}

// Chỉ cho chọn file .ipa. Khai báo com.apple.itunes.ipa trong Info.plist (đuôi .ipa)
// giúp file IPA thật trong Tệp chọn được; không thêm .data để không chọn nhầm loại file khác.
var ipaContentTypes: [UTType] {
    var types: [UTType] = []
    if let t = UTType("com.apple.itunes.ipa") { types.append(t) }
    if let t = UTType(filenameExtension: "ipa"), !types.contains(t) { types.append(t) }
    return types
}

// Trình chọn file chuẩn của iOS qua delegate, thay fileImporter của SwiftUI:
// bản 1.1 có hai fileImporter trong hai tab, bấm Mở xong kết quả có thể không
// được trả về nên app đứng im. asCopy=true để hệ thống chép file vào vùng tạm
// của app, tránh lỗi quyền security-scoped khi đọc/sao chép file lớn.
struct IPAPicker: UIViewControllerRepresentable {
    var onPick: ([URL]) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: ipaContentTypes, asCopy: true)
        picker.allowsMultipleSelection = true
        picker.shouldShowFileExtensions = true
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        var parent: IPAPicker
        init(_ parent: IPAPicker) { self.parent = parent }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            parent.onPick(urls)
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            parent.onCancel()
        }
    }
}

struct LibraryView: View {
    @EnvironmentObject var lib: Library
    @State private var picker = false
    var body: some View {
        NavigationView {
            Group {
                if lib.items.isEmpty {
                    VStack(spacing: 16) {
                        LogoMark(size: 76)
                        Text("Thư viện IPA trống").font(.title3.weight(.semibold))
                        Text("Nhập file IPA từ Tệp hoặc dán liên kết tải.\nApp tự nhận biết IPA mã hóa gốc, đã giải mã chưa ký hay đã ký chứng chỉ.")
                            .font(.subheadline).foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                        Button { picker = true } label: {
                            Label("Nhập IPA từ Tệp", systemImage: "folder.badge.plus")
                                .font(.headline).padding(.horizontal, 22).padding(.vertical, 12)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .padding(28)
                } else {
                    List {
                        ForEach(lib.items) { item in
                            NavigationLink(destination: DetailView(item: item)) {
                                HStack(spacing: 12) {
                                    if let img = lib.iconImage(item) {
                                        Image(uiImage: img).resizable().frame(width: 52, height: 52)
                                            .clipShape(RoundedRectangle(cornerRadius: 12))
                                    } else { LogoMark(size: 52) }
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(item.name).font(.headline).lineLimit(1)
                                        Text("v\(item.version) · \(fmtSize(item.size))")
                                            .font(.caption).foregroundColor(.secondary)
                                        KindBadge(kind: item.kind)
                                    }
                                }
                                .padding(.vertical, 4)
                            }
                        }
                        .onDelete { idx in idx.map { lib.items[$0] }.forEach(lib.remove) }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("Thư viện IPA")
            .toolbar {
                Button { picker = true } label: { Image(systemName: "plus") }
            }
            .sheet(isPresented: $picker) {
                IPAPicker(onPick: { urls in
                    picker = false
                    lib.add(fromMany: urls)
                }, onCancel: { picker = false })
            }
        }
        .navigationViewStyle(.stack)
    }
}

struct DetailView: View {
    @EnvironmentObject var lib: Library
    var item: IPAItem
    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if let img = lib.iconImage(item) {
                    Image(uiImage: img).resizable().frame(width: 104, height: 104)
                        .clipShape(RoundedRectangle(cornerRadius: 24))
                        .shadow(radius: 8, y: 4)
                } else { LogoMark(size: 104) }
                VStack(spacing: 6) {
                    Text(item.name).font(.title2.weight(.bold))
                    KindBadge(kind: item.kind)
                }
                Text(item.kind.explain)
                    .font(.subheadline).foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                VStack(spacing: 0) {
                    row("Phiên bản", item.version)
                    Divider()
                    row("Dung lượng", fmtSize(item.size))
                    Divider()
                    row("iOS tối thiểu", item.minOS)
                    Divider()
                    row("Bundle ID", item.bundleID)
                    Divider()
                    row("Loại IPA", item.kind.label)
                }
                if item.kind.canInstall {
                    Button { lib.install(item) } label: {
                        Label("Cài đặt một chạm", systemImage: "arrow.down.circle.fill")
                            .font(.headline).frame(maxWidth: .infinity).padding(.vertical, 14)
                    }
                    .buttonStyle(.borderedProminent)
                    Text("IPA được phục vụ nguyên trạng từ chính máy này, không tải lên máy chủ, không ký lại. Giữ app mở và không khóa màn hình trong lúc cài.")
                        .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
                } else {
                    Label("Không cài trực tiếp được", systemImage: "hand.raised.fill")
                        .font(.headline).foregroundColor(.red)
                        .frame(maxWidth: .infinity).padding(.vertical, 14)
                        .background(Color.red.opacity(0.12))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(24)
        }
        .navigationTitle(item.name)
        .navigationBarTitleDisplayMode(.inline)
    }
    func row(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).foregroundColor(.secondary)
            Spacer()
            Text(v).fontWeight(.medium).multilineTextAlignment(.trailing)
        }
        .font(.subheadline).padding(.vertical, 11)
    }
}

struct ImportView: View {
    @EnvironmentObject var lib: Library
    @State private var link = ""
    @State private var picker = false
    var body: some View {
        NavigationView {
            Form {
                Section("Từ ứng dụng Tệp") {
                    Button { picker = true } label: {
                        Label("Chọn file IPA…", systemImage: "folder.badge.plus")
                    }
                }
                Section("Từ liên kết tải trực tiếp") {
                    TextField("https://…/app.ipa", text: $link)
                        .keyboardType(.URL).autocapitalization(.none).disableAutocorrection(true)
                    Button {
                        lib.download(from: link); link = ""
                    } label: { Label("Tải và nhập vào thư viện", systemImage: "arrow.down.circle") }
                    .disabled(link.isEmpty)
                }
                Section {
                    Text("App đọc cấu trúc thật của file để phân loại: IPA mã hóa gốc App Store, đã giải mã chưa ký, đã giải mã đã ký chứng chỉ, hoặc mã hóa có dấu hiệu ký lại. File đã giải mã chưa ký sẽ bị chặn cài trực tiếp kèm hướng dẫn.")
                        .font(.footnote).foregroundColor(.secondary)
                }
            }
            .navigationTitle("Nhập IPA")
            .sheet(isPresented: $picker) {
                IPAPicker(onPick: { urls in
                    picker = false
                    lib.add(fromMany: urls)
                }, onCancel: { picker = false })
            }
        }
        .navigationViewStyle(.stack)
    }
}

struct SettingsView: View {
    @AppStorage("appearance") private var appearance = 0
    var body: some View {
        NavigationView {
            Form {
                Section {
                    HStack(spacing: 14) {
                        LogoMark(size: 56)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("IPATool Install").font(.headline)
                            Text("Cài IPA một chạm · phiên bản 1.2").font(.caption).foregroundColor(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("Tài khoản IPATool") {
                    Label("VIP dùng thử", systemImage: "crown.fill")
                    Text("Kết nối tài khoản IPATool và đặc quyền VIP sẽ mở ở bản tiếp theo. Bản này dùng để kiểm chứng cài một chạm và nhận biết loại IPA.")
                        .font(.footnote).foregroundColor(.secondary)
                }
                Section("Giao diện") {
                    Picker("Chế độ", selection: $appearance) {
                        Text("Theo máy").tag(0)
                        Text("Sáng").tag(1)
                        Text("Tối").tag(2)
                    }
                    .pickerStyle(.segmented)
                }
                Section("Về cài một chạm") {
                    Text("IPA mã hóa gốc và IPA đã ký chứng chỉ được cài nguyên trạng qua máy chủ cục bộ trong app và tệp kê khai install.storeios.net. File không được tải lên máy chủ và không bị ký lại. IPA cài qua đường này không có biên nhận App Store nên mua/khôi phục trong app có thể không hoạt động.")
                        .font(.footnote).foregroundColor(.secondary)
                }
            }
            .navigationTitle("Cài đặt")
        }
        .navigationViewStyle(.stack)
    }
}

@main
struct IPAToolInstallApp: App {
    @StateObject private var lib = Library()
    @AppStorage("appearance") private var appearance = 0
    var body: some Scene {
        WindowGroup {
            TabView(selection: $lib.tab) {
                LibraryView().tabItem { Label("Thư viện", systemImage: "square.stack.3d.up.fill") }.tag(0)
                ImportView().tabItem { Label("Nhập", systemImage: "plus.circle.fill") }.tag(1)
                SettingsView().tabItem { Label("Cài đặt", systemImage: "gearshape.fill") }.tag(2)
            }
            .environmentObject(lib)
            .preferredColorScheme(appearance == 1 ? .light : appearance == 2 ? .dark : nil)
            .overlay(alignment: .bottom) {
                if !lib.busy.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(lib.busy).font(.subheadline)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background(.ultraThinMaterial)
                    .clipShape(Capsule())
                    .padding(.bottom, 64)
                }
            }
            .alert("IPATool Install", isPresented: Binding(
                get: { lib.message != nil },
                set: { if !$0 { lib.message = nil } })) {
                Button("Đã hiểu", role: .cancel) { lib.message = nil }
            } message: {
                Text(lib.message ?? "")
            }
        }
    }
}
