import Foundation
import Combine
import CryptoKit
import Darwin

enum IndependentModel: String, CaseIterable, Identifiable, Sendable {
    case coeditXL = "coedit-xl"
    case coeditXXL = "coedit-xxl"
    case gemma31B = "gemma-4-31B"
    // Retain historical identities so upgrades can remove their files on request.
    case qwen35_27B = "qwen3.5-27B"
    case gemmaE4B = "gemma-4-E4B"
    case gemma26BA4B = "gemma-4-26B-A4B"

    static let firstLaunchDefault: Self = .coeditXL
    static let selectable: [Self] = [.coeditXL, .coeditXXL, .gemma31B]
    static let retired: [Self] = [.qwen35_27B, .gemmaE4B, .gemma26BA4B]
    var id: Self { self }
    var displayName: String {
        switch self {
        case .coeditXL: return "CoEdIT-XL"
        case .coeditXXL: return "CoEdIT-XXL"
        case .qwen35_27B: return "Qwen3.5 27B"
        case .gemma31B: return "Gemma 4 31B"
        case .gemmaE4B: return "Gemma 4 E4B"
        case .gemma26BA4B: return "Gemma 4 26B A4B"
        }
    }
    var creditedName: String {
        switch self {
        case .coeditXL, .coeditXXL: return displayName + " [Grammarly]"
        case .qwen35_27B: return displayName + " [Alibaba]"
        case .gemma31B, .gemmaE4B, .gemma26BA4B: return displayName + " [Google DeepMind]"
        }
    }
    var repository: String {
        switch self {
        case .coeditXL: return "nvhf/coedit-xl-Q6_K-GGUF"
        case .coeditXXL: return "Sarrusha/coedit-xxl-Q8_0-GGUF"
        case .qwen35_27B: return "unsloth/Qwen3.5-27B-GGUF"
        case .gemma31B, .gemmaE4B, .gemma26BA4B: return "unsloth/" + rawValue + "-it-GGUF"
        }
    }
    var filename: String {
        switch self {
        case .coeditXL: return "coedit-xl-q6_k.gguf"
        case .coeditXXL: return "coedit-xxl-q8_0.gguf"
        case .qwen35_27B: return "Qwen3.5-27B-Q4_K_M.gguf"
        case .gemma31B, .gemmaE4B: return rawValue + "-it-Q4_K_M.gguf"
        case .gemma26BA4B: return rawValue + "-it-UD-Q4_K_M.gguf"
        }
    }
    var modelID: String { repository + "/" + filename }
    var downloadSize: String { String(format: "%.2f GB", Double(baseline.size) / 1_000_000_000) }

    var baseline: ModelRelease {
        switch self {
        case .coeditXL:
            return ModelRelease(revision: "aa888433bbe34002c6ead85be9da4e6887b850e7",
                sha256: "88cc998feb638695d720ad7249b1c4b15fa0fe1b648a56be9cde29b2f42cbc52", size: 2_339_448_640)
        case .coeditXXL:
            return ModelRelease(revision: "2d21d21bb6b66a8d0683e1b5d3cdd612e4509b11",
                sha256: "cf2f06ec32bbe00306eec63f296f1e5f9b603bb3464dc5c8ce4b160f3abf1d1d", size: 11_833_574_304)
        case .qwen35_27B:
            return ModelRelease(revision: "3221f178a6b842d04f1fb42f1c413534adcc0a6a",
                sha256: "84b5f7f112156d63836a01a69dc3f11a6ba63b10a23b8ca7a7efaf52d5a2d806", size: 16_740_812_704)
        case .gemma31B:
            return ModelRelease(revision: "c1ac76e99d5513b141e8adde7288b85c3f9c32ec",
                sha256: "38bd64c852c4b460434cc7162fa9bdcf242faf86502581a754cb72956bb17f84", size: 18_323_733_440)
        case .gemmaE4B:
            return ModelRelease(revision: "bfc15c382204943c3a8fff0c750b94ae2364d7a3",
                sha256: "85a896a047553e842f25297ee5b031d64ff30147d9c4af17b1e4b394cd1fab87", size: 4_977_171_584)
        case .gemma26BA4B:
            return ModelRelease(revision: "c099eb48e663fd284577b04978a94ffccb261841",
                sha256: "f2c28b3dc4776931ac6f879e11f203dec637ea0f14267a86ec8f6165f63f293f", size: 16_947_541_728)
        }
    }

    func directory(in root: URL) -> URL {
        // Keep the existing 31B manifest, opt-out and rollback files in place.
        self == .gemma31B ? root : root.appendingPathComponent(rawValue, isDirectory: true)
    }
}

struct ModelRelease: Codable, Equatable, Sendable {
    let revision: String
    let sha256: String
    let size: Int64

    var valid: Bool {
        let hex = CharacterSet(charactersIn: "0123456789abcdef")
        return revision.count == 40 && sha256.count == 64 &&
            revision.unicodeScalars.allSatisfy(hex.contains) && sha256.unicodeScalars.allSatisfy(hex.contains) &&
            size > 0 && size <= 24 * 1024 * 1024 * 1024
    }

    func sourceURL(for model: IndependentModel) -> URL {
        URL(string: "https://huggingface.co/\(model.repository)/resolve/\(revision)/\(model.filename)")!
    }

    func localURL(in directory: URL) -> URL { directory.appendingPathComponent(sha256 + ".gguf") }

    func isInstalled(in directory: URL) -> Bool {
        valid && matchesFileSize(at: localURL(in: directory))
    }

    fileprivate func matchesFileSize(at url: URL) -> Bool {
        guard let attrs = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]) else { return false }
        return attrs.isRegularFile == true && attrs.isSymbolicLink != true && attrs.fileSize == Int(size)
    }

    static func latest(for model: IndependentModel) async throws -> ModelRelease {
        struct Metadata: Decodable {
            struct File: Decodable {
                struct LFS: Decodable { let size: Int64; let sha256: String }
                let rfilename: String
                let lfs: LFS?
            }
            let id: String
            let sha: String
            let siblings: [File]
        }
        let url = URL(string: "https://huggingface.co/api/models/\(model.repository)?blobs=true")!
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        let (bytes, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw TextEditingError(message: "The publisher could not be reached. Try checking again later.")
        }
        let metadata = try JSONDecoder().decode(Metadata.self, from: bytes)
        guard metadata.id == model.repository, let file = metadata.siblings.first(where: { $0.rfilename == model.filename })?.lfs else {
            throw TextEditingError(message: "The publisher did not list the expected model file.")
        }
        let release = ModelRelease(revision: metadata.sha, sha256: file.sha256, size: file.size)
        guard release.valid else { throw TextEditingError(message: "The publisher returned invalid model metadata.") }
        return release
    }

    func verify(_ file: URL) async throws {
        guard valid, matchesFileSize(at: file) else {
            throw TextEditingError(message: "The model download has an unexpected file size.")
        }
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var digest = SHA256()
        while true {
            try Task.checkCancellation()
            guard let data = try handle.read(upToCount: 4_194_304), !data.isEmpty else { break }
            digest.update(data: data)
        }
        guard digest.finalize().map({ String(format: "%02x", $0) }).joined() == sha256 else {
            throw TextEditingError(message: "The model download failed the publisher’s SHA-256 check.")
        }
    }
}

final class ModelTransfer: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let model: IndependentModel
    private let release: ModelRelease
    private let partial: URL
    private let configuration: URLSessionConfiguration
    private let report: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var cancelled = false
    private var task: URLSessionDataTask?
    private var continuation: CheckedContinuation<URL, Error>?
    // URLSession serializes our delegate callbacks.
    private var output: FileHandle?
    private var received: Int64 = 0
    private var lastPercent = -1
    private var failure: Error?

    init(_ release: ModelRelease, for model: IndependentModel, staging: URL,
         configuration: URLSessionConfiguration = .ephemeral, report: @escaping @Sendable (Double) -> Void) {
        self.release = release
        self.model = model
        self.partial = staging.appendingPathComponent(UUID().uuidString + ".partial")
        self.configuration = configuration
        self.report = report
    }

    func run() async throws -> URL {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
                var request = URLRequest(url: release.sourceURL(for: model))
                request.cachePolicy = .reloadIgnoringLocalCacheData
                let task = session.dataTask(with: request)
                self.continuation = continuation
                let shouldCancel = lock.withLock {
                    self.task = task
                    return cancelled
                }
                task.resume()
                if shouldCancel { task.cancel() }
            }
        } onCancel: {
            let task = self.lock.withLock {
                self.cancelled = true
                return self.task
            }
            task?.cancel()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, http.url?.scheme == "https" else {
            failure = TextEditingError(message: "Model download failed. Check your internet connection and try again.")
            completionHandler(.cancel)
            return
        }
        do {
            try Data().write(to: partial, options: .withoutOverwriting)
            output = try FileHandle(forWritingTo: partial)
            completionHandler(.allow)
        } catch {
            failure = error
            completionHandler(.cancel)
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard failure == nil, let output else { return }
        do {
            received += Int64(data.count)
            guard received <= release.size else {
                throw TextEditingError(message: "The download exceeded the publisher’s file size.")
            }
            try output.write(contentsOf: data)
            let percent = Int(received * 100 / release.size)
            if percent != lastPercent {
                lastPercent = percent
                report(Double(percent) / 100)
            }
        } catch {
            failure = error
            dataTask.cancel()
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        session.finishTasksAndInvalidate()
        lock.withLock { self.task = nil }
        do {
            try output?.close()
            if let error = failure ?? error { throw error }
            guard received == release.size else {
                throw TextEditingError(message: "The model download ended before the file was complete.")
            }
            continuation?.resume(returning: partial)
        } catch {
            try? FileManager.default.removeItem(at: partial)
            continuation?.resume(throwing: error)
        }
        continuation = nil
    }
}

@MainActor
final class LocalModelStore: ObservableObject {
    typealias Fetch = @Sendable (IndependentModel, ModelRelease, @escaping @Sendable (Double) -> Void) async throws -> URL
    static let shared: LocalModelStore = {
        let arguments = CommandLine.arguments
        if let flag = arguments.firstIndex(of: "--release-test-models") {
            guard arguments.indices.contains(flag + 1), arguments.contains("-ProoflySkipFirstLaunchModelSetup"),
                  UserDefaults.standard.bool(forKey: "ProoflySkipFirstLaunchModelSetup"),
                  let directory = isolatedTestDirectory(arguments[flag + 1]) else {
                preconditionFailure("The release test needs an isolated temporary model directory.")
            }
            // Bypass regular storage discovery, previous-app migration and the user's
            // trial cache. Model preferences for this process use their own suite.
            let defaults = UserDefaults(suiteName: "org.proofly.validation." + UUID().uuidString)!
            return LocalModelStore(directory: directory, defaults: defaults,
                                   validate: { try await LocalTextEditor.validate($0) })
        }
        return LocalModelStore(directory: storageDirectory(in: AppDataMigration.supportDirectory,
            appID: Bundle.main.bundleIdentifier ?? AppDataMigration.appID), defaults: .standard,
            trialCache: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
                .appendingPathComponent(AppDataMigration.appID).appendingPathComponent("ModelTrials"),
            validate: { try await LocalTextEditor.validate($0) })
    }()

    static func isolatedTestDirectory(_ path: String) -> URL? {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
        let url = URL(fileURLWithPath: path, isDirectory: true).resolvingSymlinksInPath().standardizedFileURL
        guard path.hasPrefix("/"), url.path.hasPrefix(root.path + "/"),
              (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }
        return url
    }

    @Published private(set) var selectedModel: IndependentModel
    private let defaults: UserDefaults?
    private let installations: [IndependentModel: ModelInstallation]
    private var observations: Set<AnyCancellable> = []
    private var enabled = false
    private static let preferenceKey = "independentModel"
    private static let firstLaunchKey = "firstLaunchOfflineModelSetup"
    // Earlier releases also used XL. Only resume a transfer enrolled by this setup.
    private static let pendingFirstLaunch = "pending-coedit-xl-v2"
    private var automaticManagementAllowed: Bool { defaults?.bool(forKey: "ProoflySkipFirstLaunchModelSetup") != true }

    init(directory: URL, defaults: UserDefaults? = nil, trialCache: URL? = nil,
         baseline: (IndependentModel) -> ModelRelease = { $0.baseline },
         latest: @escaping @Sendable (IndependentModel) async throws -> ModelRelease = { try await ModelRelease.latest(for: $0) },
         fetch: Fetch? = nil,
         validate: @escaping @Sendable (URL) async throws -> Void) {
        self.defaults = defaults
        installations = Dictionary(uniqueKeysWithValues: IndependentModel.allCases.map { model in
            let family = model.directory(in: directory)
            let installation = ModelInstallation(model: model, directory: family, baseline: baseline(model),
                trialCache: trialCache, latest: { try await latest(model) }, fetch: { release, progress in
                    if let fetch { return try await fetch(model, release, progress) }
                    return try await ModelTransfer(release, for: model,
                        staging: ModelInstallation.stagingDirectory(in: family), report: progress).run()
                }, validate: validate)
            return (model, installation)
        })
        let saved = defaults?.string(forKey: Self.preferenceKey)
        selectedModel = IndependentModel.selectable.first { $0.rawValue == saved } ?? .firstLaunchDefault
        if automaticManagementAllowed, IndependentModel.retired.contains(where: { $0.rawValue == saved }) {
            defaults?.set(selectedModel.rawValue, forKey: Self.preferenceKey)
        }
        for installation in installations.values {
            installation.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &observations)
        }
    }

    private var selected: ModelInstallation { installations[selectedModel]! }
    private var active: ModelInstallation? {
        if selected.installedModel != nil { return selected }
        // The original 31B directory can also contain the older, still usable Ministral model.
        let offered = IndependentModel.selectable.compactMap { installations[$0] }
        return offered.first { $0.installedModel != nil } ?? offered.first { $0.modelURL != nil }
    }

    var modelURL: URL? { active?.modelURL }
    var activeModel: IndependentModel? { active?.installedModel }
    var activeModelName: String? { active?.installedName }
    var selectedModelURL: URL? { selected.modelURL }
    var status: String { selected.status }
    var progress: Double? { selected.progress }
    var isBusy: Bool { selected.isBusy }
    var updateAvailable: Bool { selected.updateAvailable }
    var canRollBack: Bool { selected.canRollBack }

    func selectModel(_ model: IndependentModel) {
        guard IndependentModel.selectable.contains(model), model != selectedModel else { return }
        selected.setEnabled(false)
        selectedModel = model
        defaults?.set(model.rawValue, forKey: Self.preferenceKey)
        if automaticManagementAllowed { selected.setEnabled(enabled) }
    }

    // Only the full menu-bar app invokes this. CLI and validation helpers do not perform first-launch setup.
    func prepareForAppLaunch(persistedPreferenceKeys: Set<String>) {
        guard let defaults, automaticManagementAllowed else { return }
        let target = installations[.firstLaunchDefault]!
        let setup = defaults.string(forKey: Self.firstLaunchKey)
        if setup == nil {
            let hasPriorModels = installations.values.contains { $0.hasPriorSetup }
            // AppKit may create its own window or menu-bar settings before this delegate runs.
            // The lifetime count is deliberately retained across an otherwise clean reinstall.
            let knownPreferences = ["writingEngine", Self.preferenceKey, "didImportWritingPreferencesV1"]
            let hasPriorSettings = persistedPreferenceKeys.contains { knownPreferences.contains($0) || $0.hasPrefix("hotkeyCombo.") }
            guard !hasPriorModels, !hasPriorSettings else {
                defaults.set("finished", forKey: Self.firstLaunchKey)
                return
            }
            defaults.set(Self.pendingFirstLaunch, forKey: Self.firstLaunchKey)
            rememberSelection()
        } else if let setup, ["pending", "pending-31B", "pending-coedit-xl", "pending-coedit-xxl"].contains(setup) {
            // Do not treat a pending setup for a previous default as a request for a new model.
            defaults.set("finished", forKey: Self.firstLaunchKey)
            return
        }
        guard defaults.string(forKey: Self.firstLaunchKey) == Self.pendingFirstLaunch else { return }
        if target.isPaused || target.installedModel != nil {
            defaults.set("finished", forKey: Self.firstLaunchKey)
            return
        }
        target.download(explicit: false)
    }

    func setEnabled(_ value: Bool) {
        enabled = value
        guard automaticManagementAllowed else { return }
        if value { rememberSelection() }
        selected.setEnabled(value)
    }

    static func storageDirectory(in support: URL, appID: String) -> URL {
        ModelInstallation.storageDirectory(in: support, appID: appID)
    }

    struct ModelState {
        let isInstalled: Bool
        let canDelete: Bool
        let isBusy: Bool
        let progress: Double?
        let status: String
        let updateAvailable: Bool
        let canRollBack: Bool
    }

    func state(for model: IndependentModel) -> ModelState {
        let install = installations[model]!
        return ModelState(isInstalled: install.installedModel != nil, canDelete: install.hasManagedFiles || install.isBusy,
                          isBusy: install.isBusy, progress: install.progress, status: install.rowStatus,
                          updateAvailable: install.updateAvailable, canRollBack: install.canRollBack)
    }

    private func rememberSelection() {
        guard let defaults else { return }
        let saved = defaults.string(forKey: Self.preferenceKey)
        guard !IndependentModel.selectable.contains(where: { $0.rawValue == saved }) else { return }
        defaults.set(selectedModel.rawValue, forKey: Self.preferenceKey)
    }

    func download(_ model: IndependentModel) {
        guard IndependentModel.selectable.contains(model) else { return }
        rememberSelection()
        installations[model]?.download()
    }

    func delete(_ model: IndependentModel) {
        rememberSelection()
        installations[model]?.delete()
    }
    func cancel(_ model: IndependentModel) { installations[model]?.cancel() }
    func checkForUpdates(_ model: IndependentModel) {
        guard IndependentModel.selectable.contains(model) else { return }
        installations[model]?.checkForUpdates()
    }
    func rollBack(_ model: IndependentModel) {
        guard IndependentModel.selectable.contains(model) else { return }
        installations[model]?.rollBack()
    }

    func download() { if enabled { selected.download() } }
    func cancel() { selected.cancel() }
    func checkForUpdates() { if enabled { selected.checkForUpdates() } }
    func rollBack() { if enabled { selected.rollBack() } }
}

@MainActor
private final class ModelInstallation: ObservableObject {
    typealias Fetch = @Sendable (ModelRelease, @escaping @Sendable (Double) -> Void) async throws -> URL
    private let model: IndependentModel
    var installedModel: IndependentModel? { installed?.isCurrentModel == true ? model : nil }
    var installedName: String? { installed.map { $0.isCurrentModel ? model.displayName : "Ministral 3 3B" } }

    @Published private(set) var status = "Preparing local model…"
    @Published private(set) var progress: Double?
    @Published private(set) var isBusy = false
    @Published private(set) var updateAvailable = false
    @Published private(set) var canRollBack = false
    @Published private(set) var modelURL: URL?

    private struct Installation: Codable, Equatable {
        // Older releases only managed Ministral. Their manifests did not include a model identity.
        let modelID: String?
        let active: ModelRelease
        let previous: ModelRelease?

        static func read(from directory: URL, for model: IndependentModel = .gemma31B) -> Self? {
            guard let data = try? Data(contentsOf: directory.appendingPathComponent("installed.json")),
                  let state = try? JSONDecoder().decode(Self.self, from: data),
                  state.modelID == model.modelID || (model == .gemma31B && state.modelID == nil && state.active.size <= 4_294_967_296),
                  state.active.isInstalled(in: directory) else { return nil }
            return state
        }

        var isCurrentModel: Bool { modelID != nil }
    }
    private let directory: URL
    private let trialCache: URL?
    private let baseline: ModelRelease
    private let fetch: Fetch
    private let latest: @Sendable () async throws -> ModelRelease
    private let validate: @Sendable (URL) async throws -> Void
    private var installed: Installation?
    private var candidate: ModelRelease?
    private var enabled: Bool?
    private var worker: Task<Void, Never>?
    private var generation = UUID()
    private var epochFile: URL { directory.appendingPathComponent("deletion-generation") }
    private var diskGeneration: Data? { try? Data(contentsOf: epochFile) }
    var isPaused: Bool { FileManager.default.fileExists(atPath: marker.path) }
    @Published private(set) var hasManagedFiles = false
    var hasPriorSetup: Bool {
        hasManagedFiles || modelURL != nil || isPaused || FileManager.default.fileExists(atPath: manifest.path)
            || FileManager.default.fileExists(atPath: epochFile.path)
    }
    nonisolated static func stagingDirectory(in directory: URL) -> URL {
        directory.appendingPathComponent("TransferStaging", isDirectory: true)
    }
    private var staging: URL { Self.stagingDirectory(in: directory) }
    private var marker: URL { directory.appendingPathComponent("download-paused") }
    private var manifest: URL { directory.appendingPathComponent("installed.json") }

    init(model: IndependentModel, directory: URL, baseline: ModelRelease, trialCache: URL?,
         latest: @escaping @Sendable () async throws -> ModelRelease,
         fetch: @escaping Fetch,
         validate: @escaping @Sendable (URL) async throws -> Void) {
        self.model = model
        self.directory = directory
        self.trialCache = trialCache
        self.baseline = baseline
        self.latest = latest
        self.fetch = fetch
        self.validate = validate
        apply(Installation.read(from: directory, for: model))
        refreshFiles()
        status = readyStatus
    }

    private func path(for release: ModelRelease) -> URL { release.localURL(in: directory) }
    private func fileExists(_ release: ModelRelease) -> Bool { release.isInstalled(in: directory) }

    static func storageDirectory(in support: URL, appID: String) -> URL {
        let current = support.appendingPathComponent(appID).appendingPathComponent("Models")
        let old = support.appendingPathComponent(AppDataMigration.previousID).appendingPathComponent("Models")
        let fm = FileManager.default
        let pause = "download-paused"
        func canMigrate() -> Bool {
            Installation.read(from: current) == nil &&
                !fm.fileExists(atPath: current.appendingPathComponent(pause).path) &&
                !fm.fileExists(atPath: current.appendingPathComponent("deletion-generation").path)
        }
        guard appID == AppDataMigration.appID, canMigrate() else { return current }
        let oldState = Installation.read(from: old)
        guard oldState != nil || fm.fileExists(atPath: old.appendingPathComponent(pause).path) else { return current }

        do {
            return try withDirectoryLock(in: current) {
                guard canMigrate() else { return current }
                guard let oldState else {
                    try Data().write(to: current.appendingPathComponent(pause), options: .withoutOverwriting)
                    return current
                }
                let stage = current.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try fm.createDirectory(at: stage, withIntermediateDirectories: false)
                defer { try? fm.removeItem(at: stage) }
                let previous = oldState.previous.flatMap { $0.isInstalled(in: old) ? $0 : nil }
                for release in [oldState.active, previous].compactMap({ $0 }) where !release.isInstalled(in: current) {
                    // These content-addressed files are immutable. Both apps can use the same bytes independently.
                    let source = release.localURL(in: old)
                    let destination = release.localURL(in: current)
                    do {
                        try fm.linkItem(at: source, to: destination)
                    } catch {
                        if release.isInstalled(in: current) { continue }
                        // An old cache can reside on another volume. Publish its copy only after it is complete.
                        let staged = release.localURL(in: stage)
                        try fm.copyItem(at: source, to: staged)
                        try fm.linkItem(at: staged, to: destination)
                    }
                }
                let record = stage.appendingPathComponent("installed.json")
                try JSONEncoder().encode(Installation(modelID: oldState.modelID, active: oldState.active, previous: previous)).write(to: record)
                // A hard link publishes the complete manifest atomically and keeps any competing installation.
                try fm.linkItem(at: record, to: current.appendingPathComponent("installed.json"))
                return current
            }
        } catch {
            if !canMigrate() { return current }
            // Continue using the existing local cache if migration could not finish, then retry next launch.
            return old
        }
    }
    private var readyStatus: String {
        guard let state = installed else { return "\(model.displayName) is available to download (\(model.downloadSize))." }
        if !state.isCurrentModel { return "Ministral 3 3B is installed. \(model.displayName) is available (\(model.downloadSize))." }
        return "\(model.displayName) ready · \(state.active.revision.prefix(8))"
    }
    var rowStatus: String {
        if installed == nil, status == readyStatus || status.hasPrefix("Automatic download paused.") {
            let files = hasManagedFiles ? "Saved files · Not installed" : "Not downloaded"
            return isPaused ? files + " · Automatic download paused" : files
        }
        if let installed, installed.isCurrentModel {
            let short = "Installed · " + installed.active.revision.prefix(8)
            if status == readyStatus { return short }
            if status == readyStatus + " · Up to date" { return short + " · Up to date" }
        }
        return status
    }

    private func apply(_ state: Installation?) {
        installed = state
        modelURL = state.map { path(for: $0.active) }
        canRollBack = state?.isCurrentModel == true && (state?.previous.map(fileExists) ?? false)
        candidate = state?.isCurrentModel == false ? baseline : nil
        updateAvailable = candidate != nil
    }

    func setEnabled(_ value: Bool) {
        guard enabled != value else { return }
        enabled = value
        // Switching engines or model selections does not cancel an ongoing family operation.
        guard value, !isBusy else { return }
        if isPaused {
            let button = installed == nil ? "Download Model" : "Install Model Update"
            status = "Automatic download paused. Choose \(button) to install \(model.displayName)."
        } else if installed?.isCurrentModel == true {
            checkForUpdates()
        }
    }

    private func managedFiles() throws -> [URL] {
        let fm = FileManager.default
        func entries(_ folder: URL) throws -> [URL] {
            guard fm.fileExists(atPath: folder.path) else { return [] }
            let attributes = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard attributes.isDirectory == true, attributes.isSymbolicLink != true else { return [] }
            return try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        }
        func file(_ path: URL) throws -> Bool {
            let attrs = try path.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            return attrs.isRegularFile == true || attrs.isSymbolicLink == true
        }
        let contents = try entries(directory)
        var protected = Set<String>()
        var result: [URL] = []
        // The 31B directory also holds the previous application's archived Ministral weights.
        for record in contents where ["installed.json", "installed-ministral-3b.json"].contains(record.lastPathComponent) {
            guard let attrs = try? record.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  attrs.isRegularFile == true, attrs.isSymbolicLink != true, (attrs.fileSize ?? 0) < 64_000,
                  let data = try? Data(contentsOf: record),
                  let history = try? JSONDecoder().decode(Installation.self, from: data) else { continue }
            if record.lastPathComponent == manifest.lastPathComponent && history.modelID == model.modelID {
                result.append(record)
            } else {
                for release in [history.active, history.previous].compactMap({ $0 }) {
                    protected.insert(release.sha256 + ".gguf")
                }
            }
        }
        for url in contents where !protected.contains(url.lastPathComponent) {
            let name = url.deletingPathExtension().lastPathComponent
            let hash = name.range(of: #"^[0-9a-f]{64}$"#, options: .regularExpression) != nil
            let oldTransfer = UUID(uuidString: name) != nil
            if url.pathExtension == "gguf", hash || oldTransfer, try file(url) { result.append(url) }
        }
        for url in try entries(staging) where UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil {
            if ["gguf", "partial"].contains(url.pathExtension), try file(url) { result.append(url) }
        }
        if let trialCache {
            for revision in try entries(trialCache)
                where revision.lastPathComponent.range(of: #"^[0-9a-f]{40}$"#, options: .regularExpression) != nil {
                for url in try entries(revision) where url.lastPathComponent == model.filename {
                    if try file(url) { result.append(url) }
                }
            }
        }
        return result
    }

    private func refreshFiles() {
        hasManagedFiles = installedModel != nil || ((try? !managedFiles().isEmpty) ?? false)
    }

    func delete() {
        stop()
        do {
            try Self.withDirectoryLock(in: directory) {
                let files = try managedFiles()
                // The marker keeps automatic installs off across relaunches. The generation
                // fences an older process even if the user explicitly downloads again later.
                try Data().write(to: marker, options: .atomic)
                try Data(UUID().uuidString.utf8).write(to: epochFile, options: .atomic)
                for file in files {
                    do { try FileManager.default.removeItem(at: file) }
                    catch let error as CocoaError where error.code == .fileNoSuchFile { continue }
                }
            }
            apply(Installation.read(from: directory, for: model))
            refreshFiles()
            status = "Automatic download paused. Choose Download to install " + model.displayName + "."
        } catch {
            apply(Installation.read(from: directory, for: model))
            refreshFiles()
            status = "Could not finish deleting " + model.displayName + ". " + error.localizedDescription
        }
    }

    func cancel() {
        guard isBusy else { return }
        if installed?.isCurrentModel != true {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try Data().write(to: marker, options: .atomic)
            } catch {
                stop()
                status = "Cancelled for this session. Could not save the download preference."
                return
            }
        }
        stop()
        status = installed == nil ? "Download cancelled. Choose Download to try again." : readyStatus
    }

    private func stop() {
        generation = UUID()
        worker?.cancel()
        worker = nil
        isBusy = false
        progress = nil
    }

    private func perform(_ action: @escaping @MainActor (UUID) async throws -> Void) {
        guard !isBusy else { return }
        let token = UUID()
        generation = token
        isBusy = true
        worker = Task {
            guard generation == token, !Task.isCancelled else { return }
            do { try await action(token) }
            catch {
                if generation == token {
                    status = installed == nil ? error.localizedDescription : readyStatus + ". " + error.localizedDescription
                }
            }
            if generation == token { isBusy = false; progress = nil; worker = nil }
        }
    }

    func checkForUpdates() {
        guard let current = installed, current.isCurrentModel else { return }
        perform { [self] token in
            status = "Checking the model publisher for an update…"
            let release = try await latest()
            guard release.valid else { throw TextEditingError(message: "Invalid model revision.") }
            guard token == generation else { return }
            candidate = release.sha256 == current.active.sha256 ? nil : release
            updateAvailable = candidate != nil
            status = updateAvailable ? "Publisher update available · \(release.revision.prefix(8))" : readyStatus + " · Up to date"
        }
    }

    func download(explicit: Bool = true) {
        guard !isBusy, let release = candidate ?? (installed == nil ? baseline : nil) else { return }
        var automaticLease: FileHandle?
        let diskToken: Data?
        do {
            diskToken = try Self.withDirectoryLock(in: directory) {
                if isPaused {
                    guard explicit else { throw TextEditingError(message: "Automatic download paused.") }
                    try FileManager.default.removeItem(at: marker)
                }
                if !explicit {
                    // Two normal app instances can observe a pending first-launch download.
                    // Hold a separate lock through validation; the OS releases it if this copy quits.
                    let url = directory.appendingPathComponent("automatic-download.lock")
                    let fd = open(url.path, O_RDWR | O_CREAT | O_NOFOLLOW, S_IRUSR | S_IWUSR)
                    guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                    let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                    guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
                        throw TextEditingError(message: "Another copy of Proofly is downloading this model.")
                    }
                    automaticLease = handle
                }
                try Self.ensureDirectory(staging)
                return diskGeneration
            }
        } catch {
            status = error.localizedDescription
            return
        }
        perform { [self, automaticLease] token in
            defer { try? automaticLease?.close() }
            let fm = FileManager.default
            let file = try await verifiedModel(release, token: token)
            defer { try? fm.removeItem(at: file) }
            try Task.checkCancellation()
            status = "Checking model compatibility…"
            try await validate(file)
            try Task.checkCancellation()
            guard token == generation else { return }
            try publish(release, staged: file, diskToken: diskToken)
            status = readyStatus
        }
    }

    private func verifiedModel(_ release: ModelRelease, token: UUID) async throws -> URL {
        let trial = trialCache?.appendingPathComponent(release.revision).appendingPathComponent(model.filename)
        for source in [path(for: release), trial].compactMap({ $0 }) where release.matchesFileSize(at: source) {
            status = "Verifying cached \(model.displayName)…"
            if let file = try await Self.verifiedCopy(of: source, release: release, in: staging) { return file }
        }
        try Task.checkCancellation()
        status = "Downloading \(model.displayName)…"
        progress = 0
        let downloaded = try await fetch(release) { [weak self] fraction in
            Task { @MainActor in
                guard let self, self.generation == token, self.progress != nil else { return }
                self.progress = fraction
            }
        }
        defer { try? FileManager.default.removeItem(at: downloaded) }
        try Task.checkCancellation()
        progress = nil
        status = "Verifying model checksum…"
        // Stage on the installation volume so the final rename is atomic even for an external home folder.
        let staged = staging.appendingPathComponent(UUID().uuidString + ".gguf")
        do {
            try await Self.stageDownload(downloaded, at: staged, release: release)
            return staged
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
    }

    nonisolated private static func stageDownload(_ downloaded: URL, at staged: URL, release: ModelRelease) async throws {
        try FileManager.default.moveItem(at: downloaded, to: staged)
        try await release.verify(staged)
    }

    nonisolated private static func verifiedCopy(of source: URL, release: ModelRelease, in directory: URL) async throws -> URL? {
        let staged = directory.appendingPathComponent(UUID().uuidString + ".gguf")
        do {
            // APFS clones give the installed model independent, copy-on-write bytes.
            if clonefile(source.path, staged.path, 0) != 0 {
                try FileManager.default.copyItem(at: source, to: staged)
            }
            try await release.verify(staged)
            return staged
        } catch {
            try? FileManager.default.removeItem(at: staged)
            try Task.checkCancellation()
            return nil
        }
    }

    private static func ensureDirectory(_ directory: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let attrs = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard attrs.isDirectory == true, attrs.isSymbolicLink != true else {
            throw TextEditingError(message: "The model storage directory could not be verified.")
        }
    }

    private static func withDirectoryLock<T>(in directory: URL, _ operation: () throws -> T) throws -> T {
        try Self.ensureDirectory(directory)
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        return try operation()
    }

    private func publish(_ release: ModelRelease, staged: URL?, diskToken: Data?) throws {
        try Self.withDirectoryLock(in: directory) {
            guard !isPaused, diskGeneration == diskToken else {
                apply(Installation.read(from: directory, for: model))
                throw TextEditingError(message: "The model installation changed during this operation.")
            }
            try publishLocked(release, staged: staged)
            refreshFiles()
        }
    }

    private func publishLocked(_ release: ModelRelease, staged: URL?) throws {
        let actual = Installation.read(from: directory, for: model)
        if let actual, actual.isCurrentModel, actual.active == release {
            apply(actual)
            return
        }
        guard actual == installed else {
            apply(actual)
            throw TextEditingError(message: "The installed model changed in another copy of Proofly. Try again.")
        }
        if let installed, !installed.isCurrentModel {
            let legacy = directory.appendingPathComponent("installed-ministral-3b.json")
            try JSONEncoder().encode(installed).write(to: legacy, options: .atomic)
        }
        if let staged, rename(staged.path, path(for: release).path) != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        let previous = installed?.isCurrentModel == true ? installed : nil
        let state = Installation(modelID: model.modelID, active: release, previous: previous?.active)
        try JSONEncoder().encode(state).write(to: manifest, options: .atomic)
        apply(state)
        if let obsolete = previous?.previous, obsolete.valid, obsolete.sha256 != state.active.sha256,
           obsolete.sha256 != state.previous?.sha256 {
            try? FileManager.default.removeItem(at: path(for: obsolete))
        }
    }

    func rollBack() {
        guard !isBusy, let old = installed, old.isCurrentModel, let previous = old.previous, fileExists(previous) else { return }
        let diskToken = diskGeneration
        perform { [self] token in
            status = "Verifying previous model…"
            let file = path(for: previous)
            try await previous.verify(file)
            try await validate(file)
            try Task.checkCancellation()
            guard generation == token else { return }
            try publish(previous, staged: nil, diskToken: diskToken)
            status = readyStatus
        }
    }

}
