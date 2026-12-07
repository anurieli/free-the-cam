import AVFoundation
import CoreAudio
import Document
import Foundation

/// Camera and mic capture. Public API: main thread. Samples: `work`. Session changes: `sessionQueue`.
package final class CaptureEngine: NSObject, CaptureControlling {
    package weak var delegate: CaptureEngineDelegate?
    package let session = AVCaptureSession()

    package private(set) var state: EngineState = .idle {
        didSet { if state != oldValue { delegate?.engine(didChangeState: state) } }
    }
    package private(set) var videoDevices: [DeviceInfo] = []
    package private(set) var audioDevices: [DeviceInfo] = []
    package private(set) var selectedVideoID: String?
    package private(set) var selectedAudioID: String?
    package private(set) var formats: [FormatInfo] = []
    package private(set) var activeFormat: FormatInfo?
    package private(set) var isMuted = false
    package private(set) var currentFiles: TakeFiles?

    /// Where takes go. Tests point this elsewhere.
    package var projectFolder: URL?
    var root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Recordings/Recorder")

    private let sessionQueue = DispatchQueue(label: "recorder.session")
    private let work = DispatchQueue(label: "recorder.work", qos: .userInteractive)
    private let videoOut = AVCaptureVideoDataOutput()
    private let audioOut = AVCaptureAudioDataOutput()
    private var videoInput: AVCaptureDeviceInput?  // sessionQueue
    private var audioInput: AVCaptureDeviceInput?  // sessionQueue
    private var cameraOK = false, micOK = false
    private var writer: TakeWriter?  // main
    private var startedAt = Date()
    private var takeCodec = VideoCodecChoice.hevc
    private var endingProblem: String?
    private var timer: Timer?
    private var lastTick = Date()

    private let lock = NSLock()  // guards everything below
    private var _tap: ((CMSampleBuffer) -> Void)?
    private var liveWriter: TakeWriter?
    private var frameCount = 0
    private var arriving = (w: 0, h: 0)
    private var camera = CameraReport()
    private var micChannels = 0
    private var lastAudioAt = Date.distantPast
    private var levelPeak: Float = 0, levelSum: Float = 0, levelCount = 0

    package var audioBufferTap: ((CMSampleBuffer) -> Void)? {
        get { lock.withLock { _tap } }
        set { lock.withLock { _tap = newValue } }
    }

    private var now: CMTime { (session.synchronizationClock ?? CMClockGetHostTimeClock()).time }
    package var fileTime: CMTime? { lock.withLock { liveWriter }?.map(now) }
    package var report: String { lock.withLock { camera }.text }
    package var currentTime: Double { writer?.seconds(at: now) ?? 0 }

    // MARK: setup

    package func prepare(completion: @escaping (Bool, Bool) -> Void) {
        AVCaptureDevice.requestAccess(for: .video) { cam in
            AVCaptureDevice.requestAccess(for: .audio) { mic in
                DispatchQueue.main.async {
                    self.cameraOK = cam
                    self.micOK = mic
                    self.begin()
                    completion(cam, mic)
                }
            }
        }
    }

    private func begin() {
        guard timer == nil else { return devicesChanged() }
        videoOut.alwaysDiscardsLateVideoFrames = false
        videoOut.setSampleBufferDelegate(self, queue: work)
        audioOut.audioSettings = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000.0, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ]
        audioOut.setSampleBufferDelegate(self, queue: work)
        sessionQueue.sync {
            session.beginConfiguration()
            if session.canAddOutput(videoOut) { session.addOutput(videoOut) }
            if session.canAddOutput(audioOut) { session.addOutput(audioOut) }
            session.commitConfiguration()
        }
        let nc = NotificationCenter.default
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] n in
                self?.devicesChanged(gone: name == AVCaptureDevice.wasDisconnectedNotification
                    ? (n.object as? AVCaptureDevice)?.uniqueID : nil)
            }
        }
        nc.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: .main) { [weak self] n in
            guard let self else { return }
            let error = (n.userInfo?[AVCaptureSessionErrorKey] as? Error) ?? RecorderError("The camera stopped")
            CameraReport.note("Stopped: \(error)")
            if self.isTaking { self.end(problem: error.localizedDescription) }
            self.delegate?.engine(didFail: error)
            self.sessionQueue.asyncAfter(deadline: .now() + 1) { if !self.session.isRunning { self.session.startRunning() } }
        }
        nc.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: .main) { [weak self] _ in
            CameraReport.note("Interrupted")
            self?.delegate?.engine(didFail: RecorderError("macOS interrupted the camera. Another app may be using it."))
        }
        lastTick = Date()
        let t = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        devicesChanged()
    }

    private var isTaking: Bool { state == .recording || state == .paused }

    private func tick() {
        let dt = Date().timeIntervalSince(lastTick)
        lastTick = Date()
        let (count, size) = lock.withLock { () -> (Int, (w: Int, h: Int)) in
            defer { frameCount = 0 }
            return (frameCount, arriving)
        }
        let live = count > 0
        delegate?.engine(didUpdateVideoStats: Double(count) / max(dt, 0.1), dropped: writer?.dropped ?? 0,
                         width: live ? size.w : 0, height: live ? size.h : 0)
        if state == .recording, let w = writer, !w.hasStarted, Date().timeIntervalSince(startedAt) > 5 {
            end(problem: "No video arrived from the camera")
        }
    }

    // MARK: devices

    private static func cameras() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.external, .builtInWideAngleCamera, .continuityCamera], mediaType: .video, position: .unspecified
        ).devices
    }

    private static func mics() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified
        ).devices
    }

    private static func isOsmo(_ name: String) -> Bool {
        let n = name.lowercased()
        return n.contains("osmo") || n.contains("dji")
    }

    private func pickCamera(_ all: [AVCaptureDevice]) -> AVCaptureDevice? {
        let saved = UserDefaults.standard.string(forKey: "videoID")
        return all.first { $0.uniqueID == saved } ?? all.first { Self.isOsmo($0.localizedName) }
            ?? all.first { $0.deviceType == .external } ?? all.first { $0.deviceType == .builtInWideAngleCamera } ?? all.first
    }

    /// Bluetooth inputs (headsets and the like) come last: low quality, and opening one changes how it sounds.
    private func pickMic(_ all: [AVCaptureDevice]) -> AVCaptureDevice? {
        let saved = UserDefaults.standard.string(forKey: "audioID")
        func rank(_ d: AVCaptureDevice) -> Int {
            if d.uniqueID == saved { return 0 }
            if Self.isOsmo(d.localizedName) { return 1 }
            switch UInt32(bitPattern: d.transportType) {
            case kAudioDeviceTransportTypeUSB: return 2
            case kAudioDeviceTransportTypeBuiltIn: return 3
            case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return 9
            default: return 5
            }
        }
        return all.min { rank($0) < rank($1) }
    }

    private func devicesChanged(gone: String? = nil) {
        let cams = cameraOK ? Self.cameras() : [], mics = micOK ? Self.mics() : []
        videoDevices = cams.map { DeviceInfo(id: $0.uniqueID, name: $0.localizedName) }
        audioDevices = mics.map { DeviceInfo(id: $0.uniqueID, name: $0.localizedName) }
        if isTaking {
            if let gone, gone == selectedVideoID { end(problem: "The camera was unplugged") }
            else if let gone, gone == selectedAudioID { end(problem: "The mic was unplugged") }
        } else if state == .idle {
            let cam = pickCamera(cams), mic = pickMic(mics)
            if cam?.uniqueID != selectedVideoID { useCamera(cam) }
            if mic?.uniqueID != selectedAudioID { useMic(mic) }
        }
        delegate?.engineDevicesChanged()
    }

    package func selectVideo(_ id: String) {
        guard state == .idle, let d = Self.cameras().first(where: { $0.uniqueID == id }) else { return }
        UserDefaults.standard.set(id, forKey: "videoID")
        useCamera(d)
        delegate?.engineDevicesChanged()
    }

    package func selectAudio(_ id: String) {
        guard state == .idle, let d = Self.mics().first(where: { $0.uniqueID == id }) else { return }
        UserDefaults.standard.set(id, forKey: "audioID")
        useMic(d)
        delegate?.engineDevicesChanged()
    }

    package func selectFormat(_ id: String?) {
        guard state == .idle, let vid = selectedVideoID, let d = Self.cameras().first(where: { $0.uniqueID == vid }) else { return }
        UserDefaults.standard.set(id, forKey: "format:\(vid)")
        useCamera(d)
        delegate?.engineDevicesChanged()
    }

    private struct Choice { let info: FormatInfo, format: AVCaptureDevice.Format, duration: CMTime }

    /// The Osmo Pocket 3 lists 4K above 30 fps, but gives no picture then. Those are H.264 (macOS calls
    /// them 2vuy), and macOS drops every frame as a P-frame. Its 420v formats are MJPEG. Seen in UVCAssistant's log.
    static func works(_ name: String, width: Int, height: Int, fps: Double) -> Bool {
        !(isOsmo(name) && max(width, height) >= 3840 && fps > 30.5)
    }

    /// Every size the camera offers at its fastest rate up to 60 that works, best first.
    private static func choices(_ device: AVCaptureDevice) -> [Choice] {
        var best: [String: (c: Choice, score: Int)] = [:]
        for f in device.formats {
            let dim = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            let sub = CMFormatDescriptionGetMediaSubType(f.formatDescription)
            let score = [kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange].contains(sub) ? 2
                : sub == kCVPixelFormatType_422YpCbCr8 || sub == kCVPixelFormatType_422YpCbCr8_yuvs ? 1 : 0
            for r in f.videoSupportedFrameRateRanges {
                let capped = r.maxFrameRate > 60.5
                if capped && r.minFrameRate > 60 { continue }
                let fps = capped ? 60 : r.maxFrameRate
                guard works(device.localizedName, width: Int(dim.width), height: Int(dim.height), fps: fps) else { continue }
                let dur = capped ? CMTime(value: 1, timescale: 60) : r.minFrameDuration
                let id = "\(dim.width)x\(dim.height)"
                let info = FormatInfo(id: id, width: Int(dim.width), height: Int(dim.height), fps: fps)
                if let b = best[id], (b.c.info.fps, b.score) >= (fps, score) { continue }
                best[id] = (Choice(info: info, format: f, duration: dur), score)
            }
        }
        return best.values.map(\.c).sorted { isBetter($0.info, $1.info) }
    }

    /// Landscape first, then the biggest picture. Cameras often offer the same size both ways up (the Osmo does),
    /// which is a tie on area alone.
    static func isBetter(_ a: FormatInfo, _ b: FormatInfo) -> Bool {
        let wide = (a.width > a.height, b.width > b.height)
        if wide.0 != wide.1 { return wide.0 }
        return (a.width * a.height, a.fps, Double(a.width)) > (b.width * b.height, b.fps, Double(b.width))
    }

    private func useCamera(_ device: AVCaptureDevice?) {
        selectedVideoID = device?.uniqueID
        let all = device.map(Self.choices) ?? []
        formats = all.map(\.info)
        let saved = device.flatMap { UserDefaults.standard.string(forKey: "format:\($0.uniqueID)") }
        let choice = all.first { $0.info.id == saved } ?? all.first
        activeFormat = choice?.info
        sessionQueue.async { [self] in
            lock.withLock { arriving = (0, 0); camera = CameraReport() }
            // Holding the device lock until the session runs stops macOS swapping the format back to a preset.
            let locked = device.map { (try? $0.lockForConfiguration()) != nil } ?? false
            defer { if locked { device?.unlockForConfiguration() } }
            session.beginConfiguration()
            if let old = videoInput { session.removeInput(old) }
            videoInput = nil
            var problem: Error?
            if let device {
                do {
                    let input = try AVCaptureDeviceInput(device: device)
                    if session.canAddInput(input) {
                        session.addInput(input)
                        videoInput = input
                    } else { problem = RecorderError("Could not use \(device.localizedName)") }
                } catch { problem = error }
            }
            func apply() {
                guard locked, videoInput != nil, let device, let choice else { return }
                device.activeFormat = choice.format
                device.activeVideoMinFrameDuration = choice.duration
                device.activeVideoMaxFrameDuration = choice.duration
            }
            apply()
            // Frames come at the format's own size: the settings name a pixel layout only.
            videoOut.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            ]
            session.commitConfiguration()
            if !session.isRunning { session.startRunning() }
            if let device, let choice, device.activeFormat != choice.format { apply() }
            if let device {
                let asked = CameraReport.asked(device, output: CameraReport.name(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange))
                lock.withLock { camera.asked = asked }
                CameraReport.note(asked)
                sessionQueue.asyncAfter(deadline: .now() + 5) { [self] in
                    guard videoInput?.device === device else { return }
                    CameraReport.note(report.components(separatedBy: "\n").last ?? "")
                }
            }
            if let problem { DispatchQueue.main.async { self.delegate?.engine(didFail: problem) } }
        }
    }

    private func useMic(_ device: AVCaptureDevice?) {
        selectedAudioID = device?.uniqueID
        sessionQueue.async { [self] in
            lock.withLock { micChannels = 0 }
            let camera = videoInput?.device
            let locked = camera.map { (try? $0.lockForConfiguration()) != nil } ?? false
            defer { if locked { camera?.unlockForConfiguration() } }
            session.beginConfiguration()
            if let old = audioInput { session.removeInput(old) }
            audioInput = nil
            var problem: Error?
            if let device {
                do {
                    let input = try AVCaptureDeviceInput(device: device)
                    if session.canAddInput(input) {
                        session.addInput(input)
                        audioInput = input
                    } else { problem = RecorderError("Could not use \(device.localizedName)") }
                } catch { problem = error }
            }
            session.commitConfiguration()
            if !session.isRunning { session.startRunning() }
            if let problem { DispatchQueue.main.async { self.delegate?.engine(didFail: problem) } }
        }
    }

    // MARK: transport

    @discardableResult package func start(codec: VideoCodecChoice) throws -> TakeFiles {
        guard state == .idle else { throw RecorderError("Already recording") }
        guard let vid = selectedVideoID, videoDevices.contains(where: { $0.id == vid }) else { throw RecorderError("No camera connected") }
        guard selectedAudioID != nil else { throw RecorderError("No mic connected") }
        let (ch, w, heard) = lock.withLock { (micChannels, arriving.w, lastAudioAt) }
        guard w > 0 else { throw RecorderError("The camera is not sending video yet. Wait a moment or replug it.") }
        guard ch > 0, Date().timeIntervalSince(heard) < 2 else {
            throw RecorderError("The mic is not sending sound yet. Pick another mic or replug it.")
        }
        let date = Date()
        let files = try Self.newFiles(root: root, date: date, folder: projectFolder)
        let take = TakeWriter(files: files, codec: codec, fps: activeFormat?.fps ?? 30, channels: ch)
        take.onProblem = { [weak self] msg in DispatchQueue.main.async { self?.end(problem: msg) } }
        if isMuted { take.setMuted(true, at: now) }
        startedAt = date
        takeCodec = codec
        endingProblem = nil
        writer = take
        currentFiles = files
        lock.withLock { liveWriter = take }
        state = .recording
        return files
    }

    static func newFiles(root: URL, date: Date, folder chosen: URL? = nil) throws -> TakeFiles {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        let folder = chosen ?? root.appendingPathComponent(f.string(from: date))
        let package = Package.of(folder.appendingPathComponent("x.mov"))
        if let package { try Package.create(package) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        f.dateFormat = "yyyyMMdd_HHmmss"
        let base = "REC_" + f.string(from: date)
        var name = base, n = 2
        func taken(_ s: String) -> Bool {
            [".mov", ".WAV", ".take.json"].contains { FileManager.default.fileExists(atPath: folder.appendingPathComponent(s + $0).path) }
                || package.map { FileManager.default.fileExists(atPath: $0.appendingPathComponent("takes/\(s).json").path) } == true
        }
        while taken(name) { name = "\(base)_\(n)"; n += 1 }
        return TakeFiles(movie: folder.appendingPathComponent(name + ".mov"), wav: folder.appendingPathComponent(name + ".WAV"),
                         folder: folder, baseName: name)
    }

    package func pause() {
        guard state == .recording else { return }
        writer?.pause(at: now)
        state = .paused
    }

    package func resume() {
        guard state == .paused else { return }
        writer?.resume(at: now)
        state = .recording
    }

    package func setMuted(_ muted: Bool) {
        isMuted = muted
        writer?.setMuted(muted, at: now)
    }

    package func stop() { end(problem: nil) }

    private func end(problem: String?) {
        guard isTaking, let take = writer, let files = currentFiles else { return }
        take.pause(at: now)  // nothing after this moment is kept
        endingProblem = problem
        state = .finishing
        let name = { (list: [DeviceInfo], id: String?) in list.first { $0.id == id }?.name }
        let camera = name(videoDevices, selectedVideoID) ?? videoInput?.device.localizedName ?? "Camera"
        let mic = name(audioDevices, selectedAudioID) ?? audioInput?.device.localizedName ?? "Mic"
        let (began, codec, fps) = (startedAt, takeCodec, activeFormat?.fps ?? 30)
        // Give samples already in flight time to arrive, then close the files.
        work.asyncAfter(deadline: .now() + 0.4) { [self] in
            lock.withLock { liveWriter = nil }
            take.finish { s in
                DispatchQueue.main.async {
                    self.writer = nil
                    self.currentFiles = nil
                    self.state = .idle
                    let result = TakeResult(
                        files: files, startedAt: began, durationSeconds: s.duration, width: s.width, height: s.height,
                        fps: fps, droppedFrames: s.dropped, codec: codec, cameraName: camera, micName: mic,
                        sampleRate: 48000, problem: self.endingProblem ?? s.problem)
                    self.delegate?.engine(didFinishTake: result)
                    self.devicesChanged()
                }
            }
        }
    }
}

// MARK: samples (work queue)

extension CaptureEngine: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    package func captureOutput(_ output: AVCaptureOutput, didOutput sb: CMSampleBuffer, from connection: AVCaptureConnection) {
        output === videoOut ? video(sb) : audio(sb)
    }

    package func captureOutput(_ output: AVCaptureOutput, didDrop sb: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === videoOut { lock.withLock { liveWriter }?.countDrop() }
    }

    private func video(_ sb: CMSampleBuffer) {
        guard let fmt = CMSampleBufferGetFormatDescription(sb) else { return }
        let dim = CMVideoFormatDescriptionGetDimensions(fmt)
        let take = lock.withLock { () -> TakeWriter? in
            frameCount += 1
            arriving = (Int(dim.width), Int(dim.height))
            camera.frames += 1
            return liveWriter
        }
        if lock.withLock({ camera.frames % 30 == 1 }) {
            let light = CMSampleBufferGetImageBuffer(sb).flatMap(CameraReport.brightness)
            lock.withLock {
                camera.got = "\(dim.width)x\(dim.height) \(CameraReport.name(CMFormatDescriptionGetMediaSubType(fmt)))"
                camera.brightness = light
            }
        }
        take?.appendVideo(sb)
    }

    private func audio(_ sb: CMSampleBuffer) {
        guard let fmt = CMSampleBufferGetFormatDescription(sb),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fmt)?.pointee,
              asbd.mFormatID == kAudioFormatLinearPCM, asbd.mBitsPerChannel == 32,
              let block = CMSampleBufferGetDataBuffer(sb) else { return }
        let ch = Int(asbd.mChannelsPerFrame)
        let bytes = CMBlockBufferGetDataLength(block)
        guard ch > 0, bytes > 0 else { return }
        var samples = [Float](repeating: 0, count: bytes / 4)
        CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: (bytes / 4) * 4, destination: &samples)

        var peak: Float = 0, sum: Float = 0
        for s in samples { peak = max(peak, abs(s)); sum += s * s }
        var report: (Float, Float)?
        let (take, tap) = lock.withLock { () -> (TakeWriter?, ((CMSampleBuffer) -> Void)?) in
            micChannels = ch
            lastAudioAt = Date()
            levelPeak = max(levelPeak, peak)
            levelSum += sum
            levelCount += samples.count
            if levelCount >= 2400 * ch {
                report = (levelPeak, (levelSum / Float(levelCount)).squareRoot())
                (levelPeak, levelSum, levelCount) = (0, 0, 0)
            }
            return (liveWriter, _tap)
        }
        if let (p, r) = report {
            func db(_ v: Float) -> Float { v > 0.00001 ? 20 * log10(v) : -100 }
            DispatchQueue.main.async { self.delegate?.engine(didUpdateAudioLevel: db(p), rmsDB: db(r)) }
        }
        take?.appendAudio(samples, channels: ch, pts: CMSampleBufferGetPresentationTimeStamp(sb))
        tap?(sb)
    }
}
