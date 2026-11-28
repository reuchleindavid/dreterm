import AVFoundation
import Speech
import SwiftUI

/// Spracheingabe wie bei ChatGPT: aufnehmen (Equalizer), alle Sätze sammeln, beim Stoppen die komplette
/// Nachricht ins Terminal einfügen (ohne abzuschicken). Nutzt Apples Spracherkennung, auf dem Gerät, wenn möglich.
///
/// Apples Erkennung fängt nach Sprechpausen ein neues Segment an und liefert dann nur noch dessen Text.
/// Deshalb werden fertige Segmente in `committed` gesammelt und beim Ende einer Erkennung eine neue gestartet,
/// während das Mikrofon weiterläuft.
@MainActor
final class SpeechInput: ObservableObject {
    static let shared = SpeechInput()

    enum State: Equatable { case idle, recording, finishing }

    @Published private(set) var state: State = .idle
    @Published private(set) var text = ""
    @Published private(set) var levels: [CGFloat] = Array(repeating: 0, count: SpeechInput.barCount)
    @Published private(set) var startedAt = Date()
    @Published var error: String?

    static let barCount = 36

    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "de-DE"))
    /// Pro Aufnahme neu, eine wiederverwendete Engine liefert nach dem Stoppen oft keine Daten mehr.
    private var engine = AVAudioEngine()
    private let box = AudioBox()
    /// Zählt Erkennungen hoch. Späte Rückmeldungen einer alten Erkennung (z. B. „abgebrochen“ nach
    /// task.cancel()) werden so ignoriert.
    private var generation = 0
    private var task: SFSpeechRecognitionTask?
    private var committed: [String] = []
    private var current = ""
    private var restarts = 0
    private var target: ((String) -> Void)?
    private var finishTimeout: DispatchWorkItem?
    private var keyMonitor: Any?

    var isActive: Bool { state != .idle }

    /// Startet die Aufnahme oder beendet sie und fügt den Text über `insert` ein.
    func toggle(insert: @escaping (String) -> Void) {
        switch state {
        case .idle: start(insert: insert)
        case .recording: stop()
        case .finishing: break
        }
    }

    /// Nur für Screenshots (SnapshotMode): Aufnahme-Anzeige ohne Mikrofon.
    func showDemo(text t: String) {
        text = t
        startedAt = Date().addingTimeInterval(-14)
        levels = (0..<Self.barCount).map { i in
            CGFloat(0.2 + 0.7 * abs(sin(Double(i) * 0.55)) * Double.random(in: 0.55...1))
        }
        state = .recording
    }

    func endDemo() {
        state = .idle
        text = ""
    }

    /// Aufnahme verwerfen, nichts einfügen.
    func cancel() {
        guard state != .idle else { return }
        target = nil
        teardown()
    }

    private func start(insert: @escaping (String) -> Void) {
        error = nil
        SFSpeechRecognizer.requestAuthorization { status in
            Task { @MainActor in
                guard status == .authorized else {
                    self.error = "Spracherkennung nicht erlaubt (Systemeinstellungen > Datenschutz > Spracherkennung)"
                    return
                }
                AVCaptureDevice.requestAccess(for: .audio) { ok in
                    Task { @MainActor in
                        guard ok else {
                            self.error = "Mikrofon nicht erlaubt (Systemeinstellungen > Datenschutz > Mikrofon)"
                            return
                        }
                        self.begin(insert: insert)
                    }
                }
            }
        }
    }

    private func begin(insert: @escaping (String) -> Void) {
        guard let recognizer, recognizer.isAvailable else {
            error = "Spracherkennung gerade nicht verfügbar"
            return
        }
        target = insert
        committed = []
        current = ""
        text = ""
        restarts = 0
        levels = Array(repeating: 0, count: Self.barCount)
        startedAt = Date()
        engine = AVAudioEngine()

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        input.removeTap(onBus: 0)
        let box = self.box
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            box.append(buffer)
            guard let level = box.level(of: buffer) else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.push(level: level) }
            }
        }
        do {
            engine.prepare()
            try engine.start()
        } catch {
            self.error = "Mikrofon konnte nicht starten: \(error.localizedDescription)"
            teardown()
            return
        }
        state = .recording
        startRecognition()

        // Enter: fertig und einfügen. Esc: verwerfen. Beides geht während der Aufnahme nicht ans Terminal.
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.state != .idle else { return event }
            switch event.keyCode {
            case 36, 76: // Return, Enter (Ziffernblock)
                self.stop()
                return nil
            case 53: // Esc
                self.cancel()
                return nil
            default:
                return event
            }
        }
    }

    /// Neue Erkennung auf dem weiterlaufenden Mikrofon.
    private func startRecognition() {
        guard let recognizer else { return }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition { req.requiresOnDeviceRecognition = true }
        box.set(req)
        generation += 1
        let gen = generation
        task = recognizer.recognitionTask(with: req) { [weak self] result, err in
            let best = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            let segmentDone = result?.speechRecognitionMetadata != nil
            let detail = err.map { ($0 as NSError).localizedDescription }
            Task { @MainActor in
                guard let self, gen == self.generation, self.state != .idle else { return }
                self.handle(best: best, final: final, segmentDone: segmentDone, error: detail)
            }
        }
    }

    private func handle(best: String?, final: Bool, segmentDone: Bool, error detail: String?) {
        if let best, !best.isEmpty {
            restarts = 0
            // Neues Segment, ohne dass das alte gemeldet wurde: Text ist plötzlich deutlich kürzer
            if !current.isEmpty, best.count + 8 < current.count, !current.hasPrefix(best) {
                commit(current)
            }
            current = best
            if segmentDone || final {
                commit(current)
                current = ""
            }
            updateText()
        }

        let ended = final || detail != nil
        guard ended else { return }

        if state == .finishing {
            deliver()
            return
        }
        // Läuft noch: Erkennung hat von sich aus aufgehört (Pause, Zeitlimit). Neu starten, Text bleibt.
        if let detail, committed.isEmpty, current.isEmpty, restarts >= 2 || detail.localizedCaseInsensitiveContains("dictation") {
            error = detail.localizedCaseInsensitiveContains("dictation are disabled")
                ? "Diktat ist aus: Systemeinstellungen > Tastatur > Diktat einschalten"
                : "Spracherkennung abgebrochen: \(detail)"
            teardown()
            return
        }
        if !current.isEmpty { commit(current); current = "" }
        restarts += 1
        guard restarts <= 20 else { deliver(); return }
        startRecognition()
    }

    private func commit(_ segment: String) {
        let s = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, committed.last != s else { return }
        committed.append(s)
    }

    private func updateText() {
        text = (committed + [current]).filter { !$0.isEmpty }.joined(separator: " ")
    }

    private func push(level: CGFloat) {
        guard state == .recording else { return }
        levels.removeFirst()
        levels.append(level)
    }

    private func stop() {
        guard state == .recording else { return }
        state = .finishing
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        box.endAudio()
        // Falls kein Endergebnis mehr kommt: nach 2 s mit dem bisherigen Stand einfügen
        let work = DispatchWorkItem { [weak self] in self?.deliver() }
        finishTimeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: work)
    }

    private func deliver() {
        guard state != .idle else { return }
        if !current.isEmpty { commit(current); current = "" }
        updateText()
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let insert = target
        teardown()
        if !t.isEmpty { insert?(t) }
    }

    private func teardown() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        finishTimeout?.cancel()
        finishTimeout = nil
        generation += 1 // alle noch ausstehenden Rückmeldungen ungültig
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        box.endAudio()
        box.set(nil)
        task?.cancel()
        task = nil
        target = nil
        state = .idle
    }
}

/// Wird vom Audio-Thread benutzt: hängt Puffer an die aktuelle Erkennung und berechnet den Pegel.
private final class AudioBox: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var counter = 0

    func set(_ r: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock(); request = r; lock.unlock()
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); let r = request; lock.unlock()
        r?.append(buffer)
    }

    func endAudio() {
        lock.lock(); let r = request; lock.unlock()
        r?.endAudio()
    }

    /// Pegel 0...1, nur jeden zweiten Puffer (reicht für die Anzeige).
    func level(of buffer: AVAudioPCMBuffer) -> CGFloat? {
        lock.lock(); counter += 1; let skip = counter % 2 == 0; lock.unlock()
        guard !skip, let data = buffer.floatChannelData?[0] else { return nil }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<n { sum += data[i] * data[i] }
        let rms = sqrt(sum / Float(n))
        let db = 20 * log10(max(rms, 1e-6)) // ca. -60 (still) bis 0
        return CGFloat(min(1, max(0, (db + 55) / 45)))
    }
}

/// Anzeige über dem Terminal, solange aufgenommen wird.
struct SpeechOverlay: View {
    @ObservedObject var speech = SpeechInput.shared
    @EnvironmentObject var store: Store

    var body: some View {
        if speech.isActive {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    Circle().fill(.red).frame(width: 9, height: 9)
                    Equalizer(levels: speech.levels, tint: store.theme.accentColor)
                        .frame(width: 230, height: 30)
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(Self.duration(ctx.date.timeIntervalSince(speech.startedAt)))
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Text(speech.state == .finishing ? "wird eingefügt …" : "↩ fertig · esc verwerfen")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !speech.text.isEmpty {
                    Text(speech.text)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .truncationMode(.head)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(width: 460)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.08)))
            .shadow(color: .black.opacity(0.3), radius: 16, y: 6)
            .padding(.bottom, 18)
        } else if let err = speech.error {
            Text(err)
                .font(.callout)
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, 18)
                .onTapGesture { speech.error = nil }
                .task {
                    try? await Task.sleep(for: .seconds(6))
                    speech.error = nil
                }
        }
    }

    static func duration(_ t: TimeInterval) -> String {
        let s = max(0, Int(t))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Balken-Equalizer aus den letzten Pegeln, neuester rechts.
struct Equalizer: View {
    let levels: [CGFloat]
    let tint: Color

    var body: some View {
        GeometryReader { geo in
            let n = max(levels.count, 1)
            let gap: CGFloat = 3
            let w = max(1, (geo.size.width - gap * CGFloat(n - 1)) / CGFloat(n))
            HStack(alignment: .center, spacing: gap) {
                ForEach(levels.indices, id: \.self) { i in
                    Capsule()
                        .fill(tint)
                        .frame(width: w, height: max(3, levels[i] * geo.size.height))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .animation(.linear(duration: 0.06), value: levels)
        }
    }
}
