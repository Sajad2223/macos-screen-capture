import SwiftUI

/// System-audio and microphone toggles, the input-device picker, and the live
/// level meters for both sources.
struct AudioSettingsView: View {
    @EnvironmentObject var settings: RecordingSettings
    @EnvironmentObject var audioDevices: AudioDeviceProvider
    @EnvironmentObject var engine: RecorderEngine
    @EnvironmentObject var meters: MeterModel

    var isRecording: Bool

    var body: some View {
        SectionCard(title: "Audio", systemImage: "waveform") {
            EmptyView()
        } content: {
            // System audio
            VStack(spacing: 10) {
                HStack {
                    Toggle(isOn: $settings.captureSystemAudio) {
                        Label("System Audio", systemImage: "speaker.wave.2.fill")
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(isRecording)
                    Spacer()
                }
                if settings.captureSystemAudio {
                    LabeledMeter(
                        title: "Output",
                        systemImage: "speaker.wave.2.fill",
                        amplitude: meters.system.rms,
                        peak: meters.system.peak,
                        isMuted: engine.isSystemMuted,
                        tint: .blue,
                        muteAction: isRecording ? { engine.toggleSystemMute() } : nil
                    )
                }
            }

            Divider().opacity(0.4)

            // Microphone
            VStack(spacing: 10) {
                HStack {
                    Toggle(isOn: $settings.captureMicrophone) {
                        Label("Microphone", systemImage: "mic.fill")
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .disabled(isRecording)
                    Spacer()
                }

                if settings.captureMicrophone {
                    Picker("Input", selection: Binding(
                        get: { engine.activeMicrophoneID ?? settings.selectedMicrophoneID ?? audioDevices.devices.first?.id },
                        set: { newValue in
                            if let id = newValue { engine.selectMicrophone(id: id) }
                        }
                    )) {
                        if audioDevices.devices.isEmpty {
                            Text("No input devices").tag(Optional<String>.none)
                        }
                        ForEach(audioDevices.devices) { device in
                            Text(device.name).tag(Optional(device.id))
                        }
                    }
                    .help(isRecording ? "Switch microphone live during recording" : "Choose a microphone input")

                    LabeledMeter(
                        title: "Microphone",
                        systemImage: "mic.fill",
                        amplitude: meters.mic.rms,
                        peak: meters.mic.peak,
                        isMuted: engine.isMicMuted,
                        tint: .green,
                        muteAction: isRecording ? { engine.toggleMicMute() } : nil
                    )
                }
            }
        }
    }
}
