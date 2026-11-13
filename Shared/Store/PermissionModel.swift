import Foundation
import AVFoundation
import Observation

/// Microphone permission, shared by iPhone and Mac.
@MainActor @Observable
final class PermissionModel {
    enum Mic { case unknown, granted, denied }

    static let shared = PermissionModel()

    private(set) var mic: Mic = .unknown

    init() { refresh() }

    func refresh() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: mic = .granted
        case .notDetermined: mic = .unknown
        default: mic = .denied
        }
    }

    func requestMic() async {
        _ = await AVCaptureDevice.requestAccess(for: .audio)
        refresh()
    }

    /// Settings deep link; open it with SwiftUI's `openURL`.
    static var settingsURL: URL {
        #if os(macOS)
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!
        #else
        URL(string: "app-settings:")!
        #endif
    }
}
