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
        VStack(alignment: .leading, spacing: 16) {
            section("Format") {
                HStack(spacing: 8) {
                    ForEach(AspectFormat.allCases, id: \.self) { f in
                        FormatTile(format: f, selected: model.format == f) { model.format = f }
                    }
                }
            }

            section("Qualität") {
                HStack(spacing: 10) {
                    Picker("", selection: $model.resolution) {
                        ForEach(OutputResolution.allCases, id: \.self) { r in
                            Text("\(r.label) · \(model.format.outputSize(r).description)").tag(r)
                        }
                    }
                    .labelsHidden()
                    Picker("", selection: $model.fps) {
                        Text("60 fps").tag(60)
                        Text("30 fps").tag(30)
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 130)
                }
            }

            section("Optionen") {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle("Ton vom Mac aufnehmen", isOn: $model.capturesAudio)
                    Toggle("Mauszeiger aufnehmen", isOn: $model.showsCursor)
                    Toggle("Drittel-Raster zeigen", isOn: $model.showsGrid)
                    Toggle("Nach der Aufnahme im Finder zeigen", isOn: $model.revealAfterRecording)
                }
                .toggleStyle(.checkbox)
            }

            section("Kamera-Fenster") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        Toggle("Zeigen", isOn: $model.cameraOn)
                            .toggleStyle(.switch)
                        if model.cameras.isEmpty {
                            Text("Keine Kamera gefunden").foregroundColor(dim)
                        } else {
                            Picker("", selection: $model.cameraID) {
                                ForEach(model.cameras, id: \.id) { c in Text(c.name).tag(c.id) }
                            }
                            .labelsHidden()
                        }
                    }
                    Picker("", selection: $model.cameraFormat) {
                        ForEach(CameraFormat.allCases, id: \.self) { f in Text(f.rawValue).tag(f) }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    HStack(spacing: 16) {
                        Toggle("macOS-Fensterrahmen", isOn: $model.cameraChrome)
                        Toggle("Spiegeln", isOn: $model.cameraMirror)
                    }
                    .toggleStyle(.checkbox)
                    Text("Ampel-Punkte: rot = quer (16:9 ↔ 4:3, nochmal klicken wechselt), gelb = 1:1, grün = hoch (4:5 ↔ 9:16). Ziehen = verschieben, Ecken, Kanten oder Scrollen = Größe, Rechtsklick = Menü, ⌥⌘K = ein/aus. Liegt das Fenster im Rahmen, ist es im Video.")
                        .font(.system(size: 11))
                        .foregroundColor(dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            section("Speichern in") {
                HStack(spacing: 10) {
                    Picker("", selection: $model.saveLocation) {
                        ForEach(SaveLocation.allCases, id: \.self) { l in Text(l.label).tag(l) }
                    }
                    .labelsHidden()
                    Button("Öffnen") { model.openSaveFolder() }
                }
            }

            recordButton

            if let last = model.last {
                lastCard(last)
            }

            HStack {
                Button("Bericht für Claude") { model.writeReport() }
                    .help("Packt Bedienung, Einstellungen und Messwerte der letzten 24 Stunden in eine Datei und zeigt sie im Finder – die mitschicken.")
                Spacer()
                Text("CharlieScreen \(AppInfo.version)")
                    .font(.system(size: 11))
                    .foregroundColor(dim)
            }
        }
        .padding(20)
        .frame(width: 420)
        .background(Color(nsColor: Theme.background))
        .preferredColorScheme(.dark)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(dim)
            content()
        }
    }

    private var recordTitle: String {
        switch model.phase {
        case .idle: return "Rahmen setzen & aufnehmen"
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

            Text("Rahmen ziehen und skalieren, Enter startet. Stoppen: roter Knopf unter dem Rahmen, Menüleiste oder ⌥⌘R.")
                .font(.system(size: 11))
                .foregroundColor(dim)
                .fixedSize(horizontal: false, vertical: true)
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
