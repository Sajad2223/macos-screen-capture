import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Output destination, container format, audio-track layout, frame rate, and
/// the editable filename.
struct OutputSettingsView: View {
    @EnvironmentObject var settings: RecordingSettings
    var isRecording: Bool

    private let frameRates = [24, 30, 60]

    var body: some View {
        SectionCard(title: "Output", systemImage: "square.and.arrow.down") {
            EmptyView()
        } content: {
            DetailRow(label: "Format") {
                Picker("", selection: $settings.outputFormat) {
                    ForEach(OutputFormat.allCases) { format in
                        Text(format.rawValue.uppercased()).tag(format)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(isRecording)
            }

            DetailRow(label: "Frame rate") {
                Picker("", selection: $settings.frameRate) {
                    ForEach(frameRates, id: \.self) { rate in
                        Text("\(rate) fps").tag(rate)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(isRecording)
            }

            DetailRow(label: "Audio tracks") {
                Picker("", selection: $settings.audioTrackMode) {
                    ForEach(AudioTrackMode.allCases) { mode in
                        Text(mode == .mixed ? "Mixed" : "Separate").tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .disabled(isRecording)
            }
            Text(settings.audioTrackMode.detail)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .fixedSize(horizontal: false, vertical: true)

            Divider().opacity(0.4)

            // Save location
            VStack(alignment: .leading, spacing: 6) {
                Text("Save to")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack {
                    Image(systemName: "folder")
                        .foregroundStyle(.secondary)
                    Text(settings.outputDirectory.abbreviatedPath)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .font(.callout)
                    Spacer()
                    Button("Change…") { chooseFolder() }
                        .controlSize(.small)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
            }

            // Filename
            VStack(alignment: .leading, spacing: 6) {
                Text("File name")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack {
                    TextField("File name", text: $settings.filename)
                        .textFieldStyle(.roundedBorder)
                        .disabled(isRecording)
                    Text(".\(settings.outputFormat.fileExtension)")
                        .foregroundStyle(.secondary)
                        .font(.callout.monospaced())
                    Button {
                        settings.regenerateFilename()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .help("Generate a fresh timestamped name")
                    .disabled(isRecording)
                }
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.directoryURL = settings.outputDirectory
        panel.message = "Choose where recordings are saved"
        if panel.runModal() == .OK, let url = panel.url {
            settings.outputDirectory = url
        }
    }
}
