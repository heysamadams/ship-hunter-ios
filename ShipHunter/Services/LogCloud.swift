import Foundation
import Observation

/// Keeps the flight log the same on Sam's iPad and iPhone, through their own iCloud Drive (Sam, 2026-12-31). gPad's writing stays on each device.
/// Every device writes only files of its own, one for each month, and takes in those of the others. So two devices never write the same file, and what
/// both changed while offline is put together by `FlightLog.merge`. The log on the device stays the one that counts: without iCloud it works as before.
@MainActor @Observable
final class LogCloud {
    enum State { case off, waiting, on, unavailable }
    private(set) var state = State.off

    @ObservationIgnored private let log: FlightLog
    @ObservationIgnored private let settings: AppSettings
    @ObservationIgnored private var folder: URL?
    @ObservationIgnored private var query: NSMetadataQuery?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var taken: [String: Date] = [:]      // the files of other devices that were read, and how new they were then
    @ObservationIgnored private var sending: Task<Void, Never>?
    /// All reading and writing of the files, one after the other and never on the main thread: iCloud can make it wait.
    @ObservationIgnored private let files = DispatchQueue(label: "flight-log-icloud", qos: .utility)

    init(log: FlightLog, settings: AppSettings) {
        self.log = log
        self.settings = settings
        log.onSave = { [weak self] in self?.send() }
        // Signed in to iCloud, out of it, or iCloud Drive switched: look again.
        NotificationCenter.default.addObserver(forName: .NSUbiquityIdentityDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop(); self?.apply() }
        }
    }

    /// Starts or stops, as Settings says.
    func apply() {
        guard settings.flightTimerOn && settings.logCloudOn else { stop(); return }
        guard state == .off || state == .unavailable else { return }
        state = .waiting
        files.async { [weak self] in
            // nil while iCloud Drive is off, or in a build without the iCloud capability.
            let folder = FileManager.default.url(forUbiquityContainerIdentifier: nil)?.appendingPathComponent("FlightLog", isDirectory: true)
            if let folder { try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
            DispatchQueue.main.async { self?.found(folder) }
        }
    }

    private func stop() {
        sending?.cancel(); sending = nil
        query?.stop(); query = nil
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        folder = nil
        taken = [:]
        state = .off
    }

    private func found(_ folder: URL?) {
        guard state == .waiting else { return }      // switched off meanwhile
        guard let folder else { state = .unavailable; return }
        self.folder = folder
        state = .on
        let q = NSMetadataQuery()
        q.searchScopes = [NSMetadataQueryUbiquitousDataScope]
        q.predicate = NSPredicate(format: "%K LIKE 'log-*.json'", NSMetadataItemFSNameKey)
        for n in [Notification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate] {
            observers.append(NotificationCenter.default.addObserver(forName: n, object: q, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.look() }
            })
        }
        query = q
        q.start()
        send()
    }

    // MARK: - From the others

    /// Takes in every file of another device that is new or changed, and asks for the ones that aren't here yet.
    private func look() {
        guard let q = query else { return }
        q.disableUpdates()
        defer { q.enableUpdates() }
        for case let item as NSMetadataItem in q.results {
            guard let url = item.value(forAttribute: NSMetadataItemURLKey) as? URL else { continue }
            let name = url.lastPathComponent
            guard !name.hasPrefix("log-\(Self.device)-") else { continue }
            guard item.value(forAttribute: NSMetadataUbiquitousItemDownloadingStatusKey) as? String == NSMetadataUbiquitousItemDownloadingStatusCurrent else {
                try? FileManager.default.startDownloadingUbiquitousItem(at: url)      // comes back here as an update
                continue
            }
            let changed = item.value(forAttribute: NSMetadataItemFSContentChangeDateKey) as? Date ?? .distantPast
            guard taken[name] != changed else { continue }
            taken[name] = changed
            files.async { [weak self] in
                var saved: FlightLog.Saved?
                NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: nil) { at in
                    saved = (try? Data(contentsOf: at)).flatMap { try? JSONDecoder().decode(FlightLog.Saved.self, from: $0) }
                }
                let read = saved
                DispatchQueue.main.async {
                    guard let self, self.state == .on else { return }
                    if let read { self.log.merge(read) } else { self.taken[name] = nil }      // tried again with the next update
                }
            }
        }
    }

    // MARK: - To the others

    /// A moment after a change, so a few taps go together.
    private func send() {
        guard state == .on else { return }
        sending?.cancel()
        sending = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2)) } catch { return }
            self?.sendNow()
        }
    }

    /// Writes this device's files, but only the months that changed. Also when the app goes to the background, where a change can't wait.
    func sendNow() {
        sending?.cancel(); sending = nil
        guard state == .on, let folder else { return }
        let parts = log.parts(), device = Self.device
        files.async {
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys      // the same log is always the same file
            for (part, saved) in parts {
                let url = folder.appendingPathComponent("log-\(device)-\(part).json")
                guard let data = try? encoder.encode(saved), (try? Data(contentsOf: url)) != data else { continue }
                NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: nil) { at in
                    try? data.write(to: at, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                }
            }
        }
    }

    /// This installation's own name for its files. Left out of backups: a new iPad set up from the old one's backup must not write the same files.
    private static let device: String = {
        var file = FlightLog.savedFile.deletingLastPathComponent().appendingPathComponent("log-device.txt")
        if let id = try? String(contentsOf: file, encoding: .utf8), UUID(uuidString: id) != nil { return id }
        let id = UUID().uuidString
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? id.write(to: file, atomically: true, encoding: .utf8)
        var v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? file.setResourceValues(v)
        return id
    }()
}
