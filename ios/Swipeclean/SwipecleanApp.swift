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

@MainActor
final class PhotoStore: ObservableObject {
    @Published var auth: PHAuthorizationStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published var queue: [PHAsset] = []
    @Published var index = 0
    @Published var decisions: [String: Decision] = [:]
    @Published var history: [String] = []
    @Published var includeVideos = false
    @Published var order: SortOrder = .oldest
    @Published var lastResult: String?

    private let defaultsKey = "swc_decisions"
    let imageManager = PHCachingImageManager()

    init() {
        if let saved = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String] {
            decisions = saved.compactMapValues { Decision(rawValue: $0) }
        }
    }

    func requestAccess() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        auth = status
    }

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

    private func fetchAll() -> PHFetchResult<PHAsset> {
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        if !includeVideos {
            opts.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        }
        return PHAsset.fetchAssets(with: opts)
    }

    /// Counts photos per year/month (and how many are still unsorted).
    func scanMonths() {
        let cal = Calendar.current
        var m: [MonthKey: MonthInfo] = [:]
        let decided = decisions
        fetchAll().enumerateObjects { a, _, _ in
            guard let d = a.creationDate else { return }
            let c = cal.dateComponents([.year, .month], from: d)
            let k = MonthKey(year: c.year ?? 0, month: c.month ?? 1)
            m[k, default: MonthInfo()].total += 1
            if decided[a.localIdentifier] == nil { m[k, default: MonthInfo()].pending += 1 }
        }
        months = m
    }

    var years: [Int] { Array(Set(months.keys.map(\.year))).sorted(by: >) }

    /// Swipe queue for one month, only photos not decided yet.
    func loadMonth(_ k: MonthKey) {
        let cal = Calendar.current
        guard let start = cal.date(from: DateComponents(year: k.year, month: k.month, day: 1)),
              let end = cal.date(byAdding: .month, value: 1, to: start) else { return }
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: order != .newest)]
        var preds = [NSPredicate(format: "creationDate >= %@ AND creationDate < %@", start as NSDate, end as NSDate)]
        if !includeVideos { preds.append(NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)) }
        opts.predicate = NSCompoundPredicate(andPredicateWithSubpredicates: preds)
        var pending: [PHAsset] = []
        let decided = decisions
        PHAsset.fetchAssets(with: opts).enumerateObjects { a, _, _ in
            if decided[a.localIdentifier] == nil { pending.append(a) }
        }
        if order == .random { pending.shuffle() }
        currentMonth = k
        queue = pending
        index = 0
        history = []
    }

    /// Builds the swipe queue from the whole library, skipping photos already decided earlier.
    func loadLibrary() {
        currentMonth = nil
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: order != .newest)]
        if !includeVideos {
            opts.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        }
        let result = PHAsset.fetchAssets(with: opts)
        var pending: [PHAsset] = []
        var known = Set<String>()
        let decided = decisions
        result.enumerateObjects { asset, _, _ in
            known.insert(asset.localIdentifier)
            if decided[asset.localIdentifier] == nil { pending.append(asset) }
        }
        // forget decisions about photos that no longer exist
        decisions = decisions.filter { known.contains($0.key) }
        if order == .random { pending.shuffle() }
        queue = pending
        index = 0
        history = []
        save()
    }

    var current: PHAsset? { index < queue.count ? queue[index] : nil }
    var next: PHAsset? { index + 1 < queue.count ? queue[index + 1] : nil }
    var deleteCount: Int { decisions.values.filter { $0 == .delete }.count }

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

    func toggle(_ id: String) {
        decisions[id] = decisions[id] == .delete ? .keep : .delete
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

    /// Deletes for real. iOS shows its own "Delete N photos?" confirmation;
    /// deleted photos stay 30 days in Recently Deleted.
    func deleteMarked(_ assets: [PHAsset]) async {
        guard !assets.isEmpty else { return }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.deleteAssets(assets as NSArray)
            }
            for a in assets { decisions[a.localIdentifier] = nil }
            queue.removeAll { a in assets.contains { $0.localIdentifier == a.localIdentifier } }
            index = min(index, queue.count)
            lastResult = "\(assets.count) תמונות נמחקו ✨"
            save()
        } catch {
            lastResult = "המחיקה בוטלה או נכשלה"
        }
    }

    func resetAll() {
        decisions = [:]
        save()
        loadLibrary()
    }

    private func save() {
        UserDefaults.standard.set(decisions.mapValues(\.rawValue), forKey: defaultsKey)
    }
}
