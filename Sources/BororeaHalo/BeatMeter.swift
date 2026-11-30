import CoreAudio
import AudioToolbox
import Foundation
import Accelerate

/// Taps the music app's audio (Spotify or Music, whichever is playing; nothing else) with a
/// Core Audio process tap. Exposes pulse levels (0…1.4) for hits
/// in the bass / mids / treble, and 32 spectrum bands for the visualizers.
///
/// Everything Core Audio runs on its own queue: the first start can trigger macOS's audio
/// permission prompt, and that must never block the UI (it froze the Mac once).
final class BeatMeter {
    static let shared = BeatMeter()

    /// True once we've actually received audio, i.e. macOS permission was granted.
    static var granted: Bool {
        get { UserDefaults.standard.bool(forKey: "audioTapGranted") }
        set { UserDefaults.standard.set(newValue, forKey: "audioTapGranted") }
    }

    private let q = DispatchQueue(label: "com.bororea.halo.beatmeter")
    private var wanted = false
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private var running = false
    fileprivate var demoTimer: DispatchSourceTimer?
    private var sawAudio = false

    // Self-healing: a tap made before the user clicks Allow (or before Spotify restarts its
    // audio) can stay silent forever. If music plays but no sound arrives, rebuild it.
    private static func now() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1e9 }
    private var lastSound = BeatMeter.now()     // audio thread writes, queue q reads
    private var musicPlaying = false            // queue q only
    private var healGen = 0                     // queue q only: stops old check loops
    private var healWait = 6.0                  // queue q only: seconds of silence before a rebuild
    /// Debug (--test-dead-tap): the first tap delivers nothing, like one made before Allow.
    private var deadTap = devFlag("--test-dead-tap")

    /// Called by the player (main thread) when playback starts or stops.
    func setMusicPlaying(_ playing: Bool) {
        q.async {
            if playing && !self.musicPlaying { self.lastSound = Self.now() }   // give it a moment to start
            self.musicPlaying = playing
        }
    }

    private func scheduleHealthCheck(_ gen: Int) {
        q.asyncAfter(deadline: .now() + 2) { [self] in
            guard gen == healGen, running, wanted else { return }
            let quiet = Self.now() - lastSound
            if quiet < 2 { healWait = 6 }                                    // healthy again: reset back-off
            if musicPlaying && quiet > healWait {
                NSLog("BororeaHalo tap: no sound for \(Int(quiet)) s while music plays; rebuilding the tap")
                healWait = min(healWait * 2, 60)                             // don't thrash if it's genuinely silent
                stopLocked()
                deadTap = false
                startLocked()
                return
            }
            scheduleHealthCheck(gen)
        }
    }

    func start() { q.async { self.wanted = true; self.startLocked() } }
    func stop() { q.async { self.wanted = false; self.stopLocked() } }

    // Several features share one tap (Beat pulse, audio bars). Main thread only.
    private var users = Set<String>()
    private static let logUsers = devFlag("--log-halo")  // debug
    func acquire(_ id: String) {
        if Self.logUsers { NSLog("BororeaHalo tap: acquire \(id) (users before: \(users))") }
        if users.insert(id).inserted, users.count == 1 { start() }
    }
    func release(_ id: String) {
        if Self.logUsers { NSLog("BororeaHalo tap: release \(id) (users before: \(users))") }
        guard users.remove(id) != nil, users.isEmpty else { return }
        // Keep the tap open a little longer: building it again takes ~2 s on Bluetooth,
        // so quickly reopening full screen stays instant.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, self.users.isEmpty else { return }
            self.stop()
        }
    }

    /// Closes the audio device properly before the app quits, so macOS isn't left holding it
    /// (leftovers made the next start hang). Gives up after a second if Core Audio is stuck.
    func shutdown() {
        let done = DispatchSemaphore(value: 0)
        q.async { self.wanted = false; self.stopLocked(); done.signal() }
        _ = done.wait(timeout: .now() + 1)
    }

    // MARK: Spectrum (for the audio bars)

    static let bandCount = 32
    /// Band levels 0…1, low to high frequency. Raw pointer so the UI can read while audio writes.
    private let bandValues = BeatMeter.zeros(32)
    func band(_ i: Int) -> Float { bandValues[i] }

    /// Pulse level (0…1.4) driven by the given mix of bass / mids / treble hits.
    /// Each slider acts as a gain, and the strongest weighted range wins, so any range
    /// you turn up can trigger the pulse on its own.
    func pulse(_ mix: BandMix) -> Double {
        Double(max(mix.bass * beats[0], mix.mids * beats[1], mix.treble * beats[2]))
    }

    /// Ask for permission while the Mac is unlocked: start briefly so macOS shows its prompt.
    func requestPermission() {
        q.async {
            guard !self.running else { return }
            self.startLocked()
            self.q.asyncAfter(deadline: .now() + 5) { if !self.wanted { self.stopLocked() } }
        }
    }

    // MARK: - On queue `q` only

    /// One attempt at building the tap + private device, run off `q` so a stall can't
    /// block it. If the attempt is abandoned, it tears down whatever it built once it returns.
    private final class Attempt {
        let lock = NSLock()
        var tap = AudioObjectID(kAudioObjectUnknown)
        var agg = AudioObjectID(kAudioObjectUnknown)
        var proc: AudioDeviceIOProcID?
        var rate: Float = 48000
        var ok = false
        var abandoned = false
    }
    private var starting = false

    private func startLocked() {
        guard !running, !starting else { return }
        if LaunchOptions.demo { startDemoSignal(); return }
        let procs = Self.processObjects(bundlePrefix: target)
        if Self.logUsers { NSLog("BororeaHalo tap: start, \(target) audio objects \(procs)") }
        guard !procs.isEmpty else {
            // Spotify hasn't opened an audio stream yet; try again shortly.
            q.asyncAfter(deadline: .now() + 3) { if self.wanted { self.startLocked() } }
            return
        }

        starting = true
        let attempt = Attempt()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            self.build(attempt, procs: procs)
            done.signal()
        }
        // macOS can stall here (e.g. while it's still tidying up a just-closed device).
        // Give it 4 s, then abandon the attempt and try again rather than staying silent.
        if done.wait(timeout: .now() + 4) == .timedOut {
            attempt.lock.lock(); attempt.abandoned = true; attempt.lock.unlock()
            starting = false
            NSLog("BororeaHalo tap: setup stalled, retrying")
            q.asyncAfter(deadline: .now() + 2) { if self.wanted { self.startLocked() } }
            return
        }
        starting = false
        guard attempt.ok else { return }
        tapID = attempt.tap
        aggID = attempt.agg
        procID = attempt.proc
        sampleRate = attempt.rate
        running = true
        lastSound = Self.now()
        healGen += 1
        scheduleHealthCheck(healGen)
        if !wanted { stopLocked() }   // nobody needs it any more
    }

    /// Runs on a background thread.
    private func build(_ a: Attempt, procs: [AudioObjectID]) {
        func finish(_ success: Bool) {
            a.lock.lock()
            let abandoned = a.abandoned
            a.ok = success && !abandoned
            a.lock.unlock()
            if abandoned || !success { Self.teardown(tap: a.tap, agg: a.agg, proc: a.proc) }
            if Self.logUsers && abandoned { NSLog("BororeaHalo tap: late attempt finished, cleaned up") }
        }

        // PRIVACY: the tap only includes the music app's own audio processes (`procs`, matched
        // by bundle ID), never the microphone or other apps. Samples are analysed in memory as
        // they arrive (FFT → beat levels) and then overwritten; nothing is recorded or saved.
        let desc = CATapDescription(stereoMixdownOfProcesses: procs)
        desc.uuid = UUID()
        desc.muteBehavior = .unmuted
        desc.isPrivate = true
        desc.name = "\(Brand.name) beat tap"
        let tapStatus = AudioHardwareCreateProcessTap(desc, &a.tap)
        if Self.logUsers { NSLog("BororeaHalo tap: create tap status \(tapStatus)") }
        guard tapStatus == noErr else { NSLog("BororeaHalo: tap failed \(tapStatus)"); return finish(false) }

        // The private device is built from the tap alone. Attaching the real output (your
        // Bluetooth headphones) made setup take seconds and sometimes hang.
        let dict: [String: Any] = [
            kAudioAggregateDeviceNameKey: "\(Brand.name) Tap",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [] as [[String: Any]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapDriftCompensationKey: true,
                kAudioSubTapUIDKey: desc.uuid.uuidString
            ]]
        ]
        let aggStatus = AudioHardwareCreateAggregateDevice(dict as CFDictionary, &a.agg)
        if Self.logUsers { NSLog("BororeaHalo tap: aggregate status \(aggStatus)") }
        guard aggStatus == noErr else { return finish(false) }

        let status = AudioDeviceCreateIOProcIDWithBlock(&a.proc, a.agg, DispatchQueue(label: "com.bororea.halo.tap.io")) { [weak self] _, input, _, _, _ in
            self?.process(input)
        }
        if Self.logUsers { NSLog("BororeaHalo tap: io proc status \(status)") }
        guard status == noErr, let pid = a.proc else { return finish(false) }

        var rate = Float64(48000), size = UInt32(MemoryLayout<Float64>.size)
        var rateAddr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate,
                                                  mScope: kAudioObjectPropertyScopeGlobal,
                                                  mElement: kAudioObjectPropertyElementMain)
        if AudioObjectGetPropertyData(a.agg, &rateAddr, 0, nil, &size, &rate) == noErr, rate > 0 { a.rate = Float(rate) }
        let started = AudioDeviceStart(a.agg, pid)
        if Self.logUsers { NSLog("BororeaHalo tap: device start status \(started), rate \(a.rate)") }
        finish(started == noErr)
    }

    private static func teardown(tap: AudioObjectID, agg: AudioObjectID, proc: AudioDeviceIOProcID?) {
        if let proc, agg != kAudioObjectUnknown {
            AudioDeviceStop(agg, proc)
            AudioDeviceDestroyIOProcID(agg, proc)
        }
        if agg != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(agg) }
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
    }

    private func stopLocked() {
        demoTimer?.cancel(); demoTimer = nil
        healGen += 1
        Self.teardown(tap: tapID, agg: aggID, proc: procID)
        procID = nil
        aggID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
        running = false
        beats.update(repeating: 0, count: 3)
        bandValues.update(repeating: 0, count: Self.bandCount)
        slowAmp.update(repeating: 0, count: 3)
    }

    // MARK: - Audio thread

    /// Zeroed buffer, allocated once. Raw pointers so the UI can read while audio writes.
    private static func zeros(_ n: Int) -> UnsafeMutablePointer<Float> {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: n); p.initialize(repeating: 0, count: n); return p
    }

    private var silent = true
    // Hit detectors for bass / mids / treble (written here, read by the UI).
    private static let rangeEdges: [Float] = [40, 250, 4000, 12000]
    private let beats = BeatMeter.zeros(3)
    private let slowAmp = BeatMeter.zeros(3)
    private let rangeAmp = BeatMeter.zeros(3)
    // Auto mix (audio thread writes, UI/halo read): which ranges carry this song.
    private let activity = BeatMeter.zeros(3)      // average hit strength per range
    private let presence = BeatMeter.zeros(3)      // average (tilted) energy per range
    private let autoWeights: UnsafeMutablePointer<Float> = { let p = BeatMeter.zeros(3); p[1] = 1; return p }()
    private var sinceTrack: Double = 0
    private var sincePublish: Double = 0
    /// Music naturally has far more energy per frequency step in the bass than the treble;
    /// this evens that out so "presence" means "how prominent", not "how low".
    private static let presenceTilt: [Float] = [1, 3, 10]

    /// The mix Auto picked for the current song.
    var autoMix: BandMix { BandMix(bass: autoWeights[0], mids: autoWeights[1], treble: autoWeights[2]) }

    /// Called by the player when the track changes: learn the new song quickly.
    func noteTrackChange() { sinceTrack = 0 }

    /// The app whose audio is tapped (Spotify or Music). Only touched on queue `q`.
    private var target = "com.spotify.client"

    /// Switch to another app's audio; restarts the tap if it's running.
    func retarget(_ bundleID: String) {
        q.async {
            guard bundleID != self.target else { return }
            self.target = bundleID
            if self.running {
                self.stopLocked()
                self.startLocked()
            }
        }
    }

    // FFT state (audio thread only), allocated once so the audio thread never allocates.
    private static let fftN = 1024
    private var sampleRate: Float = 48000
    private let fftSetup = vDSP_create_fftsetup(10, FFTRadix(kFFTRadix2))!
    private let ring = UnsafeMutablePointer<Float>.allocate(capacity: 1024)
    private let work = UnsafeMutablePointer<Float>.allocate(capacity: 1024)
    private let hann: UnsafeMutablePointer<Float> = {
        let p = UnsafeMutablePointer<Float>.allocate(capacity: 1024)
        vDSP_hann_window(p, 1024, Int32(vDSP_HANN_NORM))
        return p
    }()
    private let re = UnsafeMutablePointer<Float>.allocate(capacity: 512)
    private let im = UnsafeMutablePointer<Float>.allocate(capacity: 512)
    private let mags = UnsafeMutablePointer<Float>.allocate(capacity: 512)
    private var ringPos = 0
    private var sinceFFT = 0
    private var peakDB: Float = -20
    private let dbBuf = UnsafeMutablePointer<Float>.allocate(capacity: 32)

    private func process(_ list: UnsafePointer<AudioBufferList>) {
        let abl = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        guard !deadTap, let first = abl.first, let d = first.mData else { return }
        // Mix to mono: interleaved channels in one buffer, or use the first of several buffers.
        let ch = max(Int(first.mNumberChannels), 1)
        let p = d.assumingMemoryBound(to: Float.self)
        let frames = Int(first.mDataByteSize) / MemoryLayout<Float>.size / ch
        guard frames > 0 else { return }

        var sum: Float = 0
        for f in 0..<frames {
            var x: Float = 0
            for c in 0..<ch { x += p[f * ch + c] }
            x /= Float(ch)
            if !x.isFinite { x = 0 }   // one bad sample would otherwise poison everything after it
            sum += x * x
            ring[ringPos] = x
            ringPos = (ringPos + 1) & (Self.fftN - 1)
            sinceFFT += 1
            if sinceFFT >= Self.fftN / 2 { sinceFFT = 0; spectrum() }   // ~94 per second
        }
        let rms = sqrt(sum / Float(frames))
        if rms > 0.0005 { lastSound = Self.now() }
        if !sawAudio, rms > 0.0005 {
            sawAudio = true
            if !LaunchOptions.demo { DispatchQueue.main.async { BeatMeter.granted = true } }
        }
        silent = rms <= 0.002   // paused / silence: the pulse fades out
    }

    /// Auto mix: score = activity (how often/hard the range hits) × √presence (how much of
    /// the song's energy it holds). The top range gets 1, the others their share (min 0.1).
    /// Learns a new song fast for ~6 s, then over ~10 s so it doesn't flip mid-song.
    private func updateAutoMix(hop: Double) {
        sinceTrack += hop
        sincePublish += hop
        if !silent {
            let k = Float(1 - exp(-hop / (sinceTrack < 6 ? 1.5 : 10)))
            var total: Float = 0
            for r in 0..<3 { total += rangeAmp[r] * Self.presenceTilt[r] }
            for r in 0..<3 {
                activity[r] += (beats[r] - activity[r]) * k
                let share = total > 1e-9 ? rangeAmp[r] * Self.presenceTilt[r] / total : 1.0 / 3
                presence[r] += (share - presence[r]) * k
            }
            // plain values, not an array: the audio thread must never allocate
            let s0 = activity[0] * sqrt(max(presence[0], 0))
            let s1 = activity[1] * sqrt(max(presence[1], 0))
            let s2 = activity[2] * sqrt(max(presence[2], 0))
            let top = max(s0, s1, s2)
            if top > 1e-5 {
                for r in 0..<3 {
                    let sc = r == 0 ? s0 : (r == 1 ? s1 : s2)
                    let w = max(pow(sc / top, 1.5), 0.1)   // lean into the lead range
                    autoWeights[r] = w.isFinite ? w : (r == 1 ? 1 : 0.1)
                }
            }
        }
        if sincePublish > 0.25, HaloAutoReadout.watchers > 0 {
            sincePublish = 0
            let mix = autoMix
            DispatchQueue.main.async { HaloAutoReadout.shared.mix = mix }
        }
    }

    /// 1024-point FFT of the latest audio, grouped into 32 log-spaced bands (~50 Hz – 12 kHz).
    private func spectrum() {
        let n = Self.fftN, half = n / 2
        let tail = n - ringPos
        work.update(from: ring + ringPos, count: tail)
        (work + tail).update(from: ring, count: ringPos)
        vDSP_vmul(work, 1, hann, 1, work, 1, vDSP_Length(n))
        var split = DSPSplitComplex(realp: re, imagp: im)
        work.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half)) }
        vDSP_fft_zrip(fftSetup, &split, 1, 10, FFTDirection(FFT_FORWARD))
        vDSP_zvmags(&split, 1, mags, 1, vDSP_Length(half))

        let count = Self.bandCount
        // Each band is at least one FFT bin wide so the low bars don't just copy each other.
        let lastBin = min(half - 1, Int(12000 * Float(n) / sampleRate))
        var prevEdge = 1
        var frameMax: Float = -120
        let db = dbBuf
        for b in 0..<count {
            let k0 = prevEdge
            let ideal = Int((pow(Float(lastBin), Float(b + 1) / Float(count))).rounded())
            let k1 = min(lastBin, max(k0 + 1, ideal))
            prevEdge = k1
            var acc: Float = 0
            for k in k0..<k1 { acc += mags[k] }
            // tilt so treble isn't always tiny next to bass
            let v = 10 * log10(acc / Float(max(k1 - k0, 1)) + 1e-12) + Float(b) * 0.7
            db[b] = v
            frameMax = max(frameMax, v)
        }
        // Hits per range: bass (40–250 Hz), mids (250 Hz–4 kHz), treble (4–12 kHz), each
        // its energy jumping above its own recent average. Runs ~94 times a second.
        for r in 0..<3 {
            let m0 = max(1, Int(Self.rangeEdges[r] * Float(n) / sampleRate))
            let m1 = min(half - 1, max(m0 + 1, Int(Self.rangeEdges[r + 1] * Float(n) / sampleRate)))
            var e: Float = 0
            vDSP_sve(mags + m0, 1, &e, vDSP_Length(m1 - m0))
            let amp = sqrt(e / Float(m1 - m0))
            var b = beats[r]
            if silent {
                b *= 0.9
            } else {
                if slowAmp[r] < 1e-9 { slowAmp[r] = amp }               // seed: no false hit at start
                slowAmp[r] = slowAmp[r] * 0.982 + amp * 0.018           // ~0.6 s memory
                let spike = max(0, amp / max(slowAmp[r], 1e-9) - 1.08) * 2.8
                b = spike > b ? min(spike, 1.4) : b * 0.91              // instant hit, quick fade
            }
            beats[r] = b.isFinite ? b : 0
            if !slowAmp[r].isFinite { slowAmp[r] = 0 }
            rangeAmp[r] = amp.isFinite ? amp : 0
        }
        updateAutoMix(hop: Double(half) / Double(sampleRate))

        if !peakDB.isFinite { peakDB = -20 }
        peakDB = max(frameMax.isFinite ? frameMax : -120, peakDB - 0.12)   // slowly adapting loudness reference
        let range: Float = 34
        for b in 0..<count {
            var norm = min(max((db[b] - (peakDB - range)) / range, 0), 1)
            norm = pow(norm, 1.6)                 // keep quiet bands low so peaks stand out
            let old = bandValues[b].isFinite ? bandValues[b] : 0
            let v = norm > old ? old * 0.2 + norm * 0.8 : old * 0.85 + norm * 0.15
            bandValues[b] = v.isFinite ? v : 0
        }
    }

    // MARK: - Helpers

    /// Audio process objects belonging to the app being listened to (and its helpers).
    private static func processObjects(bundlePrefix: String) -> [AudioObjectID] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.filter { id in
            var a = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID,
                                               mScope: kAudioObjectPropertyScopeGlobal,
                                               mElement: kAudioObjectPropertyElementMain)
            var bid: Unmanaged<CFString>?
            var s = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            guard AudioObjectGetPropertyData(id, &a, 0, nil, &s, &bid) == noErr, let bid else { return false }
            // The app itself or its helpers (com.spotify.client.helper…), but not other apps
            // that merely start with the same letters (com.apple.MusicRecognition…).
            let b = bid.takeRetainedValue() as String
            return b == bundlePrefix || b.hasPrefix(bundlePrefix + ".")
        }
    }
}

/// If the UI thread stops responding, crash on purpose so the full-screen window can't trap the user.
/// The login item relaunches the app afterwards.
enum Watchdog {
    // Uptime, not wall-clock time: a clock change or waking from sleep can't fake a hang.
    private static var lastPong = ProcessInfo.processInfo.systemUptime
    private static let lock = NSLock()

    static func start() {
        let t = Thread {
            while true {
                Thread.sleep(forTimeInterval: 1)
                // Common modes, not DispatchQueue.main: the main queue isn't served while a
                // dialog (NSAlert) runs modally, so a user reading one looked like a hang.
                let main = CFRunLoopGetMain()
                CFRunLoopPerformBlock(main, CFRunLoopMode.commonModes.rawValue) {
                    lock.lock(); lastPong = ProcessInfo.processInfo.systemUptime; lock.unlock()
                }
                CFRunLoopWakeUp(main)
                lock.lock(); let gap = ProcessInfo.processInfo.systemUptime - lastPong; lock.unlock()
                if gap > 5 {
                    NSLog("BororeaHalo: main thread hung for \(gap)s — quitting to free the screen")
                    abort()
                }
            }
        }
        t.qualityOfService = .userInteractive
        t.start()
    }
}

// MARK: - Demo mode (--demo): simulated music instead of the audio tap

extension BeatMeter {
    /// Feeds a generated beat (kick, snare, hi-hat and a soft chord at 118 bpm) through the
    /// same analysis as real audio, so the halo, bars and pulse move naturally in demo footage.
    /// No sound is played or recorded; nothing touches the audio hardware.
    fileprivate func startDemoSignal() {
        let rate: Float = 48000, chunk = 960                       // 20 ms per tick
        sampleRate = rate
        let buf = UnsafeMutablePointer<Float>.allocate(capacity: chunk)
        var n = 0                                                   // sample counter
        var noiseSeed: UInt32 = 12345
        func noise() -> Float { noiseSeed = noiseSeed &* 1664525 &+ 1013904223; return Float(noiseSeed >> 8) / Float(1 << 24) * 2 - 1 }
        var generation = -1
        let t = DispatchSource.makeTimerSource(queue: q)
        t.schedule(deadline: .now(), repeating: .milliseconds(20), leeway: .milliseconds(2))
        t.setEventHandler { [weak self] in
            guard let self else { return }
            // Each demo song has its own tempo and sound; a new song starts its beat from the top.
            let song = DemoPlaylist.beat
            if DemoPlaylist.generation != generation { generation = DemoPlaylist.generation; n = 0 }
            let beat = Int(rate * 60 / song.bpm)
            let hatStep = max(beat / max(song.hatsPerBeat, 1), 1)
            for i in 0..<chunk {
                let s = n + i
                let inBeat = s % beat, bar = (s / beat) % 4
                let tb = Float(inBeat) / rate                          // seconds since the beat
                let kickHere = song.fourOnTheFloor || bar == 0 || bar == 2 || (bar == 3 && inBeat > beat / 2)
                let kt = song.fourOnTheFloor || bar != 3 ? tb : Float(inBeat - beat / 2) / rate
                let kick = kickHere ? sin(2 * .pi * (50 + 60 * exp(-kt * 30)) * kt) * exp(-kt * 7) * song.kick : 0
                let snare = (bar == 1 || bar == 3) ? noise() * exp(-tb * 18) * song.snare : 0
                let th = Float(s % hatStep) / rate
                let hat = noise() * exp(-th * 60) * song.hat
                let ts = Float(s) / rate
                let swell = 0.5 + 0.5 * sin(2 * .pi * ts / 8)
                var pad: Float = 0
                for f in song.chord { pad += sin(2 * .pi * f * ts) }
                pad *= song.pad * swell
                let bass = kickHere ? sin(2 * .pi * (45 + 15 * exp(-kt * 4)) * kt) * exp(-kt * 2.2) * song.bass : 0
                let stab = (Float((s + beat / 2) % beat) / rate)
                let guitar = song.guitar > 0
                    ? (sin(2 * .pi * 110 * ts) > 0 ? 1 : -1) * (0.6 + 0.4 * noise()) * exp(-stab * 5) * song.guitar : 0
                buf[i] = kick + snare + hat + pad + bass + guitar
            }
            n += chunk
            var abl = AudioBufferList(mNumberBuffers: 1,
                                      mBuffers: AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(chunk * 4), mData: buf))
            withUnsafePointer(to: &abl) { self.process($0) }
        }
        demoTimer = t
        running = true
        t.resume()
    }
}
