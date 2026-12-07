import SwiftUI

/// Screen-source configuration: display / window / region pickers plus the
/// screen-capture enable toggle.
struct SourceSelectionView: View {
    @EnvironmentObject var settings: RecordingSettings
    @EnvironmentObject var content: ShareableContentProvider
    @EnvironmentObject var engine: RecorderEngine

    /// While recording, source *type* and most options are locked, but the user
    /// may still switch which display/window is captured.
    var isRecording: Bool

    var body: some View {
        SectionCard(title: "Screen", systemImage: "rectangle.on.rectangle") {
            Toggle("", isOn: $settings.captureScreen)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(isRecording)
        } content: {
            Picker("", selection: $settings.sourceType) {
                ForEach(CaptureSourceType.allCases) { type in
                    Label(type.title, systemImage: type.sfSymbol).tag(type)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .disabled(!settings.captureScreen || isRecording)

            Group {
                switch settings.sourceType {
                case .display: displayPicker
                case .window: windowPicker
                case .region: regionControls
                }
            }
            .disabled(!settings.captureScreen)

            HStack(spacing: 16) {
                Toggle("Show cursor", isOn: $settings.showsCursor)
                    .controlSize(.small)
                Toggle("Hide this app", isOn: $settings.excludeOwnApp)
                    .controlSize(.small)
                    .help("Exclude Screen Recorder’s own windows from the capture.")
                    .disabled(isRecording)
            }
            .toggleStyle(.checkbox)
            .font(.callout)
            .disabled(!settings.captureScreen)
        }
    }

    private var displayPicker: some View {
        HStack {
            Picker("Display", selection: Binding(
                get: { settings.selectedDisplayID ?? content.displays.first?.id },
                set: { settings.selectedDisplayID = $0 }
            )) {
                ForEach(content.displays) { display in
                    Text(display.name).tag(Optional(display.id))
                }
            }
            refreshButton
        }
    }

    private var windowPicker: some View {
        HStack {
            Picker("Window", selection: Binding(
                get: { settings.selectedWindowID ?? content.windows.first?.id },
                set: { settings.selectedWindowID = $0 }
            )) {
                if content.windows.isEmpty {
                    Text("No windows found").tag(Optional<CGWindowID>.none)
                }
                ForEach(content.windows) { window in
                    Text(window.displayName).lineLimit(1).tag(Optional(window.id))
                }
            }
            refreshButton
        }
    }

    private var regionControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Picker("On display", selection: Binding(
                    get: { settings.regionDisplayID ?? content.displays.first?.id },
                    set: { settings.regionDisplayID = $0 }
                )) {
                    ForEach(content.displays) { display in
                        Text(display.name).tag(Optional(display.id))
                    }
                }
                refreshButton
            }
            HStack {
                Button {
                    selectRegion()
                } label: {
                    Label("Select Area…", systemImage: "selection.pin.in.out")
                }
                .disabled(isRecording)

                Spacer()
                if settings.region != .zero {
                    Text("\(Int(settings.region.width)) × \(Int(settings.region.height)) pt")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("Full display")
                        .font(.callout)
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }

    private var refreshButton: some View {
        Button {
            engine.activate()
        } label: {
            Image(systemName: "arrow.clockwise")
        }
        .help("Refresh available displays and windows")
        .disabled(content.isRefreshing)
    }

    private func selectRegion() {
        RegionSelectionController.shared.begin(displayID: settings.regionDisplayID) { rect in
            if let rect {
                settings.region = rect
            }
        }
    }
}
