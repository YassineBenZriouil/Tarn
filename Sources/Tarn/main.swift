import AppKit
import TarnCore

// One agent per library. The lock is released by the kernel however the process ends.
let lock = open(Paths.root.appendingPathComponent(".agent.lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
guard lock < 0 || flock(lock, LOCK_EX | LOCK_NB) == 0 else { exit(0) }

let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let agent = MainActor.assumeIsolated { Agent() }
app.delegate = agent

// Asked to stop by the system, an installer or a terminal: quit the normal way.
let quitSignals = [SIGTERM, SIGINT].map { number in
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
    source.setEventHandler { NSApp.terminate(nil) }
    source.activate()
    return source
}

MainActor.assumeIsolated { Rehearsal.start(CommandLine.arguments, engine: agent.engine) }
app.run()
