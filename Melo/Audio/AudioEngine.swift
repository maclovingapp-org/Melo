import Foundation
import AVFoundation
import AudioToolbox
import CoreAudio
import os

struct AudioMeterLevels: Equatable, Sendable {
    var low: Float = 0
    var mid: Float = 0
    var high: Float = 0
    static let zero = AudioMeterLevels()

    var peak: Float { max(low, max(mid, high)) }
}

final class AudioEngine: @unchecked Sendable {
    private let decodeQueue = DispatchQueue(label: "com.meloplayer.audio.decode", qos: .userInitiated)

    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    private let preEQMixer = AVAudioMixerNode()
    private let midiSynth: AVAudioUnitMIDIInstrument
    private let eqUnit = AVAudioUnitEQ(numberOfBands: 10)
    private let meterLock = OSAllocatedUnfairLock(initialState: AudioMeterLevels.zero)
    private let spectrumLock = OSAllocatedUnfairLock(initialState: SpectrumAnalyzer.silence)
    private var meterTapInstalled = false

    private let renderSampleRate: Double = 48_000
    private let chunkFrameCount: AVAudioFrameCount = 4096
    private let targetBufferedChunks: Int = 5
    private let renderFormat: AVAudioFormat

    private var decoder: OpaquePointer?
    private var midiSequencer: AVAudioSequencer?
    private var midiFinishTimer: DispatchSourceTimer?
    private var isMIDIActive: Bool = false
    private var generation: UInt64 = 0
    private var buffersInFlight: Int = 0
    private var eofReached: Bool = false
    private var baseSeekTime: TimeInterval = 0
    private var cachedPausedTime: TimeInterval = 0
    /// Last position read while playing. The player node can't report one once a device change stops the engine.
    private var lastPlayingTime: TimeInterval?
    private var currentDuration: TimeInterval = 0
    private var isEngineRunning: Bool = false
    private var isPlayingState: Bool = false
    private var currentTrackURL: URL?
    private var configObserver: NSObjectProtocol?
    /// Counts requests to rest, so playing again cancels the last one.
    private var restRequest: UInt64 = 0
    private static let restDelay: TimeInterval = 1

    /// The last known position. The main thread reads it many times a second and must never wait for `decodeQueue`,
    /// which can be busy opening a file on a slow drive.
    private struct Position {
        var time: TimeInterval = 0
        /// Changes when another position is on its way, so an older reading can't replace it.
        var epoch: UInt64 = 0
        var isRefreshing = false
    }
    private let positionLock = OSAllocatedUnfairLock(initialState: Position())

    private var volumeValue: Float = 0.85
    private var isMutedValue: Bool = false

    /// Called on main actor when a track plays cleanly to its natural end.
    var onTrackFinished: (@Sendable () -> Void)?
    /// Called on main actor if decoding fails to open a file.
    var onError: (@Sendable (String) -> Void)?

    /// Without the Mac's audio device: `offlineClock` renders by hand, about as fast as real time.
    private let isOffline: Bool
    private var offlineClock: DispatchSourceTimer?

    /// Unit tests never open the audio device.
    init(offline: Bool = MeloRuntime.isRunningTests) {
        isOffline = offline
        melo_ffmpeg_init()
        self.renderFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!
        let dlsDesc = AudioComponentDescription(
            componentType: kAudioUnitType_MusicDevice,
            componentSubType: kAudioUnitSubType_DLSSynth,
            componentManufacturer: kAudioUnitManufacturer_Apple,
            componentFlags: 0,
            componentFlagsMask: 0
        )
        self.midiSynth = AVAudioUnitMIDIInstrument(audioComponentDescription: dlsDesc)
        configureGraph()
        observeConfigurationChanges()
    }

    deinit {
        offlineClock?.cancel()
        if let obs = configObserver {
            NotificationCenter.default.removeObserver(obs)
        }
        // Nothing else can be using the engine by now. Waiting for decodeQueue here would deadlock when one of
        // its own blocks drops the last reference.
        if meterTapInstalled {
            eqUnit.removeTap(onBus: 0)
        }
        stopMIDIOnQueue()
        playerNode.stop()
        engine.stop()
        if let decoder {
            melo_decoder_close(decoder)
        }
    }

    private func renderOffline() {
        guard engine.isRunning,
              let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: 1024) else { return }
        _ = try? engine.renderOffline(1024, to: buffer)
    }

    private func configureGraph() {
        if isOffline {
            try? engine.enableManualRenderingMode(.offline, format: renderFormat, maximumFrameCount: 1024)
            let clock = DispatchSource.makeTimerSource(queue: decodeQueue)
            clock.schedule(deadline: .now(), repeating: 1024 / renderSampleRate)
            clock.setEventHandler { [weak self] in self?.renderOffline() }
            clock.resume()
            offlineClock = clock
        }
        engine.attach(playerNode)
        engine.attach(midiSynth)
        engine.attach(preEQMixer)
        engine.attach(eqUnit)

        // Configure 10-band parametric EQ matching EQPreset.frequencies
        for (idx, freq) in EQPreset.frequencies.enumerated() where idx < eqUnit.bands.count {
            let band = eqUnit.bands[idx]
            band.filterType = .parametric
            band.frequency = freq
            band.bandwidth = 1.0
            band.gain = 0.0
            band.bypass = false
        }
        eqUnit.bypass = false
        eqUnit.globalGain = 0.0

        engine.connect(playerNode, to: preEQMixer, format: renderFormat)
        engine.connect(midiSynth, to: preEQMixer, format: renderFormat)
        engine.connect(preEQMixer, to: eqUnit, format: renderFormat)
        engine.connect(eqUnit, to: engine.mainMixerNode, format: renderFormat)
        engine.mainMixerNode.outputVolume = volumeValue

        if let bankURL = MIDIFileSupport.defaultSoundBankURL() {
            var cfURL = bankURL as CFURL
            AudioUnitSetProperty(
                midiSynth.audioUnit,
                kMusicDeviceProperty_SoundBankURL,
                kAudioUnitScope_Global,
                0,
                &cfURL,
                UInt32(MemoryLayout<CFURL>.size)
            )
        }

        midiSequencer = AVAudioSequencer(audioEngine: engine)
        installMeterTap()
        engine.prepare()
    }

    /// Taps the post-EQ bus for the row indicator's 3-band energy and the display's spectrum.
    private func installMeterTap() {
        guard !meterTapInstalled else { return }
        meterTapInstalled = true
        let lock = meterLock
        let spectrumLock = spectrumLock
        let analyzer = SpectrumAnalyzer(sampleRate: renderSampleRate)
        eqUnit.installTap(onBus: 0, bufferSize: 1024, format: renderFormat) { buffer, _ in
            guard let channels = buffer.floatChannelData else { return }
            let frameCount = Int(buffer.frameLength)
            guard frameCount > 0 else { return }
            let left = channels[0]
            let right = buffer.format.channelCount > 1 ? channels[1] : channels[0]

            let bands = analyzer.process(left: left, right: right, count: frameCount)
            spectrumLock.withLock { $0 = bands }

            // Fast single-pole crossover splits (~280 Hz low, ~2.8 kHz high) at 48 kHz
            let alphaLow: Float = 0.036
            let alphaHigh: Float = 0.30
            var lpLow: Float = 0
            var lpMid: Float = 0
            var sumLow: Float = 0
            var sumMid: Float = 0
            var sumHigh: Float = 0

            // Stride by 2 samples for ultra-low CPU (<3µs per buffer)
            var i = 0
            var count: Float = 0
            while i < frameCount {
                let x = 0.5 * (left[i] + right[i])
                lpLow += alphaLow * (x - lpLow)
                lpMid += alphaHigh * (x - lpMid)
                let low = lpLow
                let mid = lpMid - lpLow
                let high = x - lpMid
                sumLow += low * low
                sumMid += mid * mid
                sumHigh += high * high
                count += 1
                i += 2
            }

            guard count > 0 else { return }
            func normalize(_ rmsSq: Float, boost: Float) -> Float {
                let rms = sqrtf(rmsSq / count) * boost
                // Gentle perceptual curve from -48 dB .. 0 dB
                let db = 20.0 * log10f(max(rms, 0.0001))
                return max(0, min(1, (db + 46.0) / 42.0))
            }

            let targetLow = normalize(sumLow, boost: 1.55)
            let targetMid = normalize(sumMid, boost: 1.85)
            let targetHigh = normalize(sumHigh, boost: 2.35)
            lock.withLock { state in
                func smooth(_ current: Float, _ target: Float) -> Float {
                    let coeff: Float = target > current ? 0.55 : 0.24
                    return current + coeff * (target - current)
                }
                state.low = smooth(state.low, targetLow)
                state.mid = smooth(state.mid, targetMid)
                state.high = smooth(state.high, targetHigh)
            }
        }
    }

    func resetMeterLevels() {
        meterLock.withLock { $0 = .zero }
        spectrumLock.withLock { $0 = SpectrumAnalyzer.silence }
    }

    /// Latest frequency band levels [0...1], bass first.
    func currentSpectrum() -> [Float] {
        spectrumLock.withLock { $0 }
    }

    /// Snapshot of live 3-band audio energy [0...1].
    func currentAudioLevels() -> AudioMeterLevels {
        meterLock.withLock { $0 }
    }

    private func observeConfigurationChanges() {
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { [weak self] _ in
            guard let self else { return }
            self.decodeQueue.async {
                self.handleConfigurationChangeOnQueue()
            }
        }
    }

    private func handleConfigurationChangeOnQueue() {
        let wasPlaying = isPlayingState
        let resumeTime = computeCurrentTimeOnQueue()
        isEngineRunning = false

        guard currentTrackURL != nil else { return }
        do {
            if wasPlaying { try startEngineIfNeededOnQueue() }
            if isMIDIActive {
                reseekMIDIOnQueue(to: resumeTime, startPlaying: wasPlaying)
            } else if wasPlaying {
                // Re-prime cleanly from exact time after hardware device route change
                reseekAndPrimeOnQueue(to: resumeTime, startPlaying: true)
            } else if decoder != nil {
                reseekAndPrimeOnQueue(to: resumeTime, startPlaying: false)
            }
        } catch {
            isPlayingState = false
            let cb = onError
            let msg = error.localizedDescription
            Task { @MainActor in cb?(msg) }
        }
    }

    private func startEngineIfNeededOnQueue() throws {
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
        isEngineRunning = true
    }

    /// Lets the audio device go a moment after playback ends. A running engine keeps it, and the Mac, awake.
    private func restWhenIdleOnQueue() {
        restRequest &+= 1
        let request = restRequest
        decodeQueue.asyncAfter(deadline: .now() + Self.restDelay) { [weak self] in
            guard let self, self.restRequest == request, !self.isPlayingState, self.engine.isRunning else { return }
            self.engine.pause()
            self.isEngineRunning = false
        }
    }

    /// Whether the audio engine is running, for tests.
    var isHoldingAudioDevice: Bool { decodeQueue.sync { engine.isRunning } }

    // MARK: - MIDI Helpers (decodeQueue only)

    private func silenceMIDISynthOnQueue() {
        // All Notes Off would wait for the next stretch of sound, and silence the notes a file starts with.
        midiSynth.reset()
    }

    private func stopMIDIFinishTimerOnQueue() {
        midiFinishTimer?.cancel()
        midiFinishTimer = nil
    }

    private func stopMIDIOnQueue() {
        midiSequencer?.stop()
        stopMIDIFinishTimerOnQueue()
        silenceMIDISynthOnQueue()
        isMIDIActive = false
    }

    private func startMIDIFinishTimerOnQueue(for gen: UInt64) {
        stopMIDIFinishTimerOnQueue()
        let timer = DispatchSource.makeTimerSource(queue: decodeQueue)
        timer.schedule(deadline: .now() + 0.1, repeating: 0.1)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            guard self.generation == gen, self.isMIDIActive, self.isPlayingState else { return }
            let pos = self.midiSequencer?.currentPositionInSeconds ?? 0
            if self.currentDuration > 0 && pos >= self.currentDuration + 0.35 {
                self.midiSequencer?.stop()
                self.stopMIDIFinishTimerOnQueue()
                self.silenceMIDISynthOnQueue()
                self.resetMeterLevels()
                self.isPlayingState = false
                self.restWhenIdleOnQueue()
                let cb = self.onTrackFinished
                Task { @MainActor in cb?() }
            }
        }
        midiFinishTimer = timer
        timer.resume()
    }

    private func reseekMIDIOnQueue(to seconds: TimeInterval, startPlaying: Bool) {
        guard isMIDIActive, let seq = midiSequencer else { return }
        generation &+= 1
        let gen = generation

        seq.stop()
        stopMIDIFinishTimerOnQueue()
        silenceMIDISynthOnQueue()

        let target = max(0, min(currentDuration, seconds))
        seq.currentPositionInSeconds = target
        baseSeekTime = target
        cachedPausedTime = target

        if startPlaying {
            do {
                try startEngineIfNeededOnQueue()
                seq.prepareToPlay()
                try seq.start()
                isPlayingState = true
                startMIDIFinishTimerOnQueue(for: gen)
            } catch {
                isPlayingState = false
            }
        } else {
            isPlayingState = false
            restWhenIdleOnQueue()
        }
    }

    // MARK: - Playback API

    func loadAndPlay(url: URL, startTime: TimeInterval = 0, autoPlay: Bool = true) {
        expectPosition(max(0, startTime))
        decodeQueue.async { [weak self] in
            guard let self else { return }
            self.generation &+= 1
            let gen = self.generation

            self.playerNode.stop()
            self.stopMIDIOnQueue()
            if let old = self.decoder {
                melo_decoder_close(old)
                self.decoder = nil
            }

            self.buffersInFlight = 0
            self.eofReached = false
            self.baseSeekTime = max(0, startTime)
            self.cachedPausedTime = max(0, startTime)
            self.lastPlayingTime = nil
            self.currentTrackURL = url

            if MIDIFileSupport.isMIDIFile(url) {
                guard let smfData = MIDIFileSupport.extractSMFData(from: url) else {
                    self.isPlayingState = false
                    let cb = self.onError
                    Task { @MainActor in cb?("Unable to open MIDI file") }
                    return
                }

                let seq = self.midiSequencer ?? AVAudioSequencer(audioEngine: self.engine)
                self.midiSequencer = seq

                do {
                    try seq.load(from: smfData, options: [])
                } catch {
                    self.isPlayingState = false
                    let cb = self.onError
                    let msg = error.localizedDescription
                    Task { @MainActor in cb?(msg.isEmpty ? "Unable to open MIDI file" : msg) }
                    return
                }

                for track in seq.tracks {
                    track.destinationAudioUnit = self.midiSynth
                }

                let dur = max(0.1, seq.tracks.map(\.lengthInSeconds).max() ?? 0)
                let clamped = min(max(0, startTime), dur)
                self.isMIDIActive = true
                self.currentDuration = dur
                self.baseSeekTime = clamped
                self.cachedPausedTime = clamped

                do {
                    seq.currentPositionInSeconds = clamped
                    if autoPlay {
                        try self.startEngineIfNeededOnQueue()
                        seq.prepareToPlay()
                        try seq.start()
                        self.isPlayingState = true
                        self.startMIDIFinishTimerOnQueue(for: gen)
                    } else {
                        self.isPlayingState = false
                    }
                } catch {
                    self.isPlayingState = false
                    let cb = self.onError
                    let msg = error.localizedDescription
                    Task { @MainActor in cb?(msg) }
                }
                return
            }

            self.isMIDIActive = false

            var errBuf = [CChar](repeating: 0, count: 256)
            let dec = url.path.withCString { cPath in
                melo_decoder_open(cPath, Int32(self.renderSampleRate), &errBuf, errBuf.count)
            }

            guard let dec else {
                let errMsg = String(cString: errBuf)
                self.isPlayingState = false
                let cb = self.onError
                Task { @MainActor in
                    cb?(errMsg.isEmpty ? "Unable to open audio file" : errMsg)
                }
                return
            }

            self.decoder = dec
            self.currentDuration = melo_decoder_duration(dec)

            if startTime > 0.05 {
                var actual: Double = startTime
                melo_decoder_seek(dec, startTime, &actual)
                self.baseSeekTime = actual
                self.cachedPausedTime = actual
            }

            do {
                if autoPlay { try self.startEngineIfNeededOnQueue() }
            } catch {
                self.isPlayingState = false
                let cb = self.onError
                let msg = error.localizedDescription
                Task { @MainActor in cb?(msg) }
                return
            }

            self.pumpBuffersOnQueue(for: gen)

            if autoPlay {
                self.playerNode.play()
                self.isPlayingState = true
            } else {
                self.isPlayingState = false
            }
        }
    }

    func play() {
        decodeQueue.async { [weak self] in
            guard let self else { return }
            if self.isMIDIActive, let seq = self.midiSequencer {
                do {
                    try self.startEngineIfNeededOnQueue()
                    seq.currentPositionInSeconds = self.cachedPausedTime
                    seq.prepareToPlay()
                    try seq.start()
                    self.isPlayingState = true
                    self.startMIDIFinishTimerOnQueue(for: self.generation)
                } catch {
                    let cb = self.onError
                    let msg = error.localizedDescription
                    Task { @MainActor in cb?(msg) }
                }
                return
            }
            guard self.decoder != nil else { return }
            do {
                try self.startEngineIfNeededOnQueue()
                self.playerNode.play()
                self.isPlayingState = true
            } catch {
                let cb = self.onError
                let msg = error.localizedDescription
                Task { @MainActor in cb?(msg) }
            }
        }
    }

    func pause() {
        decodeQueue.async { [weak self] in
            guard let self else { return }
            self.cachedPausedTime = self.computeCurrentTimeOnQueue()
            if self.isMIDIActive {
                self.midiSequencer?.stop()
                self.stopMIDIFinishTimerOnQueue()
                self.silenceMIDISynthOnQueue()
            } else {
                self.playerNode.pause()
            }
            self.isPlayingState = false
            self.restWhenIdleOnQueue()
            self.resetMeterLevels()
        }
    }

    func stop() {
        expectPosition(0)
        decodeQueue.async { [weak self] in
            guard let self else { return }
            self.generation &+= 1
            self.playerNode.stop()
            self.stopMIDIOnQueue()
            if let old = self.decoder {
                melo_decoder_close(old)
                self.decoder = nil
            }
            self.buffersInFlight = 0
            self.eofReached = false
            self.baseSeekTime = 0
            self.cachedPausedTime = 0
            self.currentDuration = 0
            self.currentTrackURL = nil
            self.isPlayingState = false
            self.restWhenIdleOnQueue()
            self.resetMeterLevels()
        }
    }

    func seek(to seconds: TimeInterval) {
        expectPosition(max(0, seconds))
        decodeQueue.async { [weak self] in
            guard let self else { return }
            let shouldResume = self.isPlayingState
            if self.isMIDIActive {
                self.reseekMIDIOnQueue(to: seconds, startPlaying: shouldResume)
                return
            }
            guard self.decoder != nil else { return }
            self.reseekAndPrimeOnQueue(to: seconds, startPlaying: shouldResume)
        }
    }

    private func reseekAndPrimeOnQueue(to seconds: TimeInterval, startPlaying: Bool) {
        guard let dec = decoder else { return }
        generation &+= 1
        let gen = generation

        playerNode.stop()
        buffersInFlight = 0
        eofReached = false

        var actual: Double = max(0, seconds)
        _ = melo_decoder_seek(dec, max(0, seconds), &actual)
        baseSeekTime = actual
        cachedPausedTime = actual
        lastPlayingTime = nil

        pumpBuffersOnQueue(for: gen)
        if startPlaying {
            do {
                try startEngineIfNeededOnQueue()
                playerNode.play()
                isPlayingState = true
            } catch {
                isPlayingState = false
            }
        } else {
            isPlayingState = false
            restWhenIdleOnQueue()
        }
    }

    /// The playback position in seconds, as of the last call. Never waits; each call has the next one read in the background.
    func currentTime() -> TimeInterval {
        let (time, epoch) = positionLock.withLock { position -> (TimeInterval, UInt64?) in
            guard !position.isRefreshing else { return (position.time, nil) }
            position.isRefreshing = true
            return (position.time, position.epoch)
        }
        guard let epoch else { return time }
        decodeQueue.async { [weak self] in
            guard let self else { return }
            let now = self.computeCurrentTimeOnQueue()
            self.positionLock.withLock { position in
                guard position.epoch == epoch else { return }
                position.time = now
                position.isRefreshing = false
            }
        }
        return time
    }

    private func expectPosition(_ time: TimeInterval) {
        positionLock.withLock { position in
            position.time = time
            position.epoch &+= 1
            position.isRefreshing = false
        }
    }

    private func computeCurrentTimeOnQueue() -> TimeInterval {
        if isMIDIActive {
            guard isPlayingState else { return cachedPausedTime }
            let pos = max(0, midiSequencer?.currentPositionInSeconds ?? cachedPausedTime)
            return currentDuration > 0 ? min(pos, currentDuration) : pos
        }
        guard decoder != nil else { return 0 }
        if !isPlayingState {
            return cachedPausedTime
        }
        guard let nodeTime = playerNode.lastRenderTime,
              nodeTime.isSampleTimeValid,
              let playerTime = playerNode.playerTime(forNodeTime: nodeTime),
              playerTime.sampleRate > 0 else {
            return max(baseSeekTime, lastPlayingTime ?? 0)
        }
        let elapsed = Double(playerTime.sampleTime) / playerTime.sampleRate
        let raw = max(0, baseSeekTime + elapsed)
        let position = currentDuration > 0 ? min(raw, currentDuration) : raw
        lastPlayingTime = position
        return position
    }

    // MARK: - Volume, EQ, and Output Device

    func setVolume(_ volume: Float) {
        let clamped = max(0, min(1, volume))
        decodeQueue.async { [weak self] in
            guard let self else { return }
            self.volumeValue = clamped
            self.engine.mainMixerNode.outputVolume = self.isMutedValue ? 0 : clamped
        }
    }

    func setMuted(_ muted: Bool) {
        decodeQueue.async { [weak self] in
            guard let self else { return }
            self.isMutedValue = muted
            self.engine.mainMixerNode.outputVolume = muted ? 0 : self.volumeValue
        }
    }

    func applyEQ(enabled: Bool, preamp: Float, gains: [Float]) {
        decodeQueue.async { [weak self] in
            guard let self else { return }
            self.eqUnit.bypass = !enabled
            self.eqUnit.globalGain = max(-12, min(12, preamp))
            for idx in 0..<min(gains.count, self.eqUnit.bands.count) {
                self.eqUnit.bands[idx].gain = max(-12, min(12, gains[idx]))
            }
        }
    }

    func setOutputDevice(_ deviceID: AudioDeviceID?) {
        decodeQueue.async { [weak self] in
            guard let self else { return }
            guard !self.isOffline else { return }
            let targetID = deviceID ?? AudioDeviceManager.systemDefaultOutputDeviceID()
            guard targetID != kAudioObjectUnknown,
                  let audioUnit = self.engine.outputNode.audioUnit else { return }

            let wasPlaying = self.isPlayingState
            let resumeTime = self.computeCurrentTimeOnQueue()

            self.engine.stop()
            var mutableID = targetID
            AudioUnitSetProperty(
                audioUnit,
                kAudioOutputUnitProperty_CurrentDevice,
                kAudioUnitScope_Global,
                0,
                &mutableID,
                UInt32(MemoryLayout<AudioDeviceID>.size)
            )
            self.engine.prepare()

            if self.isMIDIActive {
                self.reseekMIDIOnQueue(to: resumeTime, startPlaying: wasPlaying)
            } else if self.decoder != nil {
                self.reseekAndPrimeOnQueue(to: resumeTime, startPlaying: wasPlaying)
            }
        }
    }

    // MARK: - Buffer Pumping

    private func pumpBuffersOnQueue(for gen: UInt64) {
        guard gen == generation, let dec = decoder, !eofReached else { return }

        while buffersInFlight < targetBufferedChunks && !eofReached {
            guard let pcmBuffer = AVAudioPCMBuffer(pcmFormat: renderFormat, frameCapacity: chunkFrameCount),
                  let floatData = pcmBuffer.floatChannelData else {
                break
            }

            let framesRead = melo_decoder_read_planar_f32(
                dec,
                floatData[0],
                floatData[1],
                Int32(chunkFrameCount)
            )

            if framesRead > 0 {
                pcmBuffer.frameLength = AVAudioFrameCount(framesRead)
                buffersInFlight += 1
                playerNode.scheduleBuffer(pcmBuffer, completionCallbackType: .dataConsumed) { [weak self] _ in
                    guard let self else { return }
                    self.decodeQueue.async {
                        guard self.generation == gen else { return }
                        self.buffersInFlight = max(0, self.buffersInFlight - 1)
                        self.pumpBuffersOnQueue(for: gen)
                    }
                }
            } else {
                eofReached = true
                // Schedule a tiny 64-frame silent sentinel buffer with .dataPlayedBack
                // so track completion triggers at the exact instant the final audible sample finishes.
                if let sentinel = AVAudioPCMBuffer(pcmFormat: renderFormat, frameCapacity: 64),
                   let data = sentinel.floatChannelData {
                    sentinel.frameLength = 64
                    memset(data[0], 0, 64 * MemoryLayout<Float>.size)
                    memset(data[1], 0, 64 * MemoryLayout<Float>.size)
                    playerNode.scheduleBuffer(sentinel, completionCallbackType: isOffline ? .dataRendered : .dataPlayedBack) { [weak self] _ in
                        guard let self else { return }
                        self.decodeQueue.async {
                            guard self.generation == gen else { return }
                            self.isPlayingState = false
                            self.restWhenIdleOnQueue()
                            let cb = self.onTrackFinished
                            Task { @MainActor in cb?() }
                        }
                    }
                } else {
                    isPlayingState = false
                    let cb = onTrackFinished
                    Task { @MainActor in cb?() }
                }
                break
            }
        }
    }
}
