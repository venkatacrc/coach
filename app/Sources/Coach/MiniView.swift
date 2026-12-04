import AppKit
import SwiftUI

/// Minimizing the main window to the Dock shows a small always-on-top pill with the current block;
/// expanding the pill brings the main window back.
@MainActor
enum MiniMode {
    static weak var main: NSWindow?

    static func enter(open: OpenWindowAction) {
        if let main, main.isVisible { main.miniaturize(nil) } else { open(id: "mini") }
    }

    static func expand(open: OpenWindowAction, dismiss: DismissWindowAction) {
        if let main, main.isMiniaturized || main.isVisible {
            main.deminiaturize(nil)
            main.makeKeyAndOrderFront(nil)
        } else {
            open(id: "main")
        }
        dismiss(id: "mini")
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// Hands a view its hosting `NSWindow` for settings SwiftUI doesn't expose.
struct WindowAccessor: NSViewRepresentable {
    let configure: (NSWindow) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { if let w = view.window { configure(w) } }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async { if let w = view.window { configure(w) } }
    }
}

/// Tracks the main window and shows or hides the pill as it goes to and from the Dock.
struct MainWindowWatcher: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    func body(content: Content) -> some View {
        content
            .background(WindowAccessor { MiniMode.main = $0 })
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMiniaturizeNotification)) { note in
                if let w = note.object as? NSWindow, w === MiniMode.main { openWindow(id: "mini") }
            }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didDeminiaturizeNotification)) { note in
                if let w = note.object as? NSWindow, w === MiniMode.main { dismissWindow(id: "mini") }
            }
    }
}

/// Window menu item and ⌘⇧M: in and out of the mini pill.
struct MiniToggle: View {
    @EnvironmentObject var nav: Nav
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        Button(nav.isMini ? "Exit Mini Window" : "Mini Window") {
            nav.isMini ? MiniMode.expand(open: openWindow, dismiss: dismissWindow) : MiniMode.enter(open: openWindow)
        }
        .keyboardShortcut("m", modifiers: [.command, .shift])
    }
}

struct MiniView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            if let coach = store.coach { pill(coach, at: context.date) }
        }
        .frame(width: 140, height: 40)
        .background(WindowAccessor(configure: setUp))
        .onAppear { nav.isMini = true }
        .onDisappear { nav.isMini = false }
    }

    private func pill(_ coach: Coach, at date: Date) -> some View {
        let today = Day.start(date), key = Day.key(today), now = Day.nowMinutes(date)
        let blocks = coach.blocks(for: today)
        let current = blocks.first { now >= $0.start && now < $0.end }
        let block = current ?? blocks.first { $0.start > now }
        let done = Set(store.state.days[key]?.done ?? [])
        let open = current?.steps.first { !done.contains($0.key) }
        let goal = coach.roadmapProgress(today: date).current
        let onRoadmap = block?.steps.contains { $0.roadmap == .session } ?? false
        let color = block.map { coach.color($0.area) } ?? .teal
        let detail = onRoadmap ? goal.map { "\u{1F3AF} \($0.step.title)" } ?? "\u{1F389} Roadmap complete"
            : open?.text ?? block?.steps.first?.text ?? block?.why ?? "Sleep well."
        let label = block == nil ? "DONE" : current == nil ? "NEXT" : "NOW"
        let title = block?.title ?? "Day complete"
        let time = block.map { current == nil ? "Next \(Day.clock($0.start))" : "\(Self.short($0.end - now)) left" } ?? "All done"
        // Sized to match Simple Pomo's mini timer pill; the full detail lives in the hover tooltip.
        return HStack(spacing: 0) {
            Rectangle().fill(color).frame(width: 4)
            HStack(spacing: 5) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).font(.system(size: 9, weight: .semibold)).lineLimit(1).opacity(0.8)
                    Text(time).font(.system(size: 13, weight: .bold, design: .rounded))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { expand() }
                .help("\(label): \(title)\n\(coach.fill(detail))")
                if let s = open {
                    round("Tick: \(coach.fill(s.text))", primary: true) { store.toggleStep(s.key, day: key) } label: { Image(systemName: "checkmark") }
                }
                if onRoadmap, let g = goal, coach.app("simple_pomo") != nil {
                    round("Focus in Simple Pomo") { store.focusInPomo(g, perWeek: coach.hoursPerWeek) } label: { Text("\u{1F345}") }
                }
                round("Back to the full window (⌘⇧M)") { expand() } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
        .foregroundStyle(.white)
        .background(LinearGradient(colors: [color.opacity(0.96), Color.black.opacity(0.88)], startPoint: .leading, endPoint: .trailing))
    }

    /// Compact duration for the tiny pill: "42m", "2h", "1h20m".
    private static func short(_ m: Int) -> String {
        m < 60 ? "\(m)m" : m % 60 == 0 ? "\(m / 60)h" : "\(m / 60)h\(m % 60)m"
    }

    /// Circular pill button, sized like Simple Pomo's: the primary action is a touch larger.
    private func round<L: View>(_ help: String, primary: Bool = false, _ action: @escaping () -> Void, @ViewBuilder label: () -> L) -> some View {
        Button(action: action) {
            label().font(.system(size: primary ? 9 : 8, weight: .bold))
                .frame(width: primary ? 18 : 16, height: primary ? 18 : 16)
                .background(Circle().fill(Color.white.opacity(primary ? 0.24 : 0.16)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func expand() { MiniMode.expand(open: openWindow, dismiss: dismissWindow) }

    private func setUp(_ w: NSWindow) {
        w.level = .floating
        w.isMovableByWindowBackground = true
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = true
        w.styleMask.remove(.resizable)
        w.styleMask.insert(.fullSizeContentView)
        w.collectionBehavior.insert([.canJoinAllSpaces, .fullScreenAuxiliary])
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { w.standardWindowButton(b)?.isHidden = true }
        w.contentView?.wantsLayer = true
        w.contentView?.layer?.cornerRadius = 10
        w.contentView?.layer?.masksToBounds = true
    }
}
