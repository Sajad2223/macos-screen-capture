import SwiftUI

/// A non-blocking banner shown above the controls when a required permission is
/// missing, with one-tap actions to request access or open System Settings.
struct PermissionsBanner: View {
    @EnvironmentObject var permissions: PermissionsManager
    @EnvironmentObject var settings: RecordingSettings

    private var needsScreen: Bool {
        (settings.captureScreen || settings.captureSystemAudio) && !permissions.screenRecording.isGranted
    }
    private var needsMic: Bool {
        settings.captureMicrophone && !permissions.microphone.isGranted
    }

    var body: some View {
        if needsScreen || needsMic {
            VStack(spacing: 8) {
                if needsScreen {
                    permissionRow(
                        icon: "rectangle.dashed.badge.record",
                        title: "Screen Recording access is required",
                        status: permissions.screenRecording,
                        requestTitle: "Allow…",
                        request: { Task { await permissions.requestScreenRecording() } },
                        openSettings: { permissions.openScreenRecordingSettings() }
                    )
                }
                if needsMic {
                    permissionRow(
                        icon: "mic.badge.xmark",
                        title: "Microphone access is required",
                        status: permissions.microphone,
                        requestTitle: "Allow…",
                        request: { Task { await permissions.requestMicrophone() } },
                        openSettings: { permissions.openMicrophoneSettings() }
                    )
                }
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.orange.opacity(0.12))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.orange.opacity(0.3))
            )
        }
    }

    @ViewBuilder
    private func permissionRow(icon: String,
                               title: String,
                               status: PermissionStatus,
                               requestTitle: String,
                               request: @escaping () -> Void,
                               openSettings: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(.orange)
                .font(.title3)
            Text(title)
                .font(.callout.weight(.medium))
            Spacer()
            if status == .denied {
                Button("Open Settings", action: openSettings)
                    .controlSize(.small)
            } else {
                Button(requestTitle, action: request)
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}
