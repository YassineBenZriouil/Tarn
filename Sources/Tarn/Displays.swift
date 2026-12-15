import AppKit
import TarnCore

struct Display: Equatable {
    let id: CGDirectDisplayID
    /// Stable across reboots and reconnects, unlike `id`; used to remember per-display choices.
    let uuid: String
    let name: String
    let frame: CGRect

    var status: AgentStatus.Display { .init(uuid: uuid, name: name, isMain: id == CGMainDisplayID()) }

    @MainActor static func current() -> [Display] {
        NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let id = number.uint32Value
            let uuid = CGDisplayCreateUUIDFromDisplayID(id).map { CFUUIDCreateString(nil, $0.takeRetainedValue()) as String }
            return Display(id: id, uuid: uuid ?? String(id), name: screen.localizedName, frame: screen.frame)
        }
    }
}
