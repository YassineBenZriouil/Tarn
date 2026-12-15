import Foundation
import TarnCore

/// One file on its way into the library.
struct ImportJob: Identifiable, Equatable {
    enum Phase: Equatable {
        case waiting
        case converting(Double)
        case failed(String)
    }
    let id = UUID()
    let name: String
    let source: URL?
    var phase: Phase

    var isRunning: Bool { if case .failed = phase { return false } else { return true } }
}

/// Imports files one after another and puts each in the library.
@MainActor
final class ImportQueue: ObservableObject {
    @Published var jobs: [ImportJob] = []
    /// Called when the last running import ends.
    var onIdle: () -> Void = {}

    private var worker: Task<Void, Never>?
    private var current: (id: UUID, task: Task<VideoItem, Error>)?
    private var activity: NSObjectProtocol?

    var isBusy: Bool { worker != nil }

    func add(_ urls: [URL]) {
        jobs += urls.map { ImportJob(name: $0.deletingPathExtension().lastPathComponent, source: $0, phase: .waiting) }
        guard worker == nil, jobs.contains(where: { $0.phase == .waiting }) else { return }
        // Without this, macOS slows a hidden app down and the import crawls.
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                         reason: "Importing videos")
        worker = Task {
            while let job = jobs.first(where: { $0.phase == .waiting }) { await run(job) }
            worker = nil
            if let activity { ProcessInfo.processInfo.endActivity(activity) }
            activity = nil
            onIdle()
        }
    }

    /// Cancels a running import, drops a waiting one, or dismisses a failed one.
    func remove(_ id: UUID) {
        if current?.id == id { current?.task.cancel() }
        jobs.removeAll { $0.id == id }
    }

    func showMissedFailures() {
        let missed = MissedFailure.takeAll()
        guard !missed.isEmpty else { return }
        jobs += missed.map { ImportJob(name: $0.name, source: nil, phase: .failed($0.message)) }
    }

    private func run(_ job: ImportJob) async {
        guard let source = job.source else { return }
        set(job.id, .converting(0))
        let quality = Store.state().importQuality
        let report: @Sendable (Double) -> Void = { [weak self] fraction in
            Task { @MainActor [weak self] in self?.set(job.id, .converting(fraction)) }
        }
        let task = Task.detached(priority: .userInitiated) {
            try await Importer.importVideo(from: source, quality: quality, progress: report)
        }
        current = (job.id, task)
        defer { current = nil }
        do {
            let item = try await task.value
            // Cancelled in the moment between finishing and being added.
            guard jobs.contains(where: { $0.id == job.id }) else { return discard(item) }
            do {
                // The library first: the agent must be able to find the video the state names.
                let library = try Store.updateLibrary { $0.insert(item, at: 0) }
                try Store.updateState { state in
                    let hasWallpaper = state.wallpaperID.map { id in library.contains { $0.id == id } } ?? false
                    if !hasWallpaper { state.wallpaperID = item.id }
                }
            } catch {
                if !Store.library().contains(where: { $0.id == item.id }) { discard(item) }
                throw ImportError.plain(error)
            }
            jobs.removeAll { $0.id == job.id }
        } catch is CancellationError {
            jobs.removeAll { $0.id == job.id }
        } catch {
            set(job.id, .failed(error.localizedDescription))
        }
    }

    private func discard(_ item: VideoItem) {
        try? FileManager.default.removeItem(at: item.fileURL)
        try? FileManager.default.removeItem(at: item.thumbnailURL)
    }

    private func set(_ id: UUID, _ phase: ImportJob.Phase) {
        guard let index = jobs.firstIndex(where: { $0.id == id }), jobs[index].phase != phase else { return }
        // Late progress never brings back a job that has already failed.
        if case .failed = jobs[index].phase { return }
        jobs[index].phase = phase
    }
}
