import AVFoundation
import Foundation
import UserNotifications

/// Sound played with download-complete and seeding-complete notifications.
enum CompletionSound: String, CaseIterable, Identifiable, Sendable {
    case systemDefault = "Default"
    case chime = "Chime"
    case bell = "Bell"
    case pulse = "Pulse"
    case soft = "Soft"
    case none = "None"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .systemDefault: String(localized: "Default")
        case .chime: String(localized: "Chime")
        case .bell: String(localized: "Bell")
        case .pulse: String(localized: "Pulse")
        case .soft: String(localized: "Soft")
        case .none: String(localized: "None")
        }
    }

    var fileName: String? {
        switch self {
        case .systemDefault, .none: nil
        case .chime: "Chime.caf"
        case .bell: "Bell.caf"
        case .pulse: "Pulse.caf"
        case .soft: "Soft.caf"
        }
    }

    var notificationSound: UNNotificationSound? {
        switch self {
        case .none: return nil
        case .systemDefault: return .default
        default:
            guard let fileName else { return .default }
            return UNNotificationSound(named: UNNotificationSoundName(rawValue: fileName))
        }
    }
}

/// Plays a short preview when choosing a sound in Settings, without interrupting music or PiP playback.
@MainActor
final class SoundPreviewPlayer {
    static let shared = SoundPreviewPlayer()

    func play(_ sound: CompletionSound) {
        guard sound != .none else { return }
        guard let fileName = sound.fileName else {
            AudioServicesPlaySystemSound(1007)
            return
        }
        let name = (fileName as NSString).deletingPathExtension
        let ext = (fileName as NSString).pathExtension
        guard let url = Bundle.main.url(forResource: name, withExtension: ext)
            ?? Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "Sounds")
        else {
            AudioServicesPlaySystemSound(1007)
            return
        }
        var soundID: SystemSoundID = 0
        if AudioServicesCreateSystemSoundID(url as CFURL, &soundID) == kAudioServicesNoError {
            AudioServicesPlaySystemSoundWithCompletion(soundID) {
                AudioServicesDisposeSystemSoundID(soundID)
            }
        } else {
            AudioServicesPlaySystemSound(1007)
        }
    }
}
