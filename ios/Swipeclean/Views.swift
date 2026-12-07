import SwiftUI
import Photos

// MARK: - Root

struct RootView: View {
    @EnvironmentObject var store: PhotoStore
    @State private var screen: Screen = .start
    enum Screen { case start, swipe, review, months }

    var body: some View {
        ZStack {
            Theme.bg.ignoresSafeArea()
            switch store.auth {
            case .authorized:
                switch screen {
                case .start: StartView(go: { screen = $0 })
                case .swipe: SwipeView(go: { screen = $0 })
                case .review: ReviewView(go: { screen = $0 })
                case .months: MonthsView(go: { screen = $0 })
                }
            case .limited:
                LimitedView()
            case .notDetermined:
                PermissionView()
            default:
                DeniedView()
            }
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
            Text("ימינה התמונה נשארת, שמאלה היא מסומנת למחיקה. בסוף עוברים על הכל ומוחקים בבת אחת.")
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
        VStack(alignment: .leading, spacing: 16) {
            HStack { Header(); Spacer() }
            Text("ניקוי הגלריה").font(.system(size: 28, weight: .heavy))
            Text("האפליקציה עוברת על כל התמונות באייפון. מה שכבר מיינת לא יחזור, אז אפשר לעצור באמצע ולהמשיך אחר כך.")
                .foregroundStyle(Theme.muted)

            VStack(alignment: .leading, spacing: 14) {
                Toggle("לכלול גם סרטונים", isOn: $store.includeVideos)
                Text("סדר").foregroundStyle(Theme.muted).font(.subheadline)
                Picker("סדר", selection: $store.order) {
                    ForEach(SortOrder.allCases) { Text($0.label).tag($0) }
                }.pickerStyle(.segmented)
            }
            .padding(18).background(Theme.panel).clipShape(RoundedRectangle(cornerRadius: 20))

            if store.deleteCount > 0 {
                Text("יש \(store.deleteCount) תמונות שסימנת למחיקה ועוד לא נמחקו.")
                    .foregroundStyle(Theme.amber).font(.subheadline)
            }
            if let msg = store.lastResult {
                Text(msg).foregroundStyle(Theme.green).font(.subheadline)
            }
            Spacer()
            BigButton(title: "לפי שנים וחודשים") { store.scanMonths(); go(.months) }
            GhostButton(title: "כל הגלריה ברצף") { store.loadLibrary(); go(.swipe) }
            if store.deleteCount > 0 {
                GhostButton(title: "לסיכום ולמחיקה") { go(.review) }
            }
            Button("להתחיל מאפס (לשכוח מה כבר מיינתי)") { store.resetAll() }
                .font(.footnote).foregroundStyle(Theme.muted).frame(maxWidth: .infinity)
        }
        .padding(22)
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
            if let m = store.currentMonth {
                HStack {
                    Button { store.scanMonths(); go(.months) } label: { Label("חודשים", systemImage: "chevron.right") }
                    Spacer()
                    Text("\(m.title) \(String(m.year))").font(.headline)
                }
            }
            HStack {
                Text(store.queue.isEmpty ? "" : "\(min(store.index + 1, store.queue.count)) מתוך \(store.queue.count)")
                Spacer()
                Text("🗑 \(store.deleteCount)")
            }
            .font(.subheadline).foregroundStyle(Theme.muted)
            ProgressView(value: Double(store.index), total: Double(max(store.queue.count, 1)))

            ZStack {
                if let next = store.next {
                    Card(asset: next).scaleEffect(0.95).offset(y: 12).brightness(-0.25)
                        .id(next.localIdentifier + "-under")
                }
                if let cur = store.current {
                    Card(asset: cur, dx: drag.width)
                        .id(cur.localIdentifier)
                        .offset(x: drag.width, y: drag.height * 0.3)
                        .rotationEffect(.degrees(Double(drag.width) / 18))
                        .gesture(
                            DragGesture()
                                .onChanged { if !flying { drag = $0.translation } }
                                .onEnded { v in
                                    if v.translation.width > 110 { fling(.keep) }
                                    else if v.translation.width < -110 { fling(.delete) }
                                    else { withAnimation(.spring()) { drag = .zero } }
                                }
                        )
                } else {
                    VStack(spacing: 12) {
                        Text("🎉").font(.system(size: 56))
                        Text(store.queue.isEmpty ? "אין תמונות חדשות למיין" : "עברת על הכל!").font(.title2.bold())
                    }
                }
            }
            .environment(\.layoutDirection, .leftToRight)
            .frame(maxHeight: .infinity)

            HStack(spacing: 24) {
                round("trash.fill", Theme.red, 66) { fling(.delete) }
                round("arrow.uturn.backward", Theme.amber, 50) { withAnimation { store.undo() } }
                    .disabled(store.history.isEmpty).opacity(store.history.isEmpty ? 0.35 : 1)
                round("heart.fill", Theme.green, 66) { fling(.keep) }
            }
            .environment(\.layoutDirection, .leftToRight)

            GhostButton(title: "סיימתי – לסיכום") { go(.review) }
            Text("ימינה = נשאר · שמאלה = נמחק").font(.footnote).foregroundStyle(Theme.muted)
        }
        .padding(18)
        .onChange(of: store.index) { _, _ in
            if store.current == nil && store.deleteCount > 0 { go(.review) }
        }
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
            drag = CGSize(width: d == .keep ? w : -w, height: 40)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            store.decide(d)
            drag = .zero
            flying = false
        }
    }
}

struct Card: View {
    let asset: PHAsset
    var dx: CGFloat = 0

    var body: some View {
        ZStack(alignment: .bottom) {
            AssetImage(asset: asset, fill: false)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
            VStack(alignment: .trailing, spacing: 4) {
                Text(dateText).font(.headline)
                HStack(spacing: 10) {
                    if asset.mediaType == .video { Text("🎬 סרטון") }
                    if asset.isFavorite { Text("♥ מועדף") }
                    Text("\(asset.pixelWidth)×\(asset.pixelHeight)")
                }.font(.caption).foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(14)
            .background(Theme.panel)
        }
        .overlay(alignment: .topLeading) { stamp("נשאר", Theme.green, -12).opacity(Double(max(0, min(1, dx / 100)))) .padding(20) }
        .overlay(alignment: .topTrailing) { stamp("למחוק", Theme.red, 12).opacity(Double(max(0, min(1, -dx / 100)))).padding(20) }
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.white.opacity(0.08)))
        .shadow(color: .black.opacity(0.45), radius: 20, y: 12)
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
        let target = CGSize(width: max(size.width, 100) * scale, height: max(size.height, 100) * scale)
        let opts = PHImageRequestOptions()
        opts.deliveryMode = .opportunistic
        opts.isNetworkAccessAllowed = true   // photos stored in iCloud
        opts.resizeMode = .fast
        for await img in imageStream(target: target, opts: opts) {
            image = img
        }
    }

    private func imageStream(target: CGSize, opts: PHImageRequestOptions) -> AsyncStream<UIImage> {
        AsyncStream { cont in
            PHImageManager.default().requestImage(for: asset, targetSize: target,
                                                  contentMode: fill ? .aspectFill : .aspectFit,
                                                  options: opts) { img, info in
                if let img { cont.yield(img) }
                let degraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if !degraded { cont.finish() }
            }
        }
    }
}

// MARK: - Review

struct ReviewView: View {
    @EnvironmentObject var store: PhotoStore
    let go: (RootView.Screen) -> Void
    @State private var assets: [PHAsset] = []
    @State private var unmarked = Set<String>()
    @State private var deleting = false

    private var toDelete: [PHAsset] { assets.filter { !unmarked.contains($0.localIdentifier) } }
    private let cols = [GridItem(.adaptive(minimum: 100), spacing: 6)]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("בטוח שאתה רוצה למחוק?").font(.system(size: 26, weight: .heavy))
            HStack(spacing: 10) {
                stat("\(toDelete.count)", "למחיקה")
                stat("\(assets.count - toDelete.count)", "ביטלת סימון")
            }
            Text(assets.isEmpty ? "לא סימנת שום דבר למחיקה." : "לחיצה על תמונה מבטלת את הסימון שלה.")
                .foregroundStyle(Theme.muted).font(.subheadline)

            ScrollView {
                LazyVGrid(columns: cols, spacing: 6) {
                    ForEach(assets, id: \.localIdentifier) { a in
                        let off = unmarked.contains(a.localIdentifier)
                        AssetImage(asset: a, fill: true)
                            .aspectRatio(1, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(off ? Color.clear : Theme.red, lineWidth: 2))
                            .overlay(alignment: .topTrailing) {
                                Image(systemName: off ? "checkmark" : "trash.fill")
                                    .font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
                                    .frame(width: 22, height: 22)
                                    .background(off ? Theme.green : Theme.red).clipShape(Circle()).padding(4)
                            }
                            .opacity(off ? 0.45 : 1)
                            .onTapGesture {
                                if off { unmarked.remove(a.localIdentifier) } else { unmarked.insert(a.localIdentifier) }
                            }
                    }
                }
            }

            BigButton(title: deleting ? "מוחק…" : "כן, מחק \(toDelete.count) תמונות", color: Theme.red, fg: .white) {
                Task {
                    deleting = true
                    // photos the user unmarked here are kept
                    for id in unmarked { store.decisions[id] = .keep }
                    await store.deleteMarked(toDelete)
                    deleting = false
                    if store.currentMonth != nil { store.scanMonths(); go(.months) } else { go(.start) }
                }
            }
            .disabled(toDelete.isEmpty || deleting)
            .opacity(toDelete.isEmpty ? 0.4 : 1)
            Text("האייפון ישאל שוב לפני המחיקה. התמונות יעברו ל\"נמחקו לאחרונה\" ל-30 יום.")
                .font(.footnote).foregroundStyle(Theme.muted)
            HStack(spacing: 10) {
                if store.current != nil { GhostButton(title: "חזרה להחלקה") { go(.swipe) } }
                GhostButton(title: "מסך הבית") { go(.start) }
            }
        }
        .padding(18)
        .onAppear { assets = store.markedAssets() }
    }

    private func stat(_ n: String, _ l: String) -> some View {
        VStack(spacing: 2) {
            Text(n).font(.system(size: 22, weight: .bold))
            Text(l).font(.caption).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity).padding(12)
        .background(Theme.panel).clipShape(RoundedRectangle(cornerRadius: 16))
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
                if store.deleteCount > 0 {
                    Button("🗑 \(store.deleteCount) – למחיקה") { go(.review) }.foregroundStyle(Theme.red)
                }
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
                            store.loadMonth(k); go(.swipe)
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
