import CharlieCore
import SwiftUI

/// Das Mini-Fenster: alles kurz einstellen, auf Aufnehmen drücken – danach läuft alles über die Menüleiste.
struct ControlPanelView: View {
    @ObservedObject var model: AppModel

    private let accent = Color(nsColor: Theme.accent)
    private let dim = Color(nsColor: Theme.textDim)
    private let panel = Color(nsColor: Theme.panel)
    private let outline = Color(nsColor: Theme.outline)
    private let red = Color(nsColor: Theme.critical)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Kopf
            HStack(alignment: .firstTextBaseline) {
                Text("CharlieScreen")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(LinearGradient(colors: [accent, Color(nsColor: Theme.accentViolet)],
                                                    startPoint: .leading, endPoint: .trailing))
                Spacer()
                Text(AppInfo.version)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(dim)
            }

            // Bildschirm
            card {
                HStack(spacing: 8) {
                    ForEach(AspectFormat.allCases, id: \.self) { f in
                        FormatTile(format: f, selected: model.format == f) { model.format = f }
                    }
                }
                HStack(spacing: 8) {
                    Picker("", selection: $model.resolution) {
                        ForEach(OutputResolution.allCases, id: \.self) { r in
                            Text("\(model.format.outputSize(r).description)").tag(r)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 130)
                    Picker("", selection: $model.fps) {
                        Text("60 fps").tag(60)
                        Text("30 fps").tag(30)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 120)
                    Spacer(minLength: 0)
                }
                HStack(spacing: 6) {
                    Chip(title: "Ton", symbol: "speaker.wave.2.fill", on: $model.capturesAudio)
                    Chip(title: "Maus", symbol: "cursorarrow", on: $model.showsCursor)
                    Chip(title: "Raster", symbol: "squareshape.split.3x3", on: $model.showsGrid)
                }
            }

            // Kamera
            card {
                HStack {
                    Label("Kamera", systemImage: "video.fill")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    Toggle("", isOn: $model.cameraOn)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .help("⌥⌘K")
                }
                if model.cameraOn {
                    if model.cameras.isEmpty {
                        Text("Keine Kamera gefunden").foregroundColor(dim)
                    } else {
                        Picker("", selection: $model.cameraID) {
                            ForEach(model.cameras, id: \.id) { c in Text(c.name).tag(c.id) }
                        }
                        .labelsHidden()
                    }
                    Picker("", selection: $model.cameraFormat) {
                        ForEach(CameraFormat.allCases, id: \.self) { f in Text(f.rawValue).tag(f) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    Picker("", selection: $model.cameraEffect) {
                        ForEach(CameraEffect.allCases, id: \.self) { e in Text(e.label).tag(e) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    HStack(spacing: 6) {
                        Chip(title: "Fensterrahmen", symbol: "macwindow", on: $model.cameraChrome)
                        Chip(title: "Spiegeln", symbol: "arrow.left.and.right", on: $model.cameraMirror)
                    }
                }
            }

            // Speichern
            HStack(spacing: 8) {
                Image(systemName: "folder.fill").foregroundColor(dim)
                Picker("", selection: $model.saveLocation) {
                    ForEach(SaveLocation.allCases, id: \.self) { l in Text(l.label).tag(l) }
                }
                .labelsHidden()
                Button { model.openSaveFolder() } label: { Image(systemName: "arrow.up.forward.square") }
                    .buttonStyle(.plain)
                    .foregroundColor(dim)
                    .help("Ordner öffnen")
                Chip(title: "Finder", symbol: "magnifyingglass", on: $model.revealAfterRecording)
                    .help("Nach der Aufnahme im Finder zeigen")
            }

            recordButton

            if let last = model.last {
                lastCard(last)
            }

            HStack {
                Button { model.writeReport() } label: {
                    Label("Bericht für Claude", systemImage: "doc.text")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .foregroundColor(dim)
                .help("Bedienung, Einstellungen und Messwerte der letzten 24 Stunden in eine Datei – die mitschicken.")
                Spacer()
            }
        }
        .padding(18)
        .frame(width: 400)
        .background(Color(nsColor: Theme.background))
        .preferredColorScheme(.dark)
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(panel))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(outline, lineWidth: 1))
    }

    private var recordTitle: String {
        switch model.phase {
        case .idle: return "Aufnehmen"
        case .selecting: return "Rahmen platzieren … Enter = Start"
        case .starting: return "Startet …"
        case .recording:
            let t = Int(model.elapsed)
            return String(format: "Stopp  %d:%02d", t / 60, t % 60)
        case .saving: return "Speichert …"
        }
    }

    private var recordButton: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                if model.phase == .recording { model.onStop?() } else { model.onRecord?() }
            } label: {
                HStack(spacing: 10) {
                    if model.phase == .recording {
                        RoundedRectangle(cornerRadius: 2).fill(Color.white).frame(width: 11, height: 11)
                    } else {
                        Circle().fill(Color.white).frame(width: 12, height: 12)
                    }
                    Text(recordTitle).font(.system(size: 15, weight: .semibold))
                    Spacer()
                    Text("⌥⌘R").font(.system(size: 12, weight: .medium)).opacity(0.75)
                }
                .foregroundColor(.white)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
                .background(RoundedRectangle(cornerRadius: 10).fill(red))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(model.phase == .starting || model.phase == .saving || model.phase == .selecting)

        }
    }

    private func lastCard(_ last: AppModel.LastRecording) -> some View {
        var details: [String] = []
        if let s = last.seconds {
            let t = Int(s.rounded())
            details.append(String(format: "%d:%02d", t / 60, t % 60))
        }
        if let size = last.size { details.append(size) }
        details.append(ByteCountFormatter.string(fromByteCount: last.bytes, countStyle: .file))

        return VStack(alignment: .leading, spacing: 6) {
            Text("LETZTE AUFNAHME")
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(dim)
            Text(last.url.lastPathComponent)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
            Text(details.joined(separator: " · "))
                .font(.system(size: 11))
                .foregroundColor(dim)
            HStack(spacing: 8) {
                Button("Abspielen") { model.playLast() }
                Button("Im Finder") { model.revealLast() }
                Button("AirDrop …") { model.airDropLast() }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(panel))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(outline, lineWidth: 1))
    }
}

/// Kachel mit einem kleinen Rahmen im Format und dem Drittel-Raster darin.
private struct FormatTile: View {
    let format: AspectFormat
    let selected: Bool
    let action: () -> Void

    private var shapeSize: CGSize {
        let box: CGFloat = 34
        return format.aspect >= 1 ? CGSize(width: box, height: box / format.aspect)
                                  : CGSize(width: box * format.aspect, height: box)
    }

    var body: some View {
        let accent = Color(nsColor: Theme.accent)
        let dim = Color(nsColor: Theme.textDim)
        Button(action: action) {
            VStack(spacing: 5) {
                ZStack {
                    RoundedRectangle(cornerRadius: 3)
                        .stroke(selected ? accent : dim, lineWidth: 2)
                    ThirdsGrid()
                        .stroke((selected ? accent : dim).opacity(0.6), lineWidth: 0.75)
                }
                .frame(width: shapeSize.width, height: shapeSize.height)
                .frame(width: 40, height: 40)
                Text(format.rawValue)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(selected ? .white : Color(nsColor: Theme.text))
                Text(format.isPortrait ? "hoch" : "quer")
                    .font(.system(size: 10))
                    .foregroundColor(dim)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10).fill(selected ? accent.opacity(0.15) : Color(nsColor: Theme.panel)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? accent : Color(nsColor: Theme.outline), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct ThirdsGrid: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        for i in 1...2 {
            let x = rect.minX + rect.width * CGFloat(i) / 3
            let y = rect.minY + rect.height * CGFloat(i) / 3
            p.move(to: CGPoint(x: x, y: rect.minY)); p.addLine(to: CGPoint(x: x, y: rect.maxY))
            p.move(to: CGPoint(x: rect.minX, y: y)); p.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        return p
    }
}

/// Kleiner Schalter als Kapsel mit Symbol.
private struct Chip: View {
    let title: String
    let symbol: String
    @Binding var on: Bool

    var body: some View {
        let accent = Color(nsColor: Theme.accent)
        Button { on.toggle() } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundColor(on ? .white : Color(nsColor: Theme.textDim))
            .background(Capsule().fill(on ? accent.opacity(0.22) : Color(nsColor: Theme.background)))
            .overlay(Capsule().stroke(on ? accent : Color(nsColor: Theme.outline), lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}
