import Combine
import Foundation

enum WritingEngine: String {
    case local
    case apple
}

@MainActor
final class WritingEnginePreferences: ObservableObject {
    static let shared = WritingEnginePreferences()
    private let defaults: UserDefaults
    private static let key = "writingEngine"

    @Published var engine: WritingEngine {
        didSet {
            defaults.set(engine.rawValue, forKey: Self.key)
        }
    }

    init(defaults: UserDefaults = .standard, macOSMajorVersion: Int = ProcessInfo.processInfo.operatingSystemVersion.majorVersion) {
        self.defaults = defaults
        let firstLaunchEngine: WritingEngine = macOSMajorVersion >= 26 ? .apple : .local
        engine = defaults.string(forKey: Self.key).flatMap(WritingEngine.init(rawValue:)) ?? firstLaunchEngine
    }
}
