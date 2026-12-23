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

/// Right swipe puts the photo in the chosen album, left swipe leaves it alone.
/// (Old "d" = marked for delete from version 1.1 is dropped on load.)
enum Decision: String { case keep = "k", album = "a" }

/// Reference-type box, so a value made inside performChanges can be read after it.
final class Box<T> { var value: T?; init() {} }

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

    // the album right swipes go into
    @Published var albumID: String? = UserDefaults.standard.string(forKey: "swc_album") {
        didSet { UserDefaults.standard.set(albumID, forKey: "swc_album") }
    }
    @Published var albumTitle = ""
    @Published var albumCount = 0
    @Published var error: String?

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
        refreshAlbum()
    }

    // MARK: Album

    var album: PHAssetCollection? {
        guard let id = albumID else { return nil }
        return PHAssetCollection.fetchAssetCollections(withLocalIdentifiers: [id], options: nil).firstObject
    }

    /// The user's own albums (ones a photo can be added to), newest first.
    struct AlbumRow: Identifiable {
        let album: PHAssetCollection
        let count: Int
        var id: String { album.localIdentifier }
    }

    func userAlbums() -> [AlbumRow] {
        var out: [AlbumRow] = []
        PHAssetCollection.fetchAssetCollections(with: .album, subtype: .albumRegular, options: nil).enumerateObjects { c, _, _ in
            guard c.canPerform(.addContent) else { return }
            out.append(AlbumRow(album: c, count: PHAsset.fetchAssets(in: c, options: nil).count))
        }
        return out.reversed()
    }

    func chooseAlbum(_ c: PHAssetCollection) {
        albumID = c.localIdentifier
        refreshAlbum()
    }

    func createAlbum(named name: String) async {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        let box = Box<String>()
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let r = PHAssetCollectionChangeRequest.creationRequestForAssetCollection(withTitle: title)
                box.value = r.placeholderForCreatedAssetCollection.localIdentifier
            }
            albumID = box.value
            refreshAlbum()
        } catch {
            self.error = "לא הצלחתי ליצור את האלבום"
        }
    }

    /// Name and size of the chosen album. If the user deleted it in Photos, forget it.
    func refreshAlbum() {
        guard auth == .authorized else { return }
        if let c = album {
            albumTitle = c.localizedTitle ?? ""
            albumCount = PHAsset.fetchAssets(in: c, options: nil).count
        } else {
            albumID = nil; albumTitle = ""; albumCount = 0
        }
    }

    /// Ids of the photos already in the chosen album: never shown again.
    nonisolated private static func albumMembers(_ c: PHAssetCollection?) -> Set<String> {
        guard let c else { return [] }
        var ids = Set<String>()
        PHAsset.fetchAssets(in: c, options: nil).enumerateObjects { a, _, _ in ids.insert(a.localIdentifier) }
        return ids
    }

    private func change(_ assets: [PHAsset], add: Bool) async -> Bool {
        guard let c = album, !assets.isEmpty else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let r = PHAssetCollectionChangeRequest(for: c)
                if add { r?.addAssets(assets as NSArray) } else { r?.removeAssets(assets as NSArray) }
            }
            albumCount = PHAsset.fetchAssets(in: c, options: nil).count
            return true
        } catch {
            self.error = add ? "לא הצלחתי להוסיף לאלבום" : "לא הצלחתי להוציא מהאלבום"
            return false
        }
    }

    /// Opens the Photos app (the user deletes the album's photos there).
    func openPhotos() {
        if let u = URL(string: "photos-redirect://") { UIApplication.shared.open(u) }
    }

    func requestAccess() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        auth = status
        refreshAlbum()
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
        let decided = decisions, vids = includeVideos, col = album
        let m = await Task.detached(priority: .userInitiated) { () -> [MonthKey: MonthInfo] in
            let cal = Calendar.current
            var m: [MonthKey: MonthInfo] = [:]
            let inAlbum = Self.albumMembers(col)
            PHAsset.fetchAssets(with: Self.baseOptions(ascending: true, videos: vids)).enumerateObjects { a, _, _ in
                guard let d = a.creationDate else { return }
                let c = cal.dateComponents([.year, .month], from: d)
                let k = MonthKey(year: c.year ?? 0, month: c.month ?? 1)
                m[k, default: MonthInfo()].total += 1
                if decided[a.localIdentifier] == nil && !inAlbum.contains(a.localIdentifier) { m[k, default: MonthInfo()].pending += 1 }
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
        refreshAlbum()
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
        let decided = decisions, shuffle = order == .random, col = album
        let list = await Task.detached(priority: .userInitiated) { () -> [PHAsset] in
            var pending: [PHAsset] = []
            let inAlbum = Self.albumMembers(col)
            fetch().enumerateObjects { a, _, _ in
                if decided[a.localIdentifier] == nil && !inAlbum.contains(a.localIdentifier) { pending.append(a) }
            }
            if shuffle { pending.shuffle() }
            return pending
        }.value
        setQueue(list)
        busy = nil
    }

    private func setQueue(_ list: [PHAsset]) {
        Self.imageManager.stopCachingImagesForAllAssets()
        addedNow = 0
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
        let decided = decisions, col = album
        let vids = await Task.detached(priority: .userInitiated) { () -> [PHAsset] in
            var out: [PHAsset] = []
            let inAlbum = Self.albumMembers(col)
            PHAsset.fetchAssets(with: .video, options: nil).enumerateObjects { a, _, _ in
                if decided[a.localIdentifier] == nil && !inAlbum.contains(a.localIdentifier) { out.append(a) }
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
        let decided = decisions, col = album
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
            let inAlbum = Self.albumMembers(col)
            let items = assets.filter { sigs[$0.localIdentifier] != nil && decided[$0.localIdentifier] == nil && !inAlbum.contains($0.localIdentifier) }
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

    /// Duplicates screen: best photo stays out, the ones the user left marked go into the album.
    func applyDuplicates(album ids: Set<String>) async {
        let all = dupGroups.flatMap { $0 }
        let picked = all.filter { ids.contains($0.localIdentifier) }
        guard await change(picked, add: true) else { return }
        for a in all { decisions[a.localIdentifier] = ids.contains(a.localIdentifier) ? .album : .keep }
        dupGroups = []
        lastResult = "\(picked.count) נוספו לאלבום \(albumTitle) ✨"
        save()
    }

    // MARK: Swiping

    var current: PHAsset? { index < queue.count ? queue[index] : nil }
    var next: PHAsset? { index + 1 < queue.count ? queue[index + 1] : nil }
    /// Right swipes in this session (shown on the swipe screen).
    @Published var addedNow = 0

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
        guard d == .album else { return }
        addedNow += 1
        // straight into the album; if that fails, the photo comes back as the current card
        Task {
            if await !change([a], add: true) {
                decisions[a.localIdentifier] = nil
                addedNow -= 1
                if let i = history.lastIndex(of: a.localIdentifier) { history.remove(at: i) }
                if let p = queue.firstIndex(where: { $0.localIdentifier == a.localIdentifier }), p < index {
                    queue.remove(at: p)
                    queue.insert(a, at: index - 1)
                    index -= 1
                }
                save()
            }
        }
    }

    func undo() {
        guard let last = history.popLast() else { return }
        let was = decisions[last]
        decisions[last] = nil
        index = max(0, index - 1)
        save()
        if was == .album, let a = queue.first(where: { $0.localIdentifier == last }) {
            addedNow = max(0, addedNow - 1)
            Task { _ = await change([a], add: false) }
        }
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

    func resetAll() {
        decisions = [:]
        dupGroups = []
        save()
    }

    func save() {
        UserDefaults.standard.set(decisions.mapValues(\.rawValue), forKey: defaultsKey)
    }
}
