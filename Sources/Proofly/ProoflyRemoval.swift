import AppKit
import ServiceManagement

/// Called only by the separate release uninstaller, after an explicit confirmation.
struct ProoflyRemoval {
    static let domains = [AppDataMigration.appID, AppDataMigration.previousID]
    let library: URL
    let applicationDirectories: [URL]

    static var currentUser: Self {
        let fm = FileManager.default
        return Self(library: fm.urls(for: .libraryDirectory, in: .userDomainMask)[0],
                    applicationDirectories: [.localDomainMask, .userDomainMask].compactMap {
                        fm.urls(for: .applicationDirectory, in: $0).first
                    })
    }

    var dataLocations: [URL] {
        var paths: [URL] = []
        for id in Self.domains {
            for category in ["Application Support", "Caches", "HTTPStorages", "WebKit"] {
                paths.append(library.appendingPathComponent(category).appendingPathComponent(id))
            }
            paths.append(library.appendingPathComponent("Saved Application State/\(id).savedState"))
            paths.append(library.appendingPathComponent("Cookies/\(id).binarycookies"))
        }
        return paths
    }

    func installedApplications() throws -> [URL] {
        var apps: [URL] = []
        let names = [("Proofly.app", AppDataMigration.appID), ("Proofly Preview.app", AppDataMigration.previousID)]
        for directory in applicationDirectories {
            for (name, id) in names {
                let app = directory.appendingPathComponent(name)
                guard FileManager.default.fileExists(atPath: app.path) else { continue }
                let info = try app.resourceValues(forKeys: [.isSymbolicLinkKey, .isDirectoryKey])
                guard info.isSymbolicLink == false, info.isDirectory == true,
                      Bundle(url: app)?.bundleIdentifier == id else { continue }
                apps.append(app)
            }
        }
        return apps
    }

    func remove(apps: [URL], preserveCount: () throws -> Int, clearPreferences: () -> Void,
                trash: (URL) throws -> Void) throws -> Int {
        // Save the lifetime total before touching any legacy preference domain. Keep the
        // executable until last so an interrupted removal can be retried with the same command.
        let count = try preserveCount()
        for path in dataLocations where FileManager.default.fileExists(atPath: path.path) {
            try trash(path)
        }
        clearPreferences()
        for app in apps { try trash(app) }
        return count
    }

    @MainActor static func confirmAndRemove(preserveCount: () throws -> Int) -> Int32 {
        let application = NSApplication.shared
        application.setActivationPolicy(.accessory)
        application.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Uninstall Proofly?"
        alert.informativeText = "Move Proofly, its downloaded models and its caches to the Trash, and reset Proofly settings for this Mac account. This also removes data from Proofly Preview. Save any open review first. Your lifetime use count will be kept."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Uninstall").hasDestructiveAction = true
        guard alert.runModal() == .alertSecondButtonReturn else { return 0 }
        do {
            let lockURL = FileManager.default.temporaryDirectory.appendingPathComponent("Proofly-install-\(getuid()).lock")
            let handle = open(lockURL.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
            guard handle >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            defer { close(handle) }
            guard flock(handle, LOCK_EX | LOCK_NB) == 0 else {
                throw TextEditingError(message: "A Proofly installation or removal is in progress. Try again after it finishes.")
            }
            let plan = currentUser
            let apps = try plan.installedApplications()
            let others = domains.flatMap(NSRunningApplication.runningApplications(withBundleIdentifier:))
                .filter { $0.processIdentifier != getpid() && !$0.isTerminated }
            for other in others {
                guard other.terminate() else { throw TextEditingError(message: "Quit Proofly and run the uninstaller again.") }
            }
            let end = Date().addingTimeInterval(12)
            while others.contains(where: { !$0.isTerminated }), Date() < end {
                RunLoop.current.run(until: Date().addingTimeInterval(0.1))
            }
            guard others.allSatisfy(\.isTerminated) else {
                throw TextEditingError(message: "Close the open Proofly review, quit Proofly and try again.")
            }
            if [.enabled, .requiresApproval].contains(SMAppService.mainApp.status) {
                try SMAppService.mainApp.unregister()
            }
            let count = try plan.remove(apps: apps, preserveCount: preserveCount,
                clearPreferences: {
                    for id in domains { UserDefaults.standard.removePersistentDomain(forName: id) }
                    UserDefaults.standard.synchronize()
                }, trash: { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) })
            print("Proofly was removed. Lifetime uses kept: \(count). Empty the Trash when you want to reclaim the disk space.")
            return 0
        } catch {
            let failure = NSAlert(error: error)
            failure.informativeText += "\nYou can run the uninstaller again. Items already moved are in the Trash."
            failure.runModal()
            return 1
        }
    }
}
