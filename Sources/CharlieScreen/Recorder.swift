import AVFoundation
import CharlieCore
import CoreMedia
import ScreenCaptureKit
import VideoToolbox

/// Was aufgenommen werden soll.
struct RecordingRequest {
    let displayID: CGDirectDisplayID
    /// Ausschnitt in Punkten relativ zum Bildschirm, Ursprung oben links (ScreenCaptureKit).
    let sourceRect: CGRect
    let output: PixelSize
    let fps: Int
    let showsCursor: Bool
    let capturesAudio: Bool
    let fileURL: URL
    /// Eigene Fenster, die trotzdem ins Video sollen (Kamera-Fenster).
    var includeWindowIDs: [CGWindowID] = []
}

struct RecordingResult {
    let url: URL
    let frames: Int
    let seconds: Double
}

enum RecorderError: LocalizedError {
    case noPermission
    case displayNotFound
    case noFrames
    case writer(String)

    var errorDescription: String? {
        switch self {
        case .noPermission:
            return "CharlieScreen darf den Bildschirm noch nicht aufnehmen. Erlaube es unter Systemeinstellungen › Datenschutz & Sicherheit › Bildschirm- & Systemaudioaufnahme und starte die App danach neu."
        case .displayNotFound:
            return "Der Bildschirm wurde nicht gefunden (abgesteckt?)."
        case .noFrames:
            return "Es kam kein einziges Bild an – nichts gespeichert."
        case .writer(let s):
            return "Das Video konnte nicht geschrieben werden: \(s)"
        }
    }
}

/// Nimmt einen Bildschirmausschnitt mit ScreenCaptureKit auf und schreibt HEVC + AAC in eine MP4.
/// Alle Bilder und Töne laufen über eine Warteschlange (`queue`), dort lebt auch der Zustand des Schreibers.
final class Recorder: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private let queue = DispatchQueue(label: "charliescreen.capture", qos: .userInteractive)

    private var stream: SCStream?
    private var writer: AVAssetWriter?
    private var videoInput: AVAssetWriterInput?
    private var audioInput: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?

    private var sessionStart: CMTime = .invalid
    private var lastVideoTime: CMTime = .invalid
    private var lastPixelBuffer: CVPixelBuffer?
    private var frameSeconds = 1.0 / 60
    /// Festes Bildraster (0.6.0): Bild k liegt genau bei sessionStart + k/fps. Leere Plätze bekommen das letzte Bild.
    private var fps: Int32 = 60
    private var lastSlot: Int64 = -1
    private var frames = 0
    private var repeatedFrames = 0
    private var skippedFrames = 0
    private var failed = false
    private var audioBuffers = 0
    private var filledFrames = 0
    private var lastStat: CMTime = .invalid

    /// Wird aufgerufen, wenn die Aufnahme von selbst abbricht (Bildschirm weg, Systemdialog „Stoppen“ …).
    var onUnexpectedStop: (@Sendable (Error) -> Void)?

    // MARK: - Start

    func start(_ req: RecordingRequest, context: [String: Any] = [:]) async throws {
        let content: SCShareableContent
        do {
            content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            Log.error("SCShareableContent", error)
            throw RecorderError.noPermission
        }
        guard let display = content.displays.first(where: { $0.displayID == req.displayID }) else {
            throw RecorderError.displayNotFound
        }
        // Eigene Fenster (Rahmen, Stopp-Knopf) nie mit aufnehmen
        let pid = ProcessInfo.processInfo.processIdentifier
        let own = content.applications.filter { $0.processID == pid }
        // … außer dem Kamera-Fenster: das soll ins Video
        let include = content.windows.filter { req.includeWindowIDs.contains($0.windowID) }
        let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: include)

        let config = SCStreamConfiguration()
        config.sourceRect = req.sourceRect
        config.width = req.output.width
        config.height = req.output.height
        config.pixelFormat = kCVPixelFormatType_32BGRA
        // Display P3 → sRGB (= Rec.-709-Primärfarben): Farben stimmen danach auf dem iPhone
        config.colorSpaceName = CGColorSpace.sRGB
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(req.fps))
        // Wir halten das letzte Bild fest (für Standbild-Phasen) – dafür braucht ScreenCaptureKit mehr Puffer
        config.queueDepth = 8
        config.showsCursor = req.showsCursor
        config.capturesAudio = req.capturesAudio
        config.excludesCurrentProcessAudio = true
        config.sampleRate = EncoderPlan.audioSampleRate
        config.channelCount = 2
        if #available(macOS 14.0, *) {
            config.captureResolution = .best
        }

        try? FileManager.default.removeItem(at: req.fileURL)
        let writer = try AVAssetWriter(outputURL: req.fileURL, fileType: .mp4)
        writer.shouldOptimizeForNetworkUse = true   // Index an den Anfang: startet sofort auf dem iPhone

        let bitrate = EncoderPlan.videoBitrate(size: req.output, fps: req.fps)
        let videoSettings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.hevc,
            AVVideoWidthKey: req.output.width,
            AVVideoHeightKey: req.output.height,
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoExpectedSourceFrameRateKey: req.fps,
                AVVideoMaxKeyFrameIntervalKey: req.fps * 2,
                AVVideoProfileLevelKey: kVTProfileLevel_HEVC_Main_AutoLevel as String,
            ],
        ]
        let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        videoInput.expectsMediaDataInRealTime = true
        videoInput.mediaTimeScale = 600
        guard writer.canAdd(videoInput) else { throw RecorderError.writer("Video-Spur wird nicht angenommen") }
        writer.add(videoInput)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: videoInput, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: req.output.width,
            kCVPixelBufferHeightKey as String: req.output.height,
        ])

        var audioInput: AVAssetWriterInput?
        if req.capturesAudio {
            let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: EncoderPlan.audioSampleRate,
                AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: EncoderPlan.audioBitrate,
            ])
            a.expectsMediaDataInRealTime = true
            if writer.canAdd(a) {
                writer.add(a)
                audioInput = a
            } else {
                Log.event("fehler", ["wo": "audio-spur", "text": "Audio-Spur wird nicht angenommen – Aufnahme ohne Ton"])
            }
        }
        guard writer.startWriting() else {
            throw RecorderError.writer(writer.error?.localizedDescription ?? "startWriting")
        }

        queue.sync {
            self.writer = writer
            self.videoInput = videoInput
            self.audioInput = audioInput
            self.adaptor = adaptor
            self.sessionStart = .invalid
            self.lastVideoTime = .invalid
            self.lastPixelBuffer = nil
            self.frameSeconds = 1.0 / Double(req.fps)
            self.fps = Int32(req.fps)
            self.lastSlot = -1
            self.frames = 0
            self.repeatedFrames = 0
            self.skippedFrames = 0
            self.audioBuffers = 0
            self.filledFrames = 0
            self.lastStat = .invalid
            self.failed = false
        }

        let stream = SCStream(filter: filter, configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
        if audioInput != nil {
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue)
        }
        do {
            try await stream.startCapture()
        } catch {
            writer.cancelWriting()
            throw error
        }
        self.stream = stream
        var fields: [String: Any] = [
            "aktion": "start", "displayID": Int(req.displayID), "sourceRect": Log.rect(req.sourceRect),
            "ausgabe": req.output.description, "fps": req.fps, "codec": "hevc", "mbit": Double(bitrate) / 1_000_000,
            "ton": audioInput != nil, "mauszeiger": req.showsCursor, "temp": req.fileURL.lastPathComponent,
            "kameraFensterImVideo": !include.isEmpty,
        ]
        for (k, v) in context { fields[k] = v }
        Log.event("aufnahme", fields)
    }

    // MARK: - Bilder und Ton

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid, let writer, writer.status == .writing else {
            reportFailureIfNeeded()
            return
        }
        switch type {
        case .screen: handleVideo(sampleBuffer)
        case .audio: handleAudio(sampleBuffer)
        default: break
        }
    }

    private func handleVideo(_ sb: CMSampleBuffer) {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[String: Any]],
              let raw = attachments.first?[SCStreamFrameInfo.status.rawValue] as? Int,
              let status = SCFrameStatus(rawValue: raw) else { return }
        let time = CMSampleBufferGetPresentationTimeStamp(sb)
        switch status {
        case .complete:
            if let pb = CMSampleBufferGetImageBuffer(sb) {
                append(pb, at: time, repeated: false)
            }
        case .idle:
            // Nichts hat sich bewegt: letztes Bild wiederholen, damit die Bildrate gleichmäßig bleibt
            if let last = lastPixelBuffer {
                append(last, at: time, repeated: true)
            }
        default:
            break
        }
    }

    private func append(_ pb: CVPixelBuffer, at time: CMTime, repeated: Bool) {
        guard let writer, let videoInput, let adaptor, time.isNumeric else { return }
        if !sessionStart.isValid {
            writer.startSession(atSourceTime: time)
            sessionStart = time
        }
        // Festes 60-fps-Raster (Bericht 13.12. 19:45: 56,8 fps trotz Auffüllen, weil die Lücken meist < 1,5 Bilder waren).
        // Jedes Bild bekommt seinen Platz im Raster; zwei Bilder im selben Platz → das zweite fällt weg;
        // leere Plätze davor bekommen das letzte Bild (ProMotion liefert bei wenig Bewegung seltener).
        let slot = slotIndex(time)
        guard slot > lastSlot else { return }
        if let last = lastPixelBuffer, lastSlot >= 0 {
            var k = lastSlot + 1
            while k < slot && k - lastSlot <= Int64(2 * fps) && videoInput.isReadyForMoreMediaData {   // höchstens 2 s
                guard adaptor.append(last, withPresentationTime: slotTime(k)) else { break }
                frames += 1
                filledFrames += 1
                lastSlot = k
                k += 1
            }
        }
        guard videoInput.isReadyForMoreMediaData else {
            skippedFrames += 1
            return
        }
        if frames == 0 { logFirstFrame(pb) }
        let t = slotTime(slot)
        if adaptor.append(pb, withPresentationTime: t) {
            lastSlot = slot
            lastVideoTime = t
            lastPixelBuffer = pb
            frames += 1
            if repeated { repeatedFrames += 1 }
            if !lastStat.isValid { lastStat = time }
            if CMTimeSubtract(time, lastStat).seconds >= 10 {
                lastStat = time
                Log.event("aufnahme", ["aktion": "stat", "sekunden": CMTimeSubtract(time, sessionStart).seconds,
                                       "bilder": frames, "standbild": repeatedFrames, "aufgefuellt": filledFrames,
                                       "uebersprungen": skippedFrames, "tonpuffer": audioBuffers])
            }
        } else {
            reportFailureIfNeeded()
        }
    }

    private func slotIndex(_ time: CMTime) -> Int64 {
        Int64((CMTimeSubtract(time, sessionStart).seconds * Double(fps)).rounded())
    }

    private func slotTime(_ k: Int64) -> CMTime {
        CMTimeAdd(sessionStart, CMTime(value: k, timescale: fps))
    }

    private func handleAudio(_ sb: CMSampleBuffer) {
        guard sessionStart.isValid, let audioInput, audioInput.isReadyForMoreMediaData else { return }
        // Ton vor dem ersten Bild weglassen, sonst beginnt das Video mit Schwarz
        guard CMTimeCompare(CMSampleBufferGetPresentationTimeStamp(sb), sessionStart) >= 0 else { return }
        if audioInput.append(sb) {
            audioBuffers += 1
        } else {
            reportFailureIfNeeded()
        }
    }

    private func reportFailureIfNeeded() {
        guard let writer, writer.status == .failed, !failed else { return }
        failed = true
        let err = writer.error ?? RecorderError.writer("unbekannt")
        Log.error("schreiben", err)
        onUnexpectedStop?(err)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Log.error("vom-system-beendet", error)
        onUnexpectedStop?(error)
    }

    // MARK: - Stopp

    func stop() async throws -> RecordingResult {
        if let stream {
            do { try await stream.stopCapture() } catch { Log.error("stopCapture", error) }
        }
        stream = nil
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<RecordingResult, Error>) in
            queue.async {
                guard let writer = self.writer, let videoInput = self.videoInput else {
                    cont.resume(throwing: RecorderError.noFrames)
                    return
                }
                let url = writer.outputURL
                guard self.sessionStart.isValid, self.frames > 0, writer.status == .writing else {
                    let err: Error = writer.status == .failed
                        ? RecorderError.writer(writer.error?.localizedDescription ?? "unbekannt") : RecorderError.noFrames
                    writer.cancelWriting()
                    self.reset()
                    cont.resume(throwing: err)
                    return
                }
                // Ende = jetzt (gleiche Uhr wie ScreenCaptureKit). Letztes Bild bis zum Ende stehen lassen,
                // sonst ist das Video bei Standbild am Schluss kürzer als der Ton.
                let end = CMClockGetTime(CMClockGetHostTimeClock())
                if let last = self.lastPixelBuffer, let adaptor = self.adaptor {
                    // Raster bis zum Ende mit dem letzten Bild füllen (höchstens 2 s, danach ein Bild am Ende)
                    let endSlot = self.slotIndex(end)
                    var k = self.lastSlot + 1
                    while k <= endSlot && k - self.lastSlot <= Int64(2 * self.fps) && videoInput.isReadyForMoreMediaData {
                        guard adaptor.append(last, withPresentationTime: self.slotTime(k)) else { break }
                        self.frames += 1
                        self.filledFrames += 1
                        self.lastSlot = k
                        self.lastVideoTime = self.slotTime(k)
                        k += 1
                    }
                    if self.lastSlot < endSlot, videoInput.isReadyForMoreMediaData,
                       adaptor.append(last, withPresentationTime: self.slotTime(endSlot)) {
                        self.lastSlot = endSlot
                        self.lastVideoTime = self.slotTime(endSlot)
                    }
                }
                // Ende = nach dem letzten Bild (volle Bilddauer)
                let endTime = CMTimeAdd(self.lastVideoTime, CMTime(value: 1, timescale: self.fps))
                videoInput.markAsFinished()
                self.audioInput?.markAsFinished()
                writer.endSession(atSourceTime: endTime)
                let frames = self.frames
                let seconds = CMTimeSubtract(endTime, self.sessionStart).seconds
                Log.event("aufnahme", ["aktion": "stopp", "bilder": frames, "standbild": self.repeatedFrames,
                                       "aufgefuellt": self.filledFrames,
                                       "uebersprungen": self.skippedFrames, "tonpuffer": self.audioBuffers,
                                       "sekunden": seconds, "fpsSchnitt": seconds > 0 ? Double(frames) / seconds : 0])
                writer.finishWriting {
                    if writer.status == .completed {
                        cont.resume(returning: RecordingResult(url: url, frames: frames, seconds: seconds))
                    } else {
                        cont.resume(throwing: RecorderError.writer(writer.error?.localizedDescription ?? "finishWriting"))
                    }
                    self.queue.async { self.reset() }
                }
            }
        }
    }

    private func logFirstFrame(_ pb: CVPixelBuffer) {
        let fmt = CVPixelBufferGetPixelFormatType(pb)
        Log.event("aufnahme", ["aktion": "erstes-bild", "breite": CVPixelBufferGetWidth(pb), "hoehe": CVPixelBufferGetHeight(pb),
                               "pixelformat": RecordingCheck.fourCC(fmt)])
    }

    private func reset() {
        writer = nil
        videoInput = nil
        audioInput = nil
        adaptor = nil
        lastPixelBuffer = nil
        sessionStart = .invalid
        lastVideoTime = .invalid
    }
}
