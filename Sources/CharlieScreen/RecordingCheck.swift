import AVFoundation
import CoreMedia

/// Misst die fertige Datei nach und schreibt das ins Log („pruefung“): Codec, Größe, Bildrate, Dauer von Bild
/// und Ton, Datenrate, Farb-Tags. So lässt sich aus dem Bericht sehen, ob Qualität und Synchronität stimmen.
enum RecordingCheck {
    static func logCheck(of url: URL) async {
        let asset = AVURLAsset(url: url)
        var info: [String: Any] = ["datei": url.lastPathComponent]
        do {
            info["dauer"] = try await asset.load(.duration).seconds
            for track in try await asset.load(.tracks) {
                let (range, formats, rate) = try await track.load(.timeRange, .formatDescriptions, .estimatedDataRate)
                var t: [String: Any] = [
                    "start": range.start.seconds,
                    "dauer": range.duration.seconds,
                    "mbit": Double(rate) / 1_000_000,
                ]
                if let fd = formats.first {
                    t["codec"] = fourCC(CMFormatDescriptionGetMediaSubType(fd))
                }
                if track.mediaType == .video {
                    let (size, fps) = try await track.load(.naturalSize, .nominalFrameRate)
                    t["groesse"] = "\(Int(size.width))×\(Int(size.height))"
                    t["fps"] = Double(fps)
                    if let fd = formats.first, let ext = CMFormatDescriptionGetExtensions(fd) as? [String: Any] {
                        t["farbe"] = [
                            String(kCMFormatDescriptionExtension_ColorPrimaries): ext[String(kCMFormatDescriptionExtension_ColorPrimaries)] ?? "-",
                            String(kCMFormatDescriptionExtension_TransferFunction): ext[String(kCMFormatDescriptionExtension_TransferFunction)] ?? "-",
                            String(kCMFormatDescriptionExtension_YCbCrMatrix): ext[String(kCMFormatDescriptionExtension_YCbCrMatrix)] ?? "-",
                        ]
                    }
                    info["video"] = t
                } else if track.mediaType == .audio {
                    if let fd = formats.first, let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd)?.pointee {
                        t["hz"] = asbd.mSampleRate
                        t["kanaele"] = Int(asbd.mChannelsPerFrame)
                    }
                    info["ton"] = t
                }
            }
            if let v = info["video"] as? [String: Any], let a = info["ton"] as? [String: Any],
               let vd = v["dauer"] as? Double, let ad = a["dauer"] as? Double {
                info["bildMinusTon"] = vd - ad
            }
        } catch {
            info["fehler"] = String(describing: error)
        }
        Log.event("pruefung", info)
    }

    static func fourCC(_ code: FourCharCode) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((code >> $0) & 0xff) }
        return String(bytes: bytes, encoding: .ascii) ?? "\(code)"
    }
}
