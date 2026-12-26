#if os(iOS)
import AVFoundation
import SwiftUI
import UIKit
#if canImport(RetainwiseCore)
import RetainwiseCore
#endif

/// Voice notes for open questions, the same rules as the widget (docs/SDK.md, Voice notes):
/// the microphone is asked for only when the button is pressed and given back as soon as recording stops. The person
/// can play the recording, delete it or record again; it leaves the phone only when they send their answer
/// (`take()`, then `VoiceUploads`), and is deleted when they don't. The answer itself is text, `Voice note (0:12)`.
/// Without `NSMicrophoneUsageDescription` in Info.plist the button is not shown.
final class VoiceRecorder: NSObject, ObservableObject, AVAudioRecorderDelegate, AVAudioPlayerDelegate {
    enum Phase: Equatable { case idle, asking, recording, review, denied, unavailable }

    static let maxSeconds: Double = 120
    static let bars = 28

    /// iOS ends the app if it records without this key, so no key means no button.
    static var isAvailable: Bool {
        (Bundle.main.object(forInfoDictionaryKey: "NSMicrophoneUsageDescription") as? String)?.isEmpty == false
    }

    @Published private(set) var phase: Phase = .idle
    /// 0…1 per bar: the live level while recording (newest on the right), the whole recording in review.
    @Published private(set) var levels: [CGFloat] = Array(repeating: 0, count: VoiceRecorder.bars)
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var playing = false
    @Published private(set) var position: Double = 0
    @Published private(set) var message: String?
    private(set) var duration: Double = 0

    var strings: [String: String] = [:]

    var hasRecording: Bool { phase == .review && file != nil && duration >= 0.6 }
    var isBusy: Bool { phase == .asking || phase == .recording }

    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var file: URL?
    private var samples: [CGFloat] = []
    private var dead = false
    private var sessionActive = false
    private var previous: (AVAudioSession.Category, AVAudioSession.Mode, AVAudioSession.CategoryOptions)?

    override init() {
        super.init()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(background), name: UIApplication.didEnterBackgroundNotification, object: nil)
        nc.addObserver(self, selector: #selector(interrupted), name: AVAudioSession.interruptionNotification, object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        timer?.invalidate()
        recorder?.stop()
        player?.stop()
        if let f = file { try? FileManager.default.removeItem(at: f) }
    }

    private func t(_ k: String) -> String { strings[k] ?? Strings.resolve(locale: "en")[k] ?? k }

    // MARK: recording

    func start() {
        guard !dead, !isBusy else { return }
        discard()
        if VoiceRecorder.permission() == .denied {
            // iOS asks only once: after a no, only Settings can turn it back on.
            phase = .denied
            announce(t("vBlockedApp"))
            return
        }
        phase = .asking
        announce(t("vWait"))
        VoiceRecorder.requestPermission { [weak self] granted in
            DispatchQueue.main.async {
                guard let self = self, !self.dead, self.phase == .asking else { return }
                if granted {
                    self.begin()
                } else {
                    self.phase = .denied
                    self.announce(self.t("vBlockedApp"))
                }
            }
        }
    }

    private func begin() {
        let s = AVAudioSession.sharedInstance()
        do {
            previous = (s.category, s.mode, s.categoryOptions)
            try s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetooth])
            try s.setActive(true)
            sessionActive = true
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("retainwise-voice-\(UUID().uuidString).m4a")
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 22050,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 32000,
                AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
            ]
            let r = try AVAudioRecorder(url: url, settings: settings)
            r.delegate = self
            r.isMeteringEnabled = true
            file = url
            guard r.record(forDuration: VoiceRecorder.maxSeconds) else { throw CocoaError(.fileWriteUnknown) }
            recorder = r
            samples = []
            elapsed = 0
            levels = Array(repeating: 0, count: VoiceRecorder.bars)
            phase = .recording
            announce(t("vRec"))
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.meter() }
        } catch {
            fail()
        }
    }

    private func meter() {
        guard let r = recorder, phase == .recording else { return }
        r.updateMeters()
        let db = r.averagePower(forChannel: 0) // -160…0
        let amp = pow(10, Double(db) / 20)
        let level = CGFloat(min(1, sqrt(sqrt(amp)) * 1.2)) // perceptual-ish: quiet speech still shows
        samples.append(level)
        elapsed = r.currentTime
        let last = samples.suffix(VoiceRecorder.bars)
        levels = Array(repeating: 0, count: VoiceRecorder.bars - last.count) + last
    }

    /// Stop: the microphone is given back here.
    func stop() {
        guard phase == .recording, let r = recorder else { return }
        duration = min(VoiceRecorder.maxSeconds, r.currentTime)
        r.stop() // audioRecorderDidFinishRecording follows
    }

    func audioRecorderDidFinishRecording(_ r: AVAudioRecorder, successfully ok: Bool) {
        DispatchQueue.main.async { self.finished(ok) }
    }

    func audioRecorderEncodeErrorDidOccur(_ r: AVAudioRecorder, error: Error?) {
        DispatchQueue.main.async { self.fail() }
    }

    private func finished(_ ok: Bool) {
        guard !dead, phase == .recording else { return }
        timer?.invalidate()
        timer = nil
        let hitMax = duration == 0 // stopped by itself at the limit
        if hitMax { duration = elapsed >= VoiceRecorder.maxSeconds - 1 ? VoiceRecorder.maxSeconds : elapsed }
        if let f = file, let p = try? AVAudioPlayer(contentsOf: f), p.duration > 0 { duration = min(VoiceRecorder.maxSeconds, p.duration) }
        recorder = nil
        release()
        guard ok, file != nil, duration >= 0.6 else {
            discard()
            phase = .idle
            announce(t("vShort"))
            return
        }
        levels = summary()
        position = 0
        phase = .review
        let done = Strings.fill(t("vDone"), ["time": Strings.clock(duration)])
        announce(hitMax ? t("vMax") + " " + done : done)
    }

    private func fail() {
        timer?.invalidate()
        timer = nil
        recorder?.stop()
        recorder = nil
        release()
        discard()
        phase = .unavailable
        announce(t("vNone"))
    }

    /// Hands the recording over, to be sent with the answer: the file is no longer this recorder's to delete.
    func take() -> VoiceClip? {
        guard hasRecording, let f = file else { return nil }
        let peaks = summary(48).map { Int(($0 * 100).rounded()) }
        file = nil
        return VoiceClip(file: f, peaks: peaks)
    }

    /// The whole recording squeezed into the bars, scaled so a quiet voice still has a shape.
    private func summary(_ bars: Int = VoiceRecorder.bars) -> [CGFloat] {
        let n = samples.count
        guard n > 0 else { return Array(repeating: 0.1, count: bars) }
        var out: [CGFloat] = []
        for j in 0..<bars {
            let a = j * n / bars
            let b = max(a + 1, (j + 1) * n / bars)
            out.append(samples[a..<min(b, n)].max() ?? 0)
        }
        let top = max(0.0001, out.max() ?? 1)
        return out.map { $0 / top }
    }

    // MARK: playback

    func togglePlay() {
        guard phase == .review, let f = file else { return }
        if playing {
            player?.pause()
            playing = false
            timer?.invalidate()
            return
        }
        do {
            let s = AVAudioSession.sharedInstance()
            if previous == nil { previous = (s.category, s.mode, s.categoryOptions) }
            try s.setCategory(.playback, mode: .default)
            try s.setActive(true)
            sessionActive = true
            if player == nil {
                player = try AVAudioPlayer(contentsOf: f)
                player?.delegate = self
            }
            player?.play()
            playing = true
            timer?.invalidate()
            timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                guard let self = self, let p = self.player else { return }
                self.position = p.currentTime
            }
        } catch {
            playing = false
        }
    }

    func audioPlayerDidFinishPlaying(_ p: AVAudioPlayer, successfully flag: Bool) {
        DispatchQueue.main.async {
            self.timer?.invalidate()
            self.playing = false
            self.position = 0
            self.release()
        }
    }

    func delete() {
        discard()
        phase = .idle
        announce(t("vGone"))
    }

    // MARK: cleanup

    /// Drops the audio and gives the microphone back. Safe to call more than once.
    func destroy() {
        guard !dead else { return }
        dead = true
        timer?.invalidate()
        timer = nil
        recorder?.stop()
        recorder = nil
        discard()
        release()
    }

    private func discard() {
        player?.stop()
        player = nil
        playing = false
        position = 0
        if let f = file { try? FileManager.default.removeItem(at: f) }
        file = nil
        duration = 0
        samples = []
        levels = Array(repeating: 0, count: VoiceRecorder.bars)
    }

    /// Give the audio session back the way the app had it.
    private func release() {
        guard sessionActive else { return }
        sessionActive = false
        let s = AVAudioSession.sharedInstance()
        try? s.setActive(false, options: .notifyOthersOnDeactivation)
        if let p = previous { try? s.setCategory(p.0, mode: p.1, options: p.2) }
        previous = nil
    }

    @objc private func background() { if phase == .recording { stop() } } // never record in the background
    @objc private func interrupted() { if phase == .recording { stop() } }

    private func announce(_ s: String) {
        message = s
        UIAccessibility.post(notification: .announcement, argument: s)
    }

    // MARK: permission

    enum Permission { case undetermined, denied, granted }

    static func permission() -> Permission {
        if #available(iOS 17.0, *) {
            switch AVAudioApplication.shared.recordPermission {
            case .granted: return .granted
            case .denied: return .denied
            default: return .undetermined
            }
        }
        switch AVAudioSession.sharedInstance().recordPermission {
        case .granted: return .granted
        case .denied: return .denied
        default: return .undetermined
        }
    }

    static func requestPermission(_ done: @escaping (Bool) -> Void) {
        if #available(iOS 17.0, *) {
            AVAudioApplication.requestRecordPermission(completionHandler: done)
        } else {
            AVAudioSession.sharedInstance().requestRecordPermission(done)
        }
    }
}

/// The recorder under an open question: a "Record a voice note" pill, then a chat-app style bar.
struct VoiceNoteView: View {
    @ObservedObject var recorder: VoiceRecorder
    let theme: Theme
    let strings: [String: String]
    let org: String?

    private func t(_ k: String) -> String { strings[k] ?? k }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            switch recorder.phase {
            case .idle, .asking, .denied:
                Button(action: { recorder.start() }) {
                    HStack(spacing: 7) {
                        Image(systemName: "mic").foregroundColor(theme.accent).accessibilityHidden(true)
                        Text(t("vRecord")).font(theme.font(.subheadline, .medium))
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .overlay(Capsule().stroke(theme.line, lineWidth: 1))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(recorder.phase == .asking)
                .opacity(recorder.phase == .asking ? 0.6 : 1)
            case .recording:
                HStack(spacing: 8) {
                    Circle().fill(Color(red: 0.85, green: 0.18, blue: 0.13)).frame(width: 8, height: 8).padding(.leading, 8).accessibilityHidden(true)
                    Text(Strings.fill(t("vLeft"), ["time": Strings.clock(VoiceRecorder.maxSeconds - recorder.elapsed)]))
                        .font(theme.font(.caption).monospacedDigit())
                        .foregroundColor(VoiceRecorder.maxSeconds - recorder.elapsed <= 15 ? Color(red: 0.77, green: 0.2, blue: 0.04) : theme.fg)
                        .accessibilityHidden(true)
                    Waveform(levels: recorder.levels, progress: nil, theme: theme, live: true)
                    Button(action: { recorder.stop() }) {
                        Image(systemName: "stop.fill").foregroundColor(theme.bg)
                            .frame(width: 38, height: 38).background(Circle().fill(theme.fg))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(t("vStop"))
                }
                .padding(.horizontal, 4)
                .frame(minHeight: 50)
                .background(Capsule().fill(theme.sub))
                .accessibilityElement(children: .contain)
                .accessibilityLabel(t("vNote"))
            case .review:
                HStack(spacing: 8) {
                    Button(action: { recorder.togglePlay() }) {
                        Image(systemName: recorder.playing ? "pause.fill" : "play.fill").foregroundColor(theme.onAccent)
                            .frame(width: 38, height: 38).background(Circle().fill(theme.accent))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(recorder.playing ? t("vPause") : t("vPlay"))
                    Waveform(levels: recorder.levels, progress: recorder.duration > 0 ? recorder.position / recorder.duration : 0, theme: theme, live: false)
                    Text(Strings.clock(recorder.playing || recorder.position > 0 ? recorder.position : recorder.duration))
                        .font(theme.font(.caption).monospacedDigit())
                        .accessibilityHidden(true)
                    Button(action: { recorder.delete() }) {
                        Image(systemName: "trash").foregroundColor(theme.muted).frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(t("vDelete"))
                }
                .padding(.horizontal, 4)
                .frame(minHeight: 50)
                .background(Capsule().fill(theme.sub))
                .accessibilityElement(children: .contain)
                .accessibilityLabel(t("vNote"))
                Button(action: { recorder.start() }) {
                    Text(t("vAgain")).font(theme.font(.footnote, .medium)).underline().frame(minHeight: 44)
                }
                .buttonStyle(.plain)
            case .unavailable:
                EmptyView()
            }
            Text(note)
                .font(theme.font(.caption))
                .foregroundColor(recorder.phase == .denied ? theme.fg : theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { recorder.strings = strings }
    }

    private var note: String {
        switch recorder.phase {
        case .unavailable: return t("vNone")
        case .denied: return t("vBlockedApp")
        default:
            if let o = org, !o.isEmpty { return Strings.fill(t("vConsent"), ["org": o]) }
            return t("vConsentAny")
        }
    }
}

private struct Waveform: View {
    let levels: [CGFloat]
    let progress: Double?
    let theme: Theme
    let live: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(levels.indices, id: \.self) { j in
                let on = live || (progress.map { (Double(j) + 0.5) / Double(levels.count) <= $0 } ?? false)
                Capsule()
                    .fill(on ? theme.accent : theme.muted.opacity(0.4))
                    .frame(width: 3, height: 3 + 21 * max(0.08, min(1, levels[j])))
            }
        }
        .frame(maxWidth: .infinity, minHeight: 24)
        .accessibilityHidden(true)
    }
}
#endif
