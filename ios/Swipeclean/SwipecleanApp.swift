import SwiftUI
import Photos

@main
struct SwipecleanApp: App {
    @StateObject private var store = PhotoStore()
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .environment(\.layoutDirection, .rightToLeft)
                .preferredColorScheme(.dark)
                .tint(Theme.green)
        }
    }
}

enum Theme {
    static let bg = Color(red: 0.055, green: 0.059, blue: 0.071)
    static let panel = Color(red: 0.09, green: 0.098, blue: 0.118)
    static let panel2 = Color(red: 0.12, green: 0.133, blue: 0.157)
    static let muted = Color(red: 0.6, green: 0.63, blue: 0.68)
    static let green = Color(red: 0.118, green: 0.843, blue: 0.376)
    static let red = Color(red: 1.0, green: 0.30, blue: 0.37)
    static let amber = Color(red: 1.0, green: 0.71, blue: 0.28)
}

enum Decision: String { case keep = "k", delete = "d" }

enum SortOrder: String, CaseIterable, Identifiable {
    case oldest, newest, random
    var id: String { rawValue }
    var label: String {
        switch self {
        case .oldest: return "מהישן לחדש"
        case .newest: return "מהחדש לישן"
        case .random: return "אקראי"
        }
    }
}

/// What the swipe queue is made of.
enum Mode: String {
    case all, month, shots, bigVideos, dups
    var title: String {
        switch self {
        case .all: return "כל הגלריה"
        case .month: return "חודש"
        case .shots: return "📱 צילומי מסך"
        case .bigVideos: return "🎬 סרטונים כבדים"
        case .dups: return "👯 כפילויות"
        }
    }
}

/// Tiny fingerprint of a photo, used to find duplicates.
struct Sig: Codable {
    var h: UInt64    // dHash (9×8 gradient)
    var s: Float     // sharpness (Laplacian variance)
}

func formatBytes(_ b: Int64) -> String {
    let f = ByteCountFormatter()
    f.allowedUnits = [.useMB, .useGB]
    f.countStyle = .file
    return f.string(fromByteCount: b)
}

@MainActor
final class PhotoStore: ObservableObject {
    @Published var auth: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published var queue: [PHAsset] = []
    @Published var index = 0 { didSet { preheat() } }
    @Published var decisions: [String: Decision] = [:]
    @Published var history: [String] = []
    @Published var includeVideos = UserDefaults.standard.bool(forKey: "swc_vids") {
        didSet { UserDefaults.standard.set(includeVideos, forKey: "swc_vids") }
    }
    @Published var order: SortOrder = SortOrder(rawValue: UserDefaults.standard.string(forKey: "swc_order") ?? "") ?? .oldest {
        didSet { UserDefaults.standard.set(order.rawValue, forKey: "swc_order") }
    }
    @Published var videoSound = false
    @Published var lastResult: String?
    @Published var mode: Mode = .all

    // loading overlay
    @Published var busy: String?
    @Published var progress: Double = 0

    // lifetime totals (like the web app's home counter)
    @Published var totalPhotos = UserDefaults.standard.integer(forKey: "swc_total_photo")
    @Published var totalVideos = UserDefaults.standard.integer(forKey: "swc_total_video")
    @Published var totalBytes = Int64(UserDefaults.standard.double(forKey: "swc_total_bytes"))

    /// file sizes known so far (big videos mode, deletions)
    @Published var sizes: [String: Int64] = [:]
    /// duplicate groups, best photo first in each group
    @Published var dupGroups: [[PHAsset]] = []

    private let defaultsKey = "swc_decisions"
    static let imageManager = PHCachingImageManager()

    /// Same options for the cache and for the card, so preheated images are reused.
    static let cardOptions: PHImageRequestOptions = {
        let o = PHImageRequestOptions()
        o.deliveryMode = .opportunistic
        o.isNetworkAccessAllowed = true   // photos stored in iCloud
        o.resizeMode = .fast
        return o
    }()

    /// Pixel size used for swipe cards.
    static let cardTarget: CGSize = {
        let b = UIScreen.main.bounds, s = UIScreen.main.scale
        return CGSize(width: b.width * s, height: b.height * 0.72 * s)
    }()

    init() {
        if let saved = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String] {
            decisions = saved.compactMapValues { Decision(rawValue: $0) }
        }
        Self.imageManager.allowsCachingHighQualityImages = true
    }

    func requestAccess() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        auth = status
    }

    // MARK: Years & months

    struct MonthKey: Hashable, Comparable {
        let year: Int, month: Int
        static func < (a: MonthKey, b: MonthKey) -> Bool { (a.year, a.month) < (b.year, b.month) }
        var title: String {
            let names = ["ינואר","פברואר","מרץ","אפריל","מאי","יוני","יולי","אוגוסט","ספטמבר","אוקטובר","נובמבר","דצמבר"]
            return names[month - 1]
        }
    }
    struct MonthInfo { var total = 0; var pending = 0 }
    @Published var months: [MonthKey: MonthInfo] = [:]
    @Published var currentMonth: MonthKey?

    nonisolated private static func baseOptions(ascending: Bool, videos: Bool) -> PHFetchOptions {
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: ascending)]
        if !videos {
            opts.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        }
        return opts
    }

    /// Counts photos per year/month (and how many are still unsorted), off the main thread.
    func scanMonths() async {
        busy = "סופר תמונות…"; progress = 0
        let decided = decisions, vids = includeVideos
        let m = await Task.detached(priority: .userInitiated) { () -> [MonthKey: MonthInfo] in
            let cal = Calendar.current
            var m: [MonthKey: MonthInfo] = [:]
            PHAsset.fetchAssets(with: Self.baseOptions(ascending: true, videos: vids)).enumerateObjects { a, _, _ in
                guard let d = a.creationDate else { return }
                let c = cal.dateComponents([.year, .month], from: d)
                let k = MonthKey(year: c.year ?? 0, month: c.month ?? 1)
                m[k, default: MonthInfo()].total += 1
                if decided[a.localIdentifier] == nil { m[k, default: MonthInfo()].pending += 1 }
            }
            return m
        }.value
        months = m
        busy = nil
    }

    var years: [Int] { Array(Set(months.keys.map(\.year))).sorted(by: >) }

    /// Swipe queue for one month, only photos not decided yet.
    func loadMonth(_ k: MonthKey) async {
        let cal = Calendar.current
        guard let start = cal.date(from: DateComponents(year: k.year, month: k.month, day: 1)),
              let end = cal.date(byAdding: .month, value: 1, to: start) else { return }
        let opts = Self.baseOptions(ascending: order != .newest, videos: includeVideos)
        var preds = [NSPredicate(format: "creationDate >= %@ AND creationDate < %@", start as NSDate, end as NSDate)]
        if let p = opts.predicate { preds.append(p) }
        opts.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: preds)
        currentMonth = k
        mode = .month
        await fill { PHAsset.fetchAssets(with: opts) }
    }

    // MARK: Modes

    /// Builds the swipe queue for a mode. Everything heavy runs off the main thread.
    func start(_ m: Mode) async {
        mode = m
        currentMonth = nil
        pruneDecisions()
        switch m {
        case .all, .month:
            let opts = Self.baseOptions(ascending: order != .newest, videos: includeVideos)
            await fill { PHAsset.fetchAssets(with: opts) }
        case .shots:
            let asc = order != .newest
            await fill {
                let opts = PHFetchOptions()
                opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: asc)]
                if let album = PHAssetCollection.fetchAssetCollections(with: .smartAlbum, subtype: .smartAlbumScreenshots, options: nil).firstObject {
                    return PHAsset.fetchAssets(in: album, options: opts)
                }
                opts.predicate = NSPredicate(format: "(mediaSubtypes & %d) != 0", PHAssetMediaSubtype.photoScreenshot.rawValue)
                return PHAsset.fetchAssets(with: opts)
            }
        case .bigVideos:
            await loadBigVideos()
        case .dups:
            await findDuplicates()
        }
    }

    private func fill(_ fetch: @escaping () -> PHFetchResult<PHAsset>) async {
        busy = "טוען…"; progress = 0
        let decided = decisions, shuffle = order == .random
        let list = await Task.detached(priority: .userInitiated) { () -> [PHAsset] in
            var pending: [PHAsset] = []
            fetch().enumerateObjects { a, _, _ in
                if decided[a.localIdentifier] == nil { pending.append(a) }
            }
            if shuffle { pending.shuffle() }
            return pending
        }.value
        setQueue(list)
        busy = nil
    }

    private func setQueue(_ list: [PHAsset]) {
        Self.imageManager.stopCachingImagesForAllAssets()
        queue = list
        history = []
        index = 0
    }

    nonisolated static func fileSize(_ a: PHAsset) -> Int64 {
        let res = PHAssetResource.assetResources(for: a)
        let main = res.first { $0.type == .video || $0.type == .photo } ?? res.first
        guard let r = main else { return 0 }
        return (r.value(forKey: "fileSize") as? NSNumber)?.int64Value ?? 0
    }

    /// All unsorted videos, biggest file first.
    private func loadBigVideos() async {
        busy = "בודק גודל סרטונים…"; progress = 0
        let decided = decisions
        let vids = await Task.detached(priority: .userInitiated) { () -> [PHAsset] in
            var out: [PHAsset] = []
            PHAsset.fetchAssets(with: .video, options: nil).enumerateObjects { a, _, _ in
                if decided[a.localIdentifier] == nil { out.append(a) }
            }
            return out
        }.value
        var known = sizes
        let total = max(vids.count, 1)
        var done = 0
        for chunk in stride(from: 0, to: vids.count, by: 50) {
            let part = Array(vids[chunk..<min(chunk + 50, vids.count)])
            let got = await Task.detached(priority: .userInitiated) { () -> [(String, Int64)] in
                part.map { ($0.localIdentifier, Self.fileSize($0)) }
            }.value
            for (id, s) in got { known[id] = s }
            done += part.count
            progress = Double(done) / Double(total)
        }
        sizes = known
        setQueue(vids.sorted { (known[$0.localIdentifier] ?? 0) > (known[$1.localIdentifier] ?? 0) })
        busy = nil
    }

    // MARK: Duplicates

    private static var sigURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("sigs.json")
    }

    nonisolated static func signature(_ a: PHAsset) -> Sig? {
        let o = PHImageRequestOptions()
        o.isSynchronous = true
        o.deliveryMode = .fastFormat
        o.resizeMode = .fast
        o.isNetworkAccessAllowed = false
        var img: UIImage?
        PHImageManager.default().requestImage(for: a, targetSize: CGSize(width: 64, height: 64),
                                              contentMode: .aspectFill, options: o) { i, _ in img = i }
        guard let cg = img?.cgImage else { return nil }
        let w = 64
        var px = [UInt8](repeating: 0, count: w * w)
        let ok = px.withUnsafeMutableBytes { buf -> Bool in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: w, bitsPerComponent: 8,
                                      bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .medium
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: w))
            return true
        }
        guard ok else { return nil }
        // 9×8 block averages → dHash
        var g = [[Double]](repeating: [Double](repeating: 0, count: 9), count: 8)
        for r in 0..<8 {
            for c in 0..<9 {
                let x0 = c * w / 9, x1 = (c + 1) * w / 9
                var sum = 0, n = 0
                for y in (r * 8)..<(r * 8 + 8) { for x in x0..<x1 { sum += Int(px[y * w + x]); n += 1 } }
                g[r][c] = Double(sum) / Double(max(n, 1))
            }
        }
        var h: UInt64 = 0
        for r in 0..<8 { for c in 0..<8 { h <<= 1; if g[r][c] > g[r][c + 1] { h |= 1 } } }
        // sharpness: variance of the Laplacian
        var vals: [Double] = []
        vals.reserveCapacity((w - 2) * (w - 2))
        for y in 1..<(w - 1) {
            for x in 1..<(w - 1) {
                let i = y * w + x
                let l = 4 * Int(px[i]) - Int(px[i - 1]) - Int(px[i + 1]) - Int(px[i - w]) - Int(px[i + w])
                vals.append(Double(l))
            }
        }
        let mean = vals.reduce(0, +) / Double(vals.count)
        let v = vals.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(vals.count)
        return Sig(h: h, s: Float(v))
    }

    /// Groups look-alike photos: identical fingerprints anywhere in the gallery,
    /// and near-identical ones taken close together (bursts, retakes).
    private func findDuplicates() async {
        busy = "מחפש כפילויות…"; progress = 0
        let decided = decisions
        let assets = await Task.detached(priority: .userInitiated) { () -> [PHAsset] in
            var out: [PHAsset] = []
            PHAsset.fetchAssets(with: Self.baseOptions(ascending: true, videos: false)).enumerateObjects { a, _, _ in
                out.append(a)
            }
            return out
        }.value

        var cache: [String: Sig] = [:]
        if let d = try? Data(contentsOf: Self.sigURL), let c = try? JSONDecoder().decode([String: Sig].self, from: d) {
            cache = c
        }
        let total = max(assets.count, 1)
        var done = 0
        for chunk in stride(from: 0, to: assets.count, by: 200) {
            let part = Array(assets[chunk..<min(chunk + 200, assets.count)])
            let missing = part.filter { cache[$0.localIdentifier] == nil }
            if !missing.isEmpty {
                let got = await Task.detached(priority: .userInitiated) { () -> [(String, Sig)] in
                    missing.compactMap { a in Self.signature(a).map { (a.localIdentifier, $0) } }
                }.value
                for (id, s) in got { cache[id] = s }
            }
            done += part.count
            progress = Double(done) / Double(total)
        }
        let keep = Set(assets.map(\.localIdentifier))
        cache = cache.filter { keep.contains($0.key) }
        if let d = try? JSONEncoder().encode(cache) { try? d.write(to: Self.sigURL) }

        let sigs = cache
        let groups = await Task.detached(priority: .userInitiated) { () -> [[PHAsset]] in
            let items = assets.filter { sigs[$0.localIdentifier] != nil && decided[$0.localIdentifier] == nil }
            let n = items.count
            var parent = Array(0..<n)
            func find(_ i: Int) -> Int { var i = i; while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }; return i }
            func union(_ a: Int, _ b: Int) { let ra = find(a), rb = find(b); if ra != rb { parent[rb] = ra } }
            let hs = items.map { sigs[$0.localIdentifier]!.h }
            var exact: [UInt64: Int] = [:]
            for i in 0..<n {
                if let j = exact[hs[i]] { union(j, i) } else { exact[hs[i]] = i }
                let dateI = items[i].creationDate ?? .distantPast
                var j = i + 1
                while j < n && j <= i + 25 {
                    let dateJ = items[j].creationDate ?? .distantPast
                    if dateJ.timeIntervalSince(dateI) > 30 * 60 { break }
                    if (hs[i] ^ hs[j]).nonzeroBitCount <= 6 { union(i, j) }
                    j += 1
                }
            }
            var byRoot: [Int: [Int]] = [:]
            for i in 0..<n { byRoot[find(i), default: []].append(i) }
            func better(_ a: PHAsset, _ b: PHAsset) -> Bool {
                if a.isFavorite != b.isFavorite { return a.isFavorite }
                let pa = Double(a.pixelWidth * a.pixelHeight), pb = Double(b.pixelWidth * b.pixelHeight)
                if pa > pb * 1.1 || pb > pa * 1.1 { return pa > pb }
                return (sigs[a.localIdentifier]?.s ?? 0) > (sigs[b.localIdentifier]?.s ?? 0)
            }
            return byRoot.values
                .filter { $0.count > 1 }
                .map { $0.map { items[$0] }.sorted(by: better) }
                .sorted { ($0.first?.creationDate ?? .distantPast) > ($1.first?.creationDate ?? .distantPast) }
        }.value
        dupGroups = groups
        busy = nil
    }

    /// Duplicates screen: best photo kept, the ones the user left marked go to the delete list.
    func applyDuplicates(delete ids: Set<String>) {
        for g in dupGroups {
            for a in g { decisions[a.localIdentifier] = ids.contains(a.localIdentifier) ? .delete : .keep }
        }
        save()
    }

    // MARK: Swiping

    var current: PHAsset? { index < queue.count ? queue[index] : nil }
    var next: PHAsset? { index + 1 < queue.count ? queue[index + 1] : nil }
    var deleteCount: Int { decisions.values.filter { $0 == .delete }.count }

    /// Prepares the next few cards so they show instantly.
    private func preheat() {
        guard index < queue.count else { return }
        let ahead = Array(queue[index..<min(queue.count, index + 6)])
        Self.imageManager.startCachingImages(for: ahead, targetSize: Self.cardTarget,
                                             contentMode: .aspectFit, options: Self.cardOptions)
        if index >= 3 {
            let behind = Array(queue[max(0, index - 6)..<(index - 2)])
            Self.imageManager.stopCachingImages(for: behind, targetSize: Self.cardTarget,
                                                contentMode: .aspectFit, options: Self.cardOptions)
        }
    }

    func decide(_ d: Decision) {
        guard let a = current else { return }
        decisions[a.localIdentifier] = d
        history.append(a.localIdentifier)
        index += 1
        save()
    }

    func undo() {
        guard let last = history.popLast() else { return }
        decisions[last] = nil
        index = max(0, index - 1)
        save()
    }

    func markedAssets() -> [PHAsset] {
        let ids = decisions.filter { $0.value == .delete }.map(\.key)
        guard !ids.isEmpty else { return [] }
        let r = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        var out: [PHAsset] = []
        r.enumerateObjects { a, _, _ in out.append(a) }
        return out.sorted { ($0.creationDate ?? .distantPast) < ($1.creationDate ?? .distantPast) }
    }

    /// Forget decisions about photos that no longer exist.
    private func pruneDecisions() {
        guard !decisions.isEmpty else { return }
        let r = PHAsset.fetchAssets(withLocalIdentifiers: Array(decisions.keys), options: nil)
        var alive = Set<String>()
        r.enumerateObjects { a, _, _ in alive.insert(a.localIdentifier) }
        if alive.count != decisions.count {
            decisions = decisions.filter { alive.contains($0.key) }
            save()
        }
    }

    /// Deletes for real. iOS shows its own "Delete N items?" confirmation;
    /// deleted items stay 30 days in Recently Deleted.
    func deleteMarked(_ assets: [PHAsset]) async {
        guard !assets.isEmpty else { return }
        let known = sizes
        let bytes = await Task.detached(priority: .userInitiated) { () -> Int64 in
            assets.reduce(0) { $0 + (known[$1.localIdentifier] ?? Self.fileSize($1)) }
        }.value
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets as NSArray)
            }
            let v = assets.filter { $0.mediaType == .video }.count
            let p = assets.count - v
            totalPhotos += p; totalVideos += v; totalBytes += bytes
            UserDefaults.standard.set(totalPhotos, forKey: "swc_total_photo")
            UserDefaults.standard.set(totalVideos, forKey: "swc_total_video")
            UserDefaults.standard.set(Double(totalBytes), forKey: "swc_total_bytes")
            let gone = Set(assets.map(\.localIdentifier))
            for id in gone { decisions[id] = nil }
            queue.removeAll { gone.contains($0.localIdentifier) }
            dupGroups = dupGroups.map { $0.filter { !gone.contains($0.localIdentifier) } }.filter { $0.count > 1 }
            index = min(index, queue.count)
            var parts: [String] = []
            if p > 0 { parts.append("\(p) תמונות") }
            if v > 0 { parts.append("\(v) סרטונים") }
            lastResult = "נמחקו " + parts.joined(separator: " ו-") + (bytes > 0 ? " · פונו \(formatBytes(bytes))" : "") + " ✨"
            save()
        } catch {
            lastResult = "המחיקה בוטלה או נכשלה"
        }
    }

    func resetAll() {
        decisions = [:]
        dupGroups = []
        save()
    }

    func save() {
        UserDefaults.standard.set(decisions.mapValues(\.rawValue), forKey: defaultsKey)
    }
}
