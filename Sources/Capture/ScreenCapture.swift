import AVFoundation
import Document
import ScreenCaptureKit

/// Shows and records a screen, window or app picked in the macOS picker. Call from the main thread.
package final class ScreenCapture: NSObject {
    /// The picture, for the preview.
    package let display = AVSampleBufferDisplayLayer()
    /// The size of the picked content, or nil when it stops. Main thread.
    package var onChange: ((CGSize?) -> Void)?
    package var onProblem: ((String) -> Void)?

    private let queue = DispatchQueue(label: "recorder.screen", qos: .userInteractive)
    private var stream: SCStream?  // main
    private var watching = false  // main
    private var latest: CVPixelBuffer?  // queue
    private var fresh = false  // queue
    private var writer: ScreenWriter?  // queue
    private var timer: DispatchSourceTimer?  // queue
    private var fileSize: CGSize?  // main: the size a take in progress is being written at

    // MARK: Picking

    package func choose() {
        let picker = SCContentSharingPicker.shared
        if !watching {
            picker.add(self)
            watching = true
        }
        var setup = SCContentSharingPickerConfiguration()
        setup.allowedPickerModes = [.singleDisplay, .singleWindow, .singleApplication]
        if let mine = Bundle.main.bundleIdentifier { setup.excludedBundleIDs = [mine] }
        picker.defaultConfiguration = setup
        picker.isActive = true
        picker.present()
    }

    package func stop() {
        stream?.stopCapture { _ in }
        ended()
    }

    private func ended() {
        stream = nil
        SCContentSharingPicker.shared.isActive = false
        queue.async { self.latest = nil }
        display.flushAndRemoveImage()
        onChange?(nil)
    }

    private func start(_ filter: SCContentFilter) {
        let scale = CGFloat(filter.pointPixelScale)
        var size = CGSize(width: filter.contentRect.width * scale, height: filter.contentRect.height * scale)
        let shrink = min(1, 4096 / max(size.width, size.height, 1))
        size = CGSize(width: (size.width * shrink / 2).rounded(.down) * 2, height: (size.height * shrink / 2).rounded(.down) * 2)
        if let fileSize { size = fileSize }  // one take, one size
        guard size.width >= 2, size.height >= 2 else { return }
        let setup = SCStreamConfiguration()
        setup.width = Int(size.width)
        setup.height = Int(size.height)
        setup.scalesToFit = true
        setup.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        setup.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        setup.showsCursor = true
        stream?.stopCapture { _ in }
        let new = SCStream(filter: filter, configuration: setup, delegate: self)
        do { try new.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue) } catch {
            onProblem?("Could not record the screen: \(error.localizedDescription)")
            return
        }
        stream = new
        new.startCapture { [weak self] error in
            DispatchQueue.main.async {
                guard let self, self.stream === new else { return }
                if let error {
                    self.ended()
                    self.onProblem?("Could not record the screen: \(error.localizedDescription)")
                } else {
                    self.size = size
                    self.onChange?(size)
                }
            }
        }
    }

    private var size = CGSize.zero

    // MARK: Recording

    /// Writes the screen beside the take, from now or from when one is picked.
    /// `time` is where the take is right now, nil while paused. It is called in the background.
    package func begin(_ url: URL, time: @escaping () -> CMTime?) {
        if stream != nil { fileSize = size }
        queue.async { [self] in
            writer = ScreenWriter(url: url)
            let t = DispatchSource.makeTimerSource(queue: queue)
            t.schedule(deadline: .now(), repeating: 1.0 / 30)
            t.setEventHandler { [weak self] in
                guard let self, let latest = self.latest, let writer = self.writer, let now = time() else { return }
                // A still screen sends nothing. Once a second keeps the file healthy.
                guard self.fresh || now.seconds - writer.last >= 1 else { return }
                self.fresh = false
                writer.append(latest, at: now)
                if let size = writer.size, writer.count == 1 { DispatchQueue.main.async { self.fileSize = size } }
            }
            t.resume()
            timer = t
        }
    }

    /// Closes the file. `done` is called on the main thread, with what went wrong.
    package func finish(at end: Double, done: @escaping (String?) -> Void) {
        fileSize = nil
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            guard let w = writer else { return DispatchQueue.main.async { done(nil) } }
            writer = nil
            w.finish(at: end) { problem in DispatchQueue.main.async { done(problem) } }
        }
    }
}

extension ScreenCapture: SCContentSharingPickerObserver {
    package func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        DispatchQueue.main.async { self.start(filter) }
    }

    package func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        DispatchQueue.main.async { if self.stream == nil { picker.isActive = false } }
    }

    package func contentSharingPickerStartDidFailWithError(_ error: Error) {
        DispatchQueue.main.async { self.onProblem?("Could not open the screen picker: \(error.localizedDescription)") }
    }
}

extension ScreenCapture: SCStreamDelegate, SCStreamOutput {
    package func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { if self.stream === stream { self.ended() } }
    }

    package func stream(_ stream: SCStream, didOutputSampleBuffer sb: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let info = (CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]])?.first,
              let raw = info[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete, let image = CMSampleBufferGetImageBuffer(sb) else { return }
        latest = image
        fresh = true
        if let list = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true), CFArrayGetCount(list) > 0 {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(list, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(first, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        if display.status == .failed { display.flush() }
        display.enqueue(sb)
    }
}

/// The screen's own file, on the take's timeline.
package final class ScreenWriter {
    private(set) var last = -1.0
    private(set) var count = 0
    private(set) var size: CGSize?
    private let url: URL
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var held: CVPixelBuffer?
    private var problem: String?

    init(url: URL) { self.url = url }

    func append(_ image: CVPixelBuffer, at t: CMTime) {
        guard problem == nil else { return }
        let dims = CGSize(width: CVPixelBufferGetWidth(image), height: CVPixelBufferGetHeight(image))
        if writer == nil {
            do { try open(dims) } catch { problem = error.localizedDescription; return }
            // Starts at zero like the camera, even if the screen was picked later.
            if t.seconds > 0.001 { put(image, .zero) }
        }
        guard dims == size else { return }
        put(image, t)
    }

    private func put(_ image: CVPixelBuffer, _ t: CMTime) {
        guard let input, let adaptor, t.seconds > last, input.isReadyForMoreMediaData else { return }
        if adaptor.append(image, withPresentationTime: t) {
            last = t.seconds
            held = image
            count += 1
        } else {
            problem = writer?.error?.localizedDescription ?? "The screen file stopped accepting frames"
        }
    }

    private func open(_ dims: CGSize) throws {
        guard !FileManager.default.fileExists(atPath: url.path) else { throw RecorderError("\(url.lastPathComponent) already exists") }
        let w = try AVAssetWriter(outputURL: url, fileType: .mov)
        w.movieFragmentInterval = CMTime(seconds: 2, preferredTimescale: 600)
        let i = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: Int(dims.width), AVVideoHeightKey: Int(dims.height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 20_000_000, AVVideoMaxKeyFrameIntervalDurationKey: 1],
        ])
        i.expectsMediaDataInRealTime = true
        let a = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: i)
        guard w.canAdd(i) else { throw RecorderError("This Mac cannot record that screen size") }
        w.add(i)
        guard w.startWriting() else { throw w.error ?? RecorderError("Could not start the screen file") }
        w.startSession(atSourceTime: .zero)
        (writer, input, adaptor, size) = (w, i, a, dims)
    }

    func finish(at end: Double, done: @escaping (String?) -> Void) {
        guard let writer, let input, writer.status == .writing else { return done(problem) }
        if let held, end - 0.01 > last { put(held, CMTime(seconds: end - 0.01, preferredTimescale: 48000)) }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(seconds: max(end, last + 0.01), preferredTimescale: 48000))
        writer.finishWriting { done(self.problem ?? (writer.status == .completed ? nil : writer.error?.localizedDescription)) }
    }
}
