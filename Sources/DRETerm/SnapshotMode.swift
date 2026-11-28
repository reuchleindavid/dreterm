import AppKit

/// Nur für README-Screenshots. Start mit `DRETERM_SNAPSHOT=<ordner>` (am besten zusammen mit `DRETERM_DATA_DIR`
/// und Demo-Sitzungen): fotografiert das eigene Fenster als main.png, palette.png und voice.png und beendet sich.
/// Eigene Fenster darf eine App ohne Bildschirmaufnahme-Freigabe fotografieren.
@MainActor
enum SnapshotMode {
    static func runIfRequested() {
        guard let dir = ProcessInfo.processInfo.environment["DRETERM_SNAPSHOT"] else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            if let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }) {
                w.setContentSize(NSSize(width: 1180, height: 700)) // kompakt, wenig leere Fläche
            }
            NSApp.activate(ignoringOtherApps: true)
            try? await Task.sleep(for: .seconds(3))
            capture(to: dir + "/main.png")

            Store.shared.showPalette = true
            try? await Task.sleep(for: .seconds(1))
            capture(to: dir + "/palette.png")
            Store.shared.showPalette = false

            SpeechInput.shared.showDemo(text: "Kannst du im Checkout die Adressprüfung so umbauen, dass Packstationen "
                + "erkannt werden? Und schreib bitte einen Test dafür.")
            try? await Task.sleep(for: .seconds(1.5))
            capture(to: dir + "/voice.png")
            SpeechInput.shared.endDemo()

            try? await Task.sleep(for: .seconds(0.5))
            NSApp.terminate(nil)
        }
    }

    private static func capture(to path: String) {
        NSApp.activate(ignoringOtherApps: true) // aktives Fenster, sonst grau
        guard let w = NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }),
              let img = CGWindowListCreateImage(.null, .optionIncludingWindow, CGWindowID(w.windowNumber),
                                                [.boundsIgnoreFraming, .bestResolution]) else { return }
        let rep = NSBitmapImageRep(cgImage: img)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
