import SwiftUI
import Photos
import AVFoundation

// MARK: - Root

struct RootView: View {
    @EnvironmentObject var store: PhotoStore
    @Environment(\.scenePhase) private var phase
    @State private var screen: Screen = .start
    enum Screen { case start, swipe, album, months, dups }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            switch store.auth {
            case .authorized:
                switch screen {
                case .start: StartView(go: { screen = $0 })
                case .swipe: SwipeView(go: { screen = $0 })
                case .album: AlbumPickerView(go: { screen = $0 })
                case .months: MonthsView(go: { screen = $0 })
                case .dups: DupsView(go: { screen = $0 })
                }
            case .limited:
                LimitedView()
            case .notDetermined:
                PermissionView()
            default:
                DeniedView()
            }
            if let msg = store.busy {
                BusyOverlay(text: msg, progress: store.progress)
            }
        }
        // back from Photos (where the album was emptied): update the count
        .onChange(of: phase) { _, p in if p == .active { store.refreshAlbum() } }
        .alert(store.error ?? "", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            Button("אישור", role: .cancel) {}
        }
    }
}

struct BusyOverlay: View {
    let text: String
    let progress: Double
    var body: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea()
            VStack(spacing: 14) {
                if progress > 0 {
                    ProgressView(value: progress).frame(width: 200)
                    Text("\(Int(progress * 100))%").font(.caption).foregroundStyle(Theme.muted)
                } else {
                    ProgressView().controlSize(.large)
                }
                Text(text).font(.headline)
            }
            .padding(28).background(Theme.panel).clipShape(RoundedRectangle(cornerRadius: 22))
        }
    }
}

struct Header: View {
    var body: some View {
        HStack(spacing: 0) {
            Text("Swipe").foregroundStyle(.white)
            Text("clean").foregroundStyle(Theme.red)
        }
        .font(.system(size: 22, weight: .heavy))
        .environment(\.layoutDirection, .leftToRight)
    }
}

struct BigButton: View {
    let title: String
    var color: Color = Theme.green
    var fg: Color = Color(red: 0.02, green: 0.13, blue: 0.06)
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 17, weight: .bold))
                .frame(maxWidth: .infinity).padding(.vertical, 16)
                .background(color).foregroundStyle(fg)
                .clipShape(Capsule())
        }
    }
}

struct GhostButton: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 16, weight: .semibold))
                .frame(maxWidth: .infinity).padding(.vertical, 14)
                .background(Theme.panel2).foregroundStyle(.white)
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Color.white.opacity(0.08)))
        }
    }
}

// MARK: - Permission screens

struct PermissionView: View {
    @EnvironmentObject var store: PhotoStore
    var body: some View {
        VStack(spacing: 18) {
            Header()
            Spacer()
            Text("🧹").font(.system(size: 64))
            Text("מנקים את הגלריה בהחלקה").font(.system(size: 28, weight: .heavy))
            Text("ימינה התמונה נכנסת לאלבום שבחרת, שמאלה מדלגים. אחר כך מוחקים את האלבום באפליקציית תמונות.")
                .foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            Spacer()
            BigButton(title: "תן גישה לתמונות") { Task { await store.requestAccess() } }
            Text("בחלון של האייפון בחר \"אפשר גישה מלאה\" (Allow Full Access).")
                .font(.footnote).foregroundStyle(Theme.muted).multilineTextAlignment(.center)
        }.padding(22)
    }
}

struct LimitedView: View {
    var body: some View {
        VStack(spacing: 16) {
            Header(); Spacer()
            Text("נדרשת גישה מלאה").font(.title2.bold())
            Text("נתת גישה רק לחלק מהתמונות. כדי לעבור על כל הגלריה: הגדרות ← Swipeclean ← תמונות ← גישה מלאה.")
                .foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            Spacer()
            BigButton(title: "פתח הגדרות") {
                if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
            }
        }.padding(22)
    }
}

struct DeniedView: View {
    var body: some View {
        VStack(spacing: 16) {
            Header(); Spacer()
            Text("אין גישה לתמונות").font(.title2.bold())
            Text("אפשר לתת גישה ב: הגדרות ← Swipeclean ← תמונות ← גישה מלאה.")
                .foregroundStyle(Theme.muted).multilineTextAlignment(.center)
            Spacer()
            BigButton(title: "פתח הגדרות") {
                if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
            }
        }.padding(22)
    }
}

// MARK: - Start

struct StartView: View {
    @EnvironmentObject var store: PhotoStore
    let go: (RootView.Screen) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack { Header(); Spacer() }
                Text("ניקוי הגלריה").font(.system(size: 30, weight: .heavy))

                albumCard
                if let msg = store.lastResult {
                    Text(msg).foregroundStyle(Theme.green).font(.subheadline)
                }

                BigButton(title: "כל הגלריה ברצף") { run(.all, then: .swipe) }
                GhostButton(title: "לפי שנים וחודשים") {
                    guard store.albumID != nil else { go(.album); return }
                    Task { await store.scanMonths(); go(.months) }
                }
                HStack(spacing: 10) {
                    quick("📱", "צילומי מסך") { run(.shots, then: .swipe) }
                    quick("🎬", "סרטונים כבדים") { run(.bigVideos, then: .swipe) }
                    quick("👯", "כפילויות") { run(.dups, then: .dups) }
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
            .padding(22)
        }
    }

    private func run(_ m: Mode, then s: RootView.Screen) {
        store.lastResult = nil
        guard store.albumID != nil else { go(.album); return }
        Task { await store.start(m); go(s) }
    }

    /// The album right swipes go into, and the way to Photos to delete it.
    @ViewBuilder private var albumCard: some View {
        if store.albumID == nil {
            Button { go(.album) } label: {
                VStack(spacing: 6) {
                    Text("📁").font(.system(size: 36))
                    Text("בחר אלבום").font(.title3.bold()).foregroundStyle(.white)
                    Text("לשם ייכנס כל מה שתחליק ימינה").font(.subheadline).foregroundStyle(Theme.muted)
                }
                .frame(maxWidth: .infinity).padding(20)
                .background(Theme.panel).clipShape(RoundedRectangle(cornerRadius: 20))
                .overlay(RoundedRectangle(cornerRadius: 20).stroke(Theme.green, lineWidth: 2))
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("📁 \(store.albumTitle)").font(.title3.bold()).lineLimit(1)
                    Spacer()
                    Button("החלף") { go(.album) }.font(.subheadline)
                }
                Text("\(store.albumCount) באלבום").foregroundStyle(Theme.muted)
                if store.albumCount > 0 {
                    BigButton(title: "פתח בתמונות כדי למחוק", color: Theme.red, fg: .white) { store.openPhotos() }
                }
            }
            .padding(18).background(Theme.panel).clipShape(RoundedRectangle(cornerRadius: 20))
        }
    }

    private func quick(_ icon: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Text(icon).font(.system(size: 30))
                Text(label).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 16)
            .background(Theme.panel2).clipShape(RoundedRectangle(cornerRadius: 18))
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

// MARK: - Swipe

struct SwipeView: View {
    @EnvironmentObject var store: PhotoStore
    let go: (RootView.Screen) -> Void
    @State private var drag: CGSize = .zero
    @State private var flying = false

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                if let m = store.currentMonth {
                    Button { Task { await store.scanMonths(); go(.months) } } label: { Label("חודשים", systemImage: "chevron.right") }
                    Spacer()
                    Text("\(m.title) \(String(m.year))").font(.headline)
                } else {
                    Button { go(.start) } label: { Label("בית", systemImage: "chevron.right") }
                    Spacer()
                    Text(store.mode.title).font(.headline)
                }
            }
            HStack {
                Text(store.queue.isEmpty ? "" : "\(min(store.index + 1, store.queue.count)) מתוך \(store.queue.count)")
                Spacer()
                Text("📁 \(store.addedNow)")
            }
            .font(.subheadline).foregroundStyle(Theme.muted)
            ProgressView(value: Double(store.index), total: Double(max(store.queue.count, 1)))

            ZStack {
                if let next = store.next {
                    Card(asset: next, size: store.sizes[next.localIdentifier]).scaleEffect(0.95).offset(y: 12).brightness(-0.25)
                        .id(next.localIdentifier + "-under")
                }
                if let cur = store.current {
                    Card(asset: cur, dx: drag.width, size: store.sizes[cur.localIdentifier], playing: true)
                        .id(cur.localIdentifier)
                        .offset(x: drag.width, y: drag.height * 0.3)
                        .rotationEffect(.degrees(Double(drag.width) / 18))
                        .gesture(
                            DragGesture()
                                .onChanged { if !flying { drag = $0.translation } }
                                .onEnded { v in
                                    if v.translation.width > 110 { fling(.album) }
                                    else if v.translation.width < -110 { fling(.keep) }
                                    else { withAnimation(.spring()) { drag = .zero } }
                                }
                        )
                } else {
                    VStack(spacing: 12) {
                        Text("🎉").font(.system(size: 56))
                        Text(store.queue.isEmpty ? "אין תמונות חדשות למיין" : "עברת על הכל!").font(.title2.bold())
                        if store.albumCount > 0 {
                            BigButton(title: "פתח בתמונות כדי למחוק", color: Theme.red, fg: .white) { store.openPhotos() }
                                .padding(.top, 8)
                        }
                    }
                    .padding(.horizontal, 20)
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            .frame(maxHeight: .infinity)

            HStack(spacing: 24) {
                round("xmark", Theme.muted, 66) { fling(.keep) }
                round("arrow.uturn.backward", Theme.amber, 50) { withAnimation { store.undo() } }
                    .disabled(store.history.isEmpty).opacity(store.history.isEmpty ? 0.35 : 1)
                round("folder.fill.badge.plus", Theme.green, 66) { fling(.album) }
            }
            .environment(\.layoutDirection, .leftToRight)

            Text("ימינה = לאלבום \(store.albumTitle) · שמאלה = דלג").font(.footnote).foregroundStyle(Theme.muted)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(18)
    }

    private func round(_ icon: String, _ color: Color, _ size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: size * 0.4, weight: .bold))
                .foregroundStyle(color).frame(width: size, height: size)
                .background(Theme.panel).clipShape(Circle())
                .overlay(Circle().stroke(Color.white.opacity(0.1)))
        }
    }

    private func fling(_ d: Decision) {
        guard store.current != nil, !flying else { return }
        flying = true
        let w = UIScreen.main.bounds.width * 1.5
        withAnimation(.easeOut(duration: 0.25)) {
            drag = CGSize(width: d == .album ? w : -w, height: 40)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            store.decide(d)
            drag = .zero
            flying = false
        }
    }
}

struct Card: View {
    @EnvironmentObject var store: PhotoStore
    let asset: PHAsset
    var dx: CGFloat = 0
    var size: Int64? = nil
    var playing = false

    var body: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                AssetImage(asset: asset, fill: false, target: PhotoStore.cardTarget)
                if playing && asset.mediaType == .video {
                    VideoLayer(asset: asset, muted: !store.videoSound)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
            .overlay(alignment: .bottomLeading) {
                if playing && asset.mediaType == .video {
                    Button { store.videoSound.toggle() } label: {
                        Image(systemName: store.videoSound ? "speaker.wave.2.fill" : "speaker.slash.fill")
                            .font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 40, height: 40).background(Color.black.opacity(0.55)).clipShape(Circle())
                    }.padding(12)
                }
            }
            VStack(alignment: .trailing, spacing: 4) {
                Text(dateText).font(.headline)
                HStack(spacing: 10) {
                    if asset.mediaType == .video { Text("🎬 " + duration) }
                    if let size, size > 0 { Text(formatBytes(size)).foregroundStyle(Theme.amber) }
                    if asset.isFavorite { Text("♥ מועדף") }
                    Text("\(asset.pixelWidth)×\(asset.pixelHeight)")
                }.font(.caption).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(14)
            .background(Theme.panel)
        }
        .overlay(alignment: .topLeading) { stamp("לאלבום", Theme.green, -12).opacity(Double(max(0, min(1, dx / 100)))) .padding(20) }
        .overlay(alignment: .topTrailing) { stamp("דלג", Theme.muted, 12).opacity(Double(max(0, min(1, -dx / 100)))).padding(20) }
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.white.opacity(0.08)))
        .shadow(color: .black.opacity(0.45), radius: 20, y: 12)
    }

    private var duration: String {
        let t = Int(asset.duration.rounded())
        return String(format: "%d:%02d", t / 60, t % 60)
    }

    private var dateText: String {
        guard let d = asset.creationDate else { return "ללא תאריך" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "he_IL")
        f.dateStyle = .medium
        f.timeStyle = .short
        return f.string(from: d)
    }

    private func stamp(_ t: String, _ c: Color, _ deg: Double) -> some View {
        Text(t).font(.system(size: 28, weight: .heavy)).foregroundStyle(c)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(c, lineWidth: 4))
            .background(Color.black.opacity(0.35).clipShape(RoundedRectangle(cornerRadius: 12)))
            .rotationEffect(.degrees(deg))
    }
}

struct AssetImage: View {
    let asset: PHAsset
    var fill: Bool
    var target: CGSize? = nil
    @State private var image: UIImage?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let image {
                    Image(uiImage: image).resizable()
                        .aspectRatio(contentMode: fill ? .fill : .fit)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                } else {
                    ProgressView()
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .task(id: asset.localIdentifier) { await load(size: geo.size) }
        }
    }

    private func load(size: CGSize) async {
        let scale = UIScreen.main.scale
        let t = target ?? CGSize(width: max(size.width, 100) * scale, height: max(size.height, 100) * scale)
        let opts = target != nil ? PhotoStore.cardOptions : {
            let o = PHImageRequestOptions()
            o.deliveryMode = .opportunistic
            o.isNetworkAccessAllowed = true
            o.resizeMode = .fast
            return o
        }()
        for await img in imageStream(target: t, opts: opts) {
            image = img
        }
    }

    private func imageStream(target: CGSize, opts: PHImageRequestOptions) -> AsyncStream<UIImage> {
        AsyncStream { cont in
            let id = PhotoStore.imageManager.requestImage(for: asset, targetSize: target,
                                                          contentMode: fill ? .aspectFill : .aspectFit,
                                                          options: opts) { img, info in
                if let img { cont.yield(img) }
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if !degraded { cont.finish() }
            }
            cont.onTermination = { _ in PhotoStore.imageManager.cancelImageRequest(id) }
        }
    }
}

/// Plays the current video card muted, in a loop, without controls.
struct VideoLayer: UIViewRepresentable {
    let asset: PHAsset
    var muted: Bool

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        var looper: AVPlayerLooper?
        var requestID: PHImageRequestID?
    }

    func makeUIView(context: Context) -> PlayerView {
        let v = PlayerView()
        v.backgroundColor = .clear
        v.playerLayer.videoGravity = .resizeAspect
        let o = PHVideoRequestOptions()
        o.isNetworkAccessAllowed = true
        o.deliveryMode = .fastFormat
        v.requestID = PhotoStore.imageManager.requestPlayerItem(forVideo: asset, options: o) { item, _ in
            guard let item else { return }
            DispatchQueue.main.async {
                let p = AVQueuePlayer()
                p.isMuted = muted
                v.looper = AVPlayerLooper(player: p, templateItem: item)
                v.playerLayer.player = p
                p.play()
            }
        }
        return v
    }

    func updateUIView(_ v: PlayerView, context: Context) {
        v.playerLayer.player?.isMuted = muted
    }

    static func dismantleUIView(_ v: PlayerView, coordinator: ()) {
        if let id = v.requestID { PhotoStore.imageManager.cancelImageRequest(id) }
        v.playerLayer.player?.pause()
        v.playerLayer.player = nil
        v.looper = nil
    }
}

// MARK: - Album picker

struct AlbumPickerView: View {
    @EnvironmentObject var store: PhotoStore
    let go: (RootView.Screen) -> Void
    @State private var albums: [PhotoStore.AlbumRow] = []
    @State private var name = "למחיקה"
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button { go(.start) } label: { Label("בית", systemImage: "chevron.right") }
                Spacer()
            }
            Text("לאיזה אלבום?").font(.system(size: 28, weight: .heavy))
            Text("כל מה שתחליק ימינה ייכנס לשם.").foregroundStyle(Theme.muted)

            VStack(alignment: .leading, spacing: 10) {
                Text("אלבום חדש").font(.headline)
                HStack(spacing: 10) {
                    TextField("שם האלבום", text: $name)
                        .focused($typing)
                        .padding(12).background(Theme.panel2).clipShape(RoundedRectangle(cornerRadius: 12))
                    Button {
                        Task {
                            await store.createAlbum(named: name)
                            if store.albumID != nil { go(.start) }
                        }
                    } label: {
                        Text("צור").font(.headline).padding(.horizontal, 18).padding(.vertical, 12)
                            .background(Theme.green).foregroundStyle(Color(red: 0.02, green: 0.13, blue: 0.06))
                            .clipShape(Capsule())
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(16).background(Theme.panel).clipShape(RoundedRectangle(cornerRadius: 20))

            if !albums.isEmpty {
                Text("או אלבום קיים").font(.headline).padding(.top, 4)
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(albums) { row in
                            let c = row.album
                            let on = c.localIdentifier == store.albumID
                            Button {
                                store.chooseAlbum(c)
                                go(.start)
                            } label: {
                                HStack {
                                    Text(c.localizedTitle ?? "ללא שם").foregroundStyle(.white).lineLimit(1)
                                    Spacer()
                                    Text("\(row.count)").foregroundStyle(Theme.muted)
                                    if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.green) }
                                }
                                .padding(16).background(Theme.panel).clipShape(RoundedRectangle(cornerRadius: 16))
                                .overlay(RoundedRectangle(cornerRadius: 16).stroke(on ? Theme.green : Color.clear, lineWidth: 2))
                            }
                        }
                    }
                }
            } else {
                Spacer()
            }
        }
        .padding(18)
        .onAppear { albums = store.userAlbums() }
    }
}

// MARK: - Years & months

struct MonthsView: View {
    @EnvironmentObject var store: PhotoStore
    let go: (RootView.Screen) -> Void
    @State private var openYear: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button { go(.start) } label: { Label("בית", systemImage: "chevron.right") }
                Spacer()
                Text("📁 \(store.albumTitle) · \(store.albumCount)").font(.subheadline).foregroundStyle(Theme.muted)
            }
            Text("בחר שנה וחודש").font(.system(size: 28, weight: .heavy))
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(store.years, id: \.self) { y in
                        yearCard(y)
                    }
                }
            }
        }
        .padding(18)
        .onAppear { if openYear == nil { openYear = store.years.first } }
    }

    private func yearCard(_ y: Int) -> some View {
        let ms = store.months.filter { $0.key.year == y }.sorted { $0.key > $1.key }
        let total = ms.reduce(0) { $0 + $1.value.total }
        let pending = ms.reduce(0) { $0 + $1.value.pending }
        return VStack(spacing: 0) {
            Button {
                withAnimation { openYear = openYear == y ? nil : y }
            } label: {
                HStack {
                    Text(String(y)).font(.title2.bold()).foregroundStyle(.white)
                    Spacer()
                    Text(pending == 0 ? "✓ הכל מוין" : "\(pending) מתוך \(total) לא מוינו")
                        .font(.subheadline).foregroundStyle(pending == 0 ? Theme.green : Theme.muted)
                    Image(systemName: openYear == y ? "chevron.up" : "chevron.down").foregroundStyle(Theme.muted)
                }.padding(16)
            }
            if openYear == y {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                    ForEach(ms, id: \.key) { pair in
                        let k = pair.key, info = pair.value
                        Button {
                            Task { await store.loadMonth(k); go(.swipe) }
                        } label: {
                            VStack(spacing: 4) {
                                Text(k.title).font(.headline).foregroundStyle(.white)
                                Text(info.pending == 0 ? "✓" : "\(info.pending) / \(info.total)")
                                    .font(.caption).foregroundStyle(info.pending == 0 ? Theme.green : Theme.muted)
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 14)
                            .background(Theme.panel2).clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                        .disabled(info.pending == 0)
                    }
                }
                .padding([.horizontal, .bottom], 12)
            }
        }
        .background(Theme.panel).clipShape(RoundedRectangle(cornerRadius: 20))
    }
}

// MARK: - Duplicates

struct DupsView: View {
    @EnvironmentObject var store: PhotoStore
    let go: (RootView.Screen) -> Void
    @State private var marked = Set<String>()
    @State private var ready = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button { go(.start) } label: { Label("בית", systemImage: "chevron.right") }
                Spacer()
                Text(Mode.dups.title).font(.headline)
            }
            if store.dupGroups.isEmpty {
                Spacer()
                VStack(spacing: 12) {
                    Text("🎉").font(.system(size: 56))
                    Text("לא נמצאו כפילויות").font(.title2.bold())
                }.frame(maxWidth: .infinity)
                Spacer()
            } else {
                Text("\(store.dupGroups.count) קבוצות · \(marked.count) לאלבום")
                    .font(.subheadline).foregroundStyle(Theme.muted)
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(Array(store.dupGroups.enumerated()), id: \.offset) { _, g in
                            group(g)
                        }
                    }
                }
                BigButton(title: "הכנס \(marked.count) לאלבום \(store.albumTitle)") {
                    Task {
                        await store.applyDuplicates(album: marked)
                        if store.dupGroups.isEmpty { go(.start) }
                    }
                }
                .disabled(marked.isEmpty).opacity(marked.isEmpty ? 0.4 : 1)
            }
        }
        .padding(18)
        .onAppear {
            guard !ready else { return }
            ready = true
            // best photo (first) stays out, the rest start marked for the album
            marked = Set(store.dupGroups.flatMap { $0.dropFirst().map(\.localIdentifier) })
        }
    }

    private func group(_ g: [PHAsset]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(g, id: \.localIdentifier) { a in
                    let del = marked.contains(a.localIdentifier)
                    AssetImage(asset: a, fill: true)
                        .frame(width: 110, height: 140)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(del ? Theme.red : Theme.green, lineWidth: 3))
                        .overlay(alignment: .topTrailing) {
                            Image(systemName: del ? "trash.fill" : "checkmark")
                                .font(.system(size: 12, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 24, height: 24)
                                .background(del ? Theme.red : Theme.green).clipShape(Circle()).padding(5)
                        }
                        .opacity(del ? 0.6 : 1)
                        .onTapGesture {
                            if del { marked.remove(a.localIdentifier) } else { marked.insert(a.localIdentifier) }
                        }
                }
            }
            .padding(10)
        }
        .background(Theme.panel).clipShape(RoundedRectangle(cornerRadius: 18))
    }
}
