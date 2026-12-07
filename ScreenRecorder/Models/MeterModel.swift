import Foundation

/// Isolated, high-frequency level state. Kept separate from `RecorderEngine` so
/// that ~30 Hz meter updates only re-render the meter views, not the whole UI.
@MainActor
final class MeterModel: ObservableObject {
    @Published var mic = AudioMixer.Levels()
    @Published var system = AudioMixer.Levels()

    func update(mic: AudioMixer.Levels, system: AudioMixer.Levels) {
        if mic != self.mic { self.mic = mic }
        if system != self.system { self.system = system }
    }
}
