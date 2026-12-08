import AppKit

if CommandLine.arguments.dropFirst().first == "--uninstall" {
    Task { @MainActor in
        exit(ProoflyRemoval.confirmAndRemove { try LifetimeUsage.shared.preserve() })
    }
    NSApplication.shared.run()
    exit(1)
}

if Bundle.main.bundleIdentifier == AppDataMigration.appID {
    AppDataMigration.importPreferences()
}

if CommandLine.arguments.contains("--accessibility-status") {
    let granted = AccessibilityPermission.isGranted
    print(granted ? "Accessibility granted" : "Accessibility permission required")
    exit(granted ? 0 : 1)
}

if let processIndex = CommandLine.arguments.firstIndex(of: "--process-text") {
    guard CommandLine.arguments.count > processIndex + 1,
          let action = WritingToolsAction(rawValue: CommandLine.arguments[processIndex + 1]) else {
        print("Usage: Proofly --process-text proofread|rewrite [--engine local|apple] [--model path] < input.txt")
        exit(2)
    }
    let input = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) ?? ""
    Task { @MainActor in
        do {
            let arguments = CommandLine.arguments
            var engine = WritingEnginePreferences.shared.engine
            var modelFile: URL?
            var index = processIndex + 2
            while index < arguments.count {
                guard index + 1 < arguments.count else {
                    throw TextEditingError(message: "Expected a value for \(arguments[index]).")
                }
                let value = arguments[index + 1]
                switch arguments[index] {
                case "--engine":
                    switch value {
                    case "apple": engine = .apple
                    case "local": engine = .local
                    default: throw TextEditingError(message: "Choose apple or local.")
                    }
                case "--model":
                    modelFile = URL(fileURLWithPath: value)
                default:
                    throw TextEditingError(message: "Unknown option \(arguments[index]).")
                }
                index += 2
            }
            if modelFile != nil && engine != .local {
                throw TextEditingError(message: "--model is available with the local engine.")
            }
            let result = try await TextRevision.revise(input, action: action, engine: engine, modelFile: modelFile)
            FileHandle.standardOutput.write(Data(result.utf8))
            exit(0)
        } catch {
            FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
            exit(1)
        }
    }
    RunLoop.main.run()
    exit(1)
}

if CommandLine.arguments.contains("--dump-menu") {
    MenuDumper.run()
    exit(0)
}

if let triggerIndex = CommandLine.arguments.firstIndex(of: "--trigger") {
    guard CommandLine.arguments.count > triggerIndex + 1,
          let action = WritingToolsAction(rawValue: CommandLine.arguments[triggerIndex + 1]) else {
        print("Usage: Proofly --trigger proofread|rewrite")
        exit(2)
    }
    let diagnosticApp = NSApplication.shared
    diagnosticApp.setActivationPolicy(.accessory)
    Task { @MainActor in
        let result = await WritingToolsAutomator.trigger(action)
        print(result.message(for: action))
        fflush(stdout)
        if case .previewReady = result,
           let panel = diagnosticApp.windows.first(where: { $0.isVisible && $0 is NSPanel }) {
            for await _ in NotificationCenter.default.notifications(named: NSWindow.willCloseNotification, object: panel) {
                break
            }
        }
        exit(result.succeeded ? 0 : 1)
    }
    diagnosticApp.run()
    exit(1)
}

let delegate = AppDelegate()
let app = NSApplication.shared
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
