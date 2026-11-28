import AppKit
import SwiftUI
import SwiftTerm

/// Terminal-View mit Hooks für Aktivität und Glocke.
final class DRETerminalView: LocalProcessTerminalView {
    let sessionID: UUID
    var onActivity: (() -> Void)?
    var onBell: (() -> Void)?
    var startedAt = Date()

    init(sessionID: UUID) {
        self.sessionID = sessionID
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 500))
        registerForDraggedTypes([.fileURL, .string])
    }

    // MARK: Drag & Drop wie in Terminal.app: Dateien/Ordner -> maskierter Pfad, Text -> Text

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let pb = sender.draggingPasteboard
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            send(txt: urls.map { Self.shellEscape($0.path) }.joined(separator: " ") + " ")
        } else if let text = pb.string(forType: .string), !text.isEmpty {
            send(txt: text)
        } else {
            return false
        }
        window?.makeFirstResponder(self)
        return true
    }

    /// ⌘V wie in Terminal.app: im Finder kopierte Dateien/Ordner -> maskierte Pfade statt nur Dateiname
    override func paste(_ sender: Any) {
        let pb = NSPasteboard.general
        guard let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
              !urls.isEmpty else {
            super.paste(sender)
            return
        }
        pasteText(urls.map { Self.shellEscape($0.path) }.joined(separator: " "))
    }

    /// Text wie eingefügt senden (Bracketed Paste, damit z. B. Claude Code nicht vorzeitig abschickt).
    func pasteText(_ text: String) {
        if terminal.bracketedPasteMode {
            send(txt: "\u{1b}[200~" + text + "\u{1b}[201~")
        } else {
            send(txt: text)
        }
    }

    static func shellEscape(_ path: String) -> String {
        let special = Set(" \t()[]{}'\"&;|<>*?$`!#~\\=,^%")
        var out = ""
        for ch in path {
            if special.contains(ch) { out.append("\\") }
            out.append(ch)
        }
        return out
    }

    required init?(coder: NSCoder) { fatalError("not supported") }

    // MARK: Ruhiger Cursor

    /// Will das Programm den Cursor sehen (DECTCEM ?25h/?25l)?
    private var appWantsCaret = true
    /// Was gerade tatsächlich angezeigt wird.
    private var caretShown = true
    private var inFeed = false

    override func dataReceived(slice: ArraySlice<UInt8>) {
        // Markierung bleibt bei laufender Ausgabe erhalten, solange das Programm keine Maus will
        // (SwiftTerm löscht sie sonst bei jedem Datenpaket).
        allowMouseReporting = terminal.mouseMode != .off

        // Programme wie Claude Code blenden den Cursor bei jeder Neuzeichnung aus und wieder ein.
        // Erst am Ende des Datenpakets anwenden, damit diese Zwischenschritte nie sichtbar werden.
        inFeed = true
        super.dataReceived(slice: slice)
        inFeed = false
        applyCaret()
        onActivity?()
    }

    private func applyCaret() {
        guard appWantsCaret != caretShown else { return }
        caretShown = appWantsCaret
        if appWantsCaret { super.showCursor(source: terminal) } else { super.hideCursor(source: terminal) }
    }

    override func showCursor(source: Terminal) {
        appWantsCaret = true
        if !inFeed { applyCaret() }
    }

    override func hideCursor(source: Terminal) {
        appWantsCaret = false
        if !inFeed { applyCaret() }
    }

    override func bell(source: Terminal) {
        super.bell(source: source)
        onBell?()
    }
}

/// Container für die aktive Terminal-View mit Innenabstand. Selbst transparent:
/// Glas und Tönung liegen dahinter (WindowGlass), damit Terminal und Statusleiste gleich aussehen.
final class TerminalHostView: NSView {
    private(set) var current: DRETerminalView?
    var inset = NSSize(width: 10, height: 8)

    func show(_ view: DRETerminalView?) {
        guard current !== view else { return }
        current?.removeFromSuperview()
        current = view
        guard let view else { return }
        view.autoresizingMask = [.width, .height]
        view.frame = bounds.insetBy(dx: inset.width, dy: inset.height)
        addSubview(view)
    }

    func focus() {
        guard let current, let window else { return }
        window.makeFirstResponder(current)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Echte Transparenz: Fenster selbst nicht deckend zeichnen
        window?.isOpaque = false
        window?.backgroundColor = .clear
    }

    override func layout() {
        super.layout()
        current?.frame = bounds.insetBy(dx: inset.width, dy: inset.height)
    }
}

/// Hintergrund des Terminal-Bereichs: optional weichgezeichnetes Glas + Theme-Farbe mit Deckkraft.
struct WindowGlass: NSViewRepresentable {
    var color: NSColor
    var opacity: Double
    var blur: Bool

    func makeNSView(context: Context) -> NSView {
        let root = NSView()
        let effect = NSVisualEffectView()
        effect.material = .hudWindow
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.autoresizingMask = [.width, .height]
        root.addSubview(effect)
        let tint = NSView()
        tint.wantsLayer = true
        tint.autoresizingMask = [.width, .height]
        root.addSubview(tint)
        update(root)
        return root
    }

    func updateNSView(_ root: NSView, context: Context) { update(root) }

    private func update(_ root: NSView) {
        guard root.subviews.count == 2 else { return }
        root.subviews.forEach { $0.frame = root.bounds }
        root.subviews[0].isHidden = !blur || opacity >= 0.999
        root.subviews[1].layer?.backgroundColor = color.withAlphaComponent(opacity).cgColor
    }
}
