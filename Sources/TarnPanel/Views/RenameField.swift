import AppKit
import SwiftUI

/// The name, edited in place. Return or a click elsewhere keeps it, Esc doesn't.
struct RenameField: NSViewRepresentable {
    let name: String
    let onCommit: (String) -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = FocusingField(string: name)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: YBZ.TextRole.tab.size, weight: .medium)
        field.textColor = NSColor(YBZ.Palette.textPrimary)
        field.cell?.isScrollable = true
        field.cell?.usesSingleLineMode = true
        field.delegate = context.coordinator
        field.setAccessibilityLabel("Name")
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) { context.coordinator.parent = self }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: RenameField
        private var isDone = false

        init(_ parent: RenameField) { self.parent = parent }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.insertNewline(_:)): finish { parent.onCommit(control.stringValue) }
            case #selector(NSResponder.cancelOperation(_:)): finish { parent.onCancel() }
            default: return false
            }
            return true
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            let name = field.stringValue
            // Not while SwiftUI is in the middle of taking the field away.
            DispatchQueue.main.async { self.finish { self.parent.onCommit(name) } }
        }

        private func finish(_ action: () -> Void) {
            guard !isDone else { return }
            isDone = true
            action()
        }
    }

    private final class FocusingField: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window != nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                window.makeFirstResponder(self)
                guard let editor = self.currentEditor() as? NSTextView else { return }
                editor.insertionPointColor = NSColor(YBZ.Palette.textPrimary)
                editor.selectedTextAttributes = [.backgroundColor: NSColor(YBZ.Palette.selection),
                                                 .foregroundColor: NSColor(YBZ.Palette.textPrimary)]
                editor.selectAll(nil)
            }
        }
    }
}
