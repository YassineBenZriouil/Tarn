import AppKit

let arguments = Arguments(CommandLine.arguments)

MainActor.assumeIsolated {
    if arguments.isBackground { BackgroundImport.run(arguments.imports) }

    let app = NSApplication.shared
    if let directory = arguments.snapshotDirectory {
        app.setActivationPolicy(.prohibited)
        Snapshots.render(to: directory)
        exit(0)
    }
    app.setActivationPolicy(PanelController.isOffscreen ? .prohibited : .accessory)
    let controller = PanelController(anchor: arguments.anchor, files: arguments.imports)
    app.delegate = controller
    controller.start()
    withExtendedLifetime(controller) { app.run() }
}
