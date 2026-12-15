import AppKit

/// `--background`: imports with no window, then exits. 1 if anything failed, with the reasons
/// on stderr and kept for the next panel to show.
@MainActor
enum BackgroundImport {
    static func run(_ files: [URL]) -> Never {
        guard !files.isEmpty else { exit(0) }
        // Both signals are about showing or closing a panel, and there's none: the import goes on.
        signal(SIGTERM, SIG_IGN)
        signal(SIGUSR1, SIG_IGN)
        let queue = ImportQueue()
        queue.onIdle = {
            let failures = queue.missedFailures
            for failure in failures {
                MissedFailure.record(failure)
                FileHandle.standardError.write(Data("\(failure.name): \(failure.message)\n".utf8))
            }
            exit(failures.isEmpty ? 0 : 1)
        }
        queue.add(files)
        while true { RunLoop.main.run(mode: .default, before: .distantFuture) }
    }
}

extension ImportQueue {
    var missedFailures: [MissedFailure] {
        jobs.compactMap { if case .failed(let message) = $0.phase { MissedFailure(name: $0.name, message: message) } else { nil } }
    }
}
