import SwiftUI
import Photos
import PhotosUI

struct ZoomItem: Identifiable {
    let asset: PHAsset
    var id: String { asset.localIdentifier }
}

// MARK: - Home

struct HomeView: View {
    @EnvironmentObject var store: PhotoStore
    let go: (RootView.Screen) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Header()
                    Spacer()
                    if store.deleteCount > 0 {
                        Button { go(.review) } label: {
                            Label("\(store.deleteCount)", systemImage: "trash.fill")
                                .font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                                .padding(.horizontal, 12).padding(.vertical, 7)
                                .background(Theme.red).clipShape(Capsule())
                        }
                    }
                }

                StorageCard()

                if let msg = store.lastResult {
                    Label(msg, systemImage: "sparkles").foregroundStyle(Theme.green).font(.subheadline.weight(.semibold))
                }

                if store.last != nil { resumeCard }

                if !store.onThisDay.isEmpty { onThisDayCard }

                if !recentMonths.isEmpty {
                    sectionTitle("חודשים", action: "הכל") { Task { await store.scanMonths(); go(.months) } }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(recentMonths, id: \.self) { k in
                                Button { Task { await store.loadMonth(k); go(.swipe) } } label: {
                                    MonthTile(key: k, info: store.months[k] ?? .init(), cover: store.monthCovers[k], showYear: true)
                                        .frame(width: 118)
                                }
                            }
                        }
                    }
                }

                sectionTitle("כלים")
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    tool(.all) { run(.all) }
                    tool(.yesterday) { run(.yesterday) }
                    tool(.recent) { run(.recent) }
                    tool(.favorites) { run(.favorites) }
                    tool(.live) { run(.live) }
                    tool(.shots) { run(.shots) }
                    tool(.bigVideos) { run(.bigVideos) }
                    tool(.dups) { run(.dups, then: .dups) }
                    tool(.album, title: "אלבומים") { go(.albums) }
                    tool(.month, title: "שנים וחודשים") { Task { await store.scanMonths(); go(.months) } }
                }

                if store.totalPhotos + store.totalVideos > 0 {
                    sectionTitle("עד עכשיו")
                    HStack(spacing: 10) {
                        stat("\(store.totalPhotos)", "תמונות נמחקו")
                        stat("\(store.totalVideos)", "סרטונים נמחקו")
                        if store.totalBytes > 0 { stat(formatBytes(store.totalBytes), "פונו") }
                    }
                }

                VStack(alignment: .leading, spacing: 14) {
                    Toggle("לכלול גם סרטונים", isOn: $store.includeVideos)
                    Picker("סדר", selection: $store.order) {
                        ForEach(SortOrder.allCases) { Text($0.label).tag($0) }
                    }.pickerStyle(.segmented)
                }
                .padding(18).background(Theme.panel).clipShape(RoundedRectangle(cornerRadius: 20))

                Button("אפס החלקות") { store.resetAll() }
                    .font(.footnote).foregroundStyle(Theme.muted).frame(maxWidth: .infinity)
            }
            .padding(20)
        }
        .task {
            store.refreshStorage()
            if !store.scanned { await store.scanMonths(silent: true) }
            await store.computeMarkedBytes()
        }
        .onChange(of: store.includeVideos) { _, _ in Task { await store.scanMonths(silent: true) } }
    }

    /// Latest months that still have something to sort.
    private var recentMonths: [PhotoStore.MonthKey] {
        Array(store.months.filter { $0.value.pending > 0 }.map(\.key).sorted(by: >).prefix(12))
    }

    private var resumeCard: some View {
        Button {
            store.lastResult = nil
            Task {
                if let m = await store.resume() { go(m == .dups ? .dups : .swipe) }
            }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "play.fill").font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Color(red: 0.02, green: 0.13, blue: 0.06))
                    .frame(width: 48, height: 48).background(Theme.green).clipShape(Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text("להמשיך מאיפה שעצרת").font(.caption).foregroundStyle(Theme.muted)
                    Text(store.lastTitle).font(.title3.bold()).foregroundStyle(.white)
                    if let p = store.lastPending {
                        Text(p == 0 ? "הכל מוין" : "נשארו \(p)").font(.caption).foregroundStyle(Theme.muted)
                    }
                }
                Spacer()
                Image(systemName: "chevron.left").foregroundStyle(Theme.muted)
            }
            .padding(16).background(Theme.panel).clipShape(RoundedRectangle(cornerRadius: 22))
        }
    }

    private var onThisDayCard: some View {
        Button { run(.onThisDay) } label: {
            ZStack(alignment: .bottomLeading) {
                HStack(spacing: 3) {
                    ForEach(Array(store.onThisDay.prefix(3)), id: \.localIdentifier) { a in
                        AssetImage(asset: a, fill: true)
                    }
                }
                .frame(height: 170)
                LinearGradient(colors: [.clear, .black.opacity(0.8)], startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 2) {
                    Label("ביום הזה", systemImage: "sparkles").font(.caption.weight(.bold)).foregroundStyle(Theme.amber)
                    Text(todayTitle).font(.title2.bold()).foregroundStyle(.white)
                    Text("\(store.onThisDay.count) מהשנים הקודמות").font(.caption).foregroundStyle(.white.opacity(0.8))
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 170)
            .clipShape(RoundedRectangle(cornerRadius: 22))
        }
    }

    private var todayTitle: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "he_IL")
        f.setLocalizedDateFormatFromTemplate("d MMMM")
        return f.string(from: Date())
    }

    private func run(_ m: Mode, then s: RootView.Screen = .swipe) {
        store.lastResult = nil
        Task { await store.start(m); go(s) }
    }

    private func sectionTitle(_ t: String, action: String? = nil, _ tap: (() -> Void)? = nil) -> some View {
        HStack {
            Text(t).font(.system(size: 20, weight: .heavy))
            Spacer()
            if let action, let tap { Button(action, action: tap).font(.subheadline.weight(.semibold)) }
        }
        .padding(.top, 4)
    }

    private func tool(_ m: Mode, title: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: m.icon).font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.green).frame(width: 34, height: 34)
                    .background(Theme.green.opacity(0.14)).clipShape(RoundedRectangle(cornerRadius: 10))
                Text(title ?? m.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 0)
            }
            .padding(12).background(Theme.panel).clipShape(RoundedRectangle(cornerRadius: 16))
        }
    }

    private func stat(_ n: String, _ l: String) -> some View {
        VStack(spacing: 2) {
            Text(n).font(.system(size: 19, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
            Text(l).font(.caption).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity).padding(12)
        .background(Theme.panel).clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

// MARK: - Storage

struct StorageCard: View {
    @EnvironmentObject var store: PhotoStore

    var body: some View {
        let total = max(store.storageTotal, 1)
        let used = max(0, store.storageTotal - store.storageFree)
        let usedPart = min(1, Double(used) / Double(total))
        let markPart = min(usedPart, Double(store.markedBytes) / Double(total))
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("אחסון").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                Spacer()
                Text("פנוי \(formatBytes(store.storageFree))").font(.caption).foregroundStyle(Theme.muted)
            }
            Text("\(gb(used)) מתוך \(gb(store.storageTotal)) בשימוש")
                .font(.system(size: 20, weight: .bold))
            GeometryReader { g in
                let w = g.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.panel2)
                    Capsule().fill(LinearGradient(colors: [Theme.green, Theme.amber], startPoint: .leading, endPoint: .trailing))
                        .frame(width: w * usedPart)
                    if markPart > 0 {
                        Rectangle().fill(Theme.red)
                            .frame(width: max(4, w * markPart))
                            .offset(x: w * (usedPart - markPart))
                    }
                }
                .clipShape(Capsule())
            }
            .frame(height: 14)
            .environment(\.layoutDirection, .leftToRight)
            if store.markedBytes > 0 {
                Label("המחיקה תפנה בערך \(formatBytes(store.markedBytes))", systemImage: "trash")
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.red)
            }
        }
        .padding(16).background(Theme.panel).clipShape(RoundedRectangle(cornerRadius: 22))
    }

    private func gb(_ b: Int64) -> String {
        let f = ByteCountFormatter()
        f.allowedUnits = [.useGB]
        f.countStyle = .decimal
        return f.string(fromByteCount: b)
    }
}

// MARK: - Month tile

struct MonthTile: View {
    let key: PhotoStore.MonthKey
    let info: PhotoStore.MonthInfo
    let cover: PHAsset?
    var showYear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Theme.panel2
                if let cover { AssetImage(asset: cover, fill: true) }
            }
            .frame(height: 92)
            .clipped()
            .overlay(alignment: .topLeading) {
                if info.pending == 0 {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 22, height: 22).background(Theme.green).clipShape(Circle()).padding(6)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(showYear ? "\(key.title) \(String(key.year))" : key.title)
                    .font(.system(size: 14, weight: .bold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                Text(info.pending == 0 ? "הכל מוין" : "\(info.pending) לא מוינו")
                    .font(.caption2).foregroundStyle(info.pending == 0 ? Theme.green : Theme.muted)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.panel2)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .opacity(info.pending == 0 ? 0.6 : 1)
    }
}

// MARK: - Round summary

struct DoneView: View {
    @EnvironmentObject var store: PhotoStore
    let go: (RootView.Screen) -> Void

    var body: some View {
        let s = store.session
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "checkmark.seal.fill").font(.system(size: 64)).foregroundStyle(Theme.green)
            Text(store.current == nil ? "סיימת את \(store.modeTitle)" : "הפסקה קטנה")
                .font(.system(size: 26, weight: .heavy)).multilineTextAlignment(.center)
            if let msg = store.lastResult {
                Text(msg).foregroundStyle(Theme.green).font(.subheadline.weight(.semibold))
            }
            HStack(spacing: 10) {
                stat("\(s.keep)", "נשארו", Theme.green)
                stat("\(s.del)", "למחיקה", Theme.red)
                stat("\(s.skip)", "דילגת", Theme.amber)
            }
            if store.markedBytes > 0 {
                Text("אם תמחק עכשיו יתפנו בערך \(formatBytes(store.markedBytes))")
                    .font(.subheadline).foregroundStyle(Theme.muted)
            }
            Spacer()
            if store.deleteCount > 0 {
                BigButton(title: "לעבור ולמחוק \(store.deleteCount)", color: Theme.red, fg: .white) { go(.review) }
            }
            if store.current != nil {
                GhostButton(title: "להמשיך להחליק") { go(.swipe) }
            } else if let n = store.nextMonth {
                BigButton(title: "לחודש הבא: \(n.title) \(String(n.year))") {
                    Task { await store.loadMonth(n); go(.swipe) }
                }
            }
            GhostButton(title: "מסך הבית") { go(.start) }
        }
        .padding(22)
        .task {
            await store.computeMarkedBytes()
            if store.currentMonth != nil { await store.scanMonths(silent: true) }
        }
    }

    private func stat(_ n: String, _ l: String, _ c: Color) -> some View {
        VStack(spacing: 2) {
            Text(n).font(.system(size: 24, weight: .bold)).foregroundStyle(c)
            Text(l).font(.caption).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity).padding(14)
        .background(Theme.panel).clipShape(RoundedRectangle(cornerRadius: 16))
    }
}

// MARK: - Albums

struct AlbumsView: View {
    @EnvironmentObject var store: PhotoStore
    let go: (RootView.Screen) -> Void
    @State private var albums: [AlbumInfo]?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button { go(.start) } label: { Label("בית", systemImage: "chevron.right") }
                Spacer()
            }
            Text("אלבומים").font(.system(size: 28, weight: .heavy))
            if let albums {
                if albums.isEmpty {
                    Spacer()
                    Text("אין אלבומים").foregroundStyle(Theme.muted).frame(maxWidth: .infinity)
                    Spacer()
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 12) {
                            ForEach(albums) { al in
                                Button {
                                    Task { await store.startAlbum(id: al.id, title: al.title); go(.swipe) }
                                } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        ZStack {
                                            Theme.panel2
                                            if let c = al.cover { AssetImage(asset: c, fill: true) }
                                        }
                                        .aspectRatio(1, contentMode: .fit)
                                        .clipShape(RoundedRectangle(cornerRadius: 16))
                                        Text(al.title).font(.subheadline.bold()).foregroundStyle(.white).lineLimit(1)
                                        Text("\(al.count)").font(.caption).foregroundStyle(Theme.muted)
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
                Spacer()
                ProgressView().frame(maxWidth: .infinity)
                Spacer()
            }
        }
        .padding(18)
        .task { albums = await store.loadAlbums() }
    }
}

// MARK: - Zoom

/// Full screen photo with pinch and double-tap zoom.
struct ZoomView: View {
    let asset: PHAsset
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.black.ignoresSafeArea()
            if let image {
                ZoomScroll(image: image).ignoresSafeArea()
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 42, height: 42).background(Color.white.opacity(0.18)).clipShape(Circle())
            }
            .padding(18)
        }
        .environment(\.layoutDirection, .leftToRight)
        .task {
            let o = PHImageRequestOptions()
            o.deliveryMode = .opportunistic
            o.isNetworkAccessAllowed = true
            let b = UIScreen.main.bounds, sc = UIScreen.main.scale
            let t = CGSize(width: b.width * sc * 2.5, height: b.height * sc * 2.5)
            let asset = self.asset
            let stream = AsyncStream(UIImage.self) { cont in
                let id = PhotoStore.imageManager.requestImage(for: asset, targetSize: t, contentMode: .aspectFit, options: o) { img, info in
                    if let img { cont.yield(img) }
                    if !((info?[PHImageResultIsDegradedKey] as? Bool) ?? false) { cont.finish() }
                }
                cont.onTermination = { _ in PhotoStore.imageManager.cancelImageRequest(id) }
            }
            for await img in stream { image = img }
        }
    }
}

struct ZoomScroll: UIViewRepresentable {
    let image: UIImage

    final class Coordinator: NSObject, UIScrollViewDelegate {
        let imageView = UIImageView()
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }
        @objc func doubleTap(_ g: UITapGestureRecognizer) {
            guard let sv = g.view as? UIScrollView else { return }
            if sv.zoomScale > 1 { sv.setZoomScale(1, animated: true) }
            else {
                let p = g.location(in: imageView)
                let size = CGSize(width: sv.bounds.width / 3, height: sv.bounds.height / 3)
                sv.zoom(to: CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height), animated: true)
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIScrollView {
        let sv = UIScrollView()
        sv.delegate = context.coordinator
        sv.minimumZoomScale = 1
        sv.maximumZoomScale = 6
        sv.showsVerticalScrollIndicator = false
        sv.showsHorizontalScrollIndicator = false
        sv.backgroundColor = .black
        let iv = context.coordinator.imageView
        iv.contentMode = .scaleAspectFit
        iv.frame = sv.bounds
        iv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        sv.addSubview(iv)
        let dt = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        dt.numberOfTapsRequired = 2
        sv.addGestureRecognizer(dt)
        return sv
    }

    func updateUIView(_ sv: UIScrollView, context: Context) {
        context.coordinator.imageView.image = image
    }
}

// MARK: - Live Photo

/// Plays a Live Photo once over the card, then reports back.
struct LivePhotoLayer: UIViewRepresentable {
    let asset: PHAsset
    let done: () -> Void

    final class Coordinator: NSObject, PHLivePhotoViewDelegate {
        var done: () -> Void = {}
        var requestID: PHImageRequestID?
        func livePhotoView(_ v: PHLivePhotoView, didEndPlaybackWith playbackStyle: PHLivePhotoViewPlaybackStyle) {
            done()
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PHLivePhotoView {
        let v = PHLivePhotoView()
        v.contentMode = .scaleAspectFit
        v.delegate = context.coordinator
        context.coordinator.done = done
        let o = PHLivePhotoRequestOptions()
        o.isNetworkAccessAllowed = true
        o.deliveryMode = .highQualityFormat
        let b = UIScreen.main.bounds, s = UIScreen.main.scale
        context.coordinator.requestID = PHImageManager.default().requestLivePhoto(
            for: asset, targetSize: CGSize(width: b.width * s, height: b.height * s),
            contentMode: .aspectFit, options: o) { lp, _ in
            guard let lp else { return }
            DispatchQueue.main.async {
                v.livePhoto = lp
                v.startPlayback(with: .full)
            }
        }
        return v
    }

    func updateUIView(_ v: PHLivePhotoView, context: Context) {}

    static func dismantleUIView(_ v: PHLivePhotoView, coordinator: Coordinator) {
        if let id = coordinator.requestID { PHImageManager.default().cancelImageRequest(id) }
        v.stopPlayback()
    }
}
