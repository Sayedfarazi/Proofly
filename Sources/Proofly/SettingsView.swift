import SwiftUI
import ServiceManagement

private typealias ViewState<Value> = State<Value>

struct SettingsView: View {
    @ViewState private var isAccessibilityGranted = AccessibilityPermission.isGranted
    @ViewState private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @ObservedObject private var hotkeys = HotkeyManager.shared
    @ObservedObject var preferences: WritingEnginePreferences
    @ObservedObject var modelStore: LocalModelStore
    @ViewState private var loginError: String?
    @ViewState private var shortcutEditErrors: [WritingToolsAction: String] = [:]
    @ViewState private var modelToDelete: IndependentModel?
    @ViewState private var isModelLibraryExpanded = false

    init(preferences: WritingEnginePreferences, modelStore: LocalModelStore) {
        self.preferences = preferences
        self.modelStore = modelStore
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                settingsContent
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
            }
            Divider()
            LabeledContent("Total uses on this Mac") {
                Text(hotkeys.usageCount, format: .number).monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
        }
        .font(.callout)
        .frame(minWidth: 420, minHeight: 340)
        .alert("Delete \(modelToDelete?.displayName ?? "model")?", isPresented: Binding(
            get: { modelToDelete != nil }, set: { if !$0 { modelToDelete = nil } }
        ), presenting: modelToDelete) { model in
            Button("Delete", role: .destructive) { modelStore.delete(model) }
            Button("Cancel", role: .cancel) { }
        } message: { model in
            if IndependentModel.retired.contains(model) {
                Text("Proofly will remove the files saved for this model by an earlier version of the app.")
            } else {
                Text("Proofly will remove the downloaded model and its saved versions from this Mac. You can download it again here.")
            }
        }
        .onAppear(perform: refreshAccessibilityStatus)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshAccessibilityStatus()
        }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                refreshAccessibilityStatus()
            }
        }
    }

    private var settingsContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Proofly")
                    .font(.title.weight(.bold))
                    .foregroundStyle(.primary.opacity(0.82))
                Text("by Sayed Farazi").font(.caption).foregroundStyle(.secondary)
                if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                    Text("Version \(version)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Writing engine").font(.headline.weight(.semibold))
                Picker("Writing engine", selection: $preferences.engine) {
                    Text("Independent model").tag(WritingEngine.local)
                    Text("Apple Intelligence").tag(WritingEngine.apple)
                }
                .labelsHidden()
                .pickerStyle(.segmented)

                if preferences.engine == .local {
                    modelControls
                } else if #available(macOS 26.0, *) {
                    Text("On macOS 26 or later, Proofly can use Apple’s on-device model.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("Open Side-by-Side Review…") {
                        AppleReviewWindow.shared.show(action: .proofread, original: nil)
                    }
                } else {
                    Text("Select text in a supported editor and choose Open Apple Writing Tools from the Proofly menu.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Divider()
            Text("Keyboard shortcuts").font(.headline.weight(.semibold))
            ForEach(WritingToolsAction.allCases, id: \.self) { action in
                shortcutRow(action: action)
            }

            Divider()

            accessibilityControls

            Toggle("Launch at login", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, newValue in
                    guard newValue != (SMAppService.mainApp.status == .enabled) else { return }
                    do {
                        try newValue ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                        loginError = SMAppService.mainApp.status == .requiresApproval
                            ? "Approve Proofly in System Settings > General > Login Items." : nil
                    } catch {
                        loginError = error.localizedDescription
                    }
                    launchAtLogin = SMAppService.mainApp.status == .enabled
                }

            if let loginError {
                Text(loginError).font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private var accessibilityControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Circle()
                    .fill(isAccessibilityGranted ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)
                Text(isAccessibilityGranted ? "Accessibility access granted" : "Accessibility access needed")
                Spacer()
                if !isAccessibilityGranted {
                    Button("Open Settings…") {
                        AccessibilityPermission.requestPrompt()
                        AccessibilityPermission.openSystemSettings()
                    }
                }
            }
            if !isAccessibilityGranted {
                DisclosureGroup("Already enabled in System Settings?") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("In Privacy & Security → Accessibility, select the old Proofly entry and click the minus (−) button. Click the plus (+) button, add the copy shown in Finder, and turn it on.")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Show This Copy in Finder", action: AccessibilityPermission.showRunningAppInFinder)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 4)
                }
            }
        }
    }

    private var modelControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Offline model", selection: Binding(
                get: { modelStore.selectedModel },
                set: { modelStore.selectModel($0) }
            )) {
                ForEach(IndependentModel.selectable) { model in
                    Text(model.creditedName).tag(model)
                }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("offlineModelPicker")
            Text(modelStore.state(for: modelStore.selectedModel).status)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("selectedOfflineModelStatus")
            if modelStore.activeModel != modelStore.selectedModel, let activeName = modelStore.activeModelName {
                Text("Proofly is currently using \(activeName).")
                    .foregroundStyle(.secondary)
            }
            DisclosureGroup("Manage Models", isExpanded: $isModelLibraryExpanded) {
                modelLibrary.padding(.top, 4)
            }
            .accessibilityIdentifier("modelLibraryDisclosure")
        }
    }

    private var modelLibrary: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(IndependentModel.selectable) { model in
                let state = modelStore.state(for: model)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(model.creditedName).fontWeight(.medium)
                            .foregroundStyle(Color(nsColor: .labelColor))
                        Text(model.downloadSize).foregroundStyle(.secondary)
                        Spacer()
                        if state.isBusy {
                            Button("Cancel") { modelStore.cancel(model) }
                                .accessibilityLabel("Cancel operation for \(model.displayName)")
                        } else if !state.isInstalled {
                            Button("Download") { modelStore.download(model) }
                                .accessibilityLabel("Download \(model.displayName)")
                        }
                        if state.canDelete {
                            Button("Delete…", role: .destructive) { modelToDelete = model }
                                .accessibilityLabel("Delete \(model.displayName)")
                        }
                    }
                    Text(state.status)
                        .font(.caption)
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        .fixedSize(horizontal: false, vertical: true)
                    if model == .coeditXL || model == .coeditXXL {
                        Link("Noncommercial use · CC BY-NC 4.0", destination: URL(string: "https://creativecommons.org/licenses/by-nc/4.0/")!)
                            .font(.caption)
                    }
                    if state.isBusy {
                        if let progress = state.progress {
                            ProgressView(value: progress)
                                .accessibilityLabel("\(model.displayName) download progress")
                                .accessibilityValue(progress.formatted(.percent))
                        } else {
                            ProgressView().progressViewStyle(.linear)
                                .accessibilityLabel("\(model.displayName) operation in progress")
                        }
                    } else if state.isInstalled && model == modelStore.selectedModel && preferences.engine == .local {
                        HStack {
                            if state.updateAvailable {
                                Button("Install Model Update") { modelStore.download(model) }
                            } else {
                                Button("Check for Model Updates") { modelStore.checkForUpdates(model) }
                            }
                            if state.canRollBack {
                                Button("Restore Previous Version") { modelStore.rollBack(model) }
                            }
                        }
                    }
                }
            }
            ForEach(IndependentModel.retired) { retired in
                let legacyState = modelStore.state(for: retired)
                if legacyState.canDelete {
                    HStack {
                        Text("Previous download · " + retired.displayName)
                            .foregroundStyle(Color(nsColor: .labelColor))
                        Spacer()
                        Button("Delete…", role: .destructive) { modelToDelete = retired }
                            .accessibilityLabel("Delete previous " + retired.displayName + " download")
                    }
                    if legacyState.status.hasPrefix("Could not finish deleting") {
                        Text(legacyState.status).font(.caption).foregroundStyle(Color(nsColor: .secondaryLabelColor))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func shortcutRow(action: WritingToolsAction) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("\(action.displayName):").frame(width: 80, alignment: .leading)
                ShortcutRecorder(combo: Binding(
                    get: { hotkeys.combo(for: action) },
                    set: { shortcutEditErrors[action] = hotkeys.updateCombo($0, for: action) }
                ))
                    .frame(width: 140, height: 24)
            }
            if let error = shortcutEditErrors[action] ?? hotkeys.registrationErrors[action] {
                Text(error).font(.caption).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func refreshAccessibilityStatus() {
        isAccessibilityGranted = AccessibilityPermission.isGranted
    }
}
