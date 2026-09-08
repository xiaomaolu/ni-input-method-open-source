import AppKit
import SwiftUI

struct ModelAutocompleteField: NSViewRepresentable {
    @Binding var text: String
    let suggestions: [String]
    let prompt: String

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSComboBox {
        let comboBox = NSComboBox()
        comboBox.delegate = context.coordinator
        comboBox.isEditable = true
        comboBox.isSelectable = true
        comboBox.completes = true
        comboBox.usesDataSource = false
        comboBox.placeholderString = prompt
        comboBox.numberOfVisibleItems = 10
        comboBox.setContentHuggingPriority(.defaultLow, for: .horizontal)
        comboBox.setContentCompressionResistancePriority(
            .defaultLow,
            for: .horizontal
        )
        comboBox.setAccessibilityLabel("候选模型")
        context.coordinator.updateSuggestions(suggestions, in: comboBox)
        comboBox.stringValue = text
        return comboBox
    }

    func updateNSView(_ comboBox: NSComboBox, context: Context) {
        context.coordinator.parent = self
        context.coordinator.updateSuggestions(suggestions, in: comboBox)
        if comboBox.stringValue != text {
            comboBox.stringValue = text
        }
    }

    final class Coordinator: NSObject, NSComboBoxDelegate {
        var parent: ModelAutocompleteField
        private var displayedSuggestions: [String] = []

        init(parent: ModelAutocompleteField) {
            self.parent = parent
        }

        @MainActor
        func updateSuggestions(_ values: [String], in comboBox: NSComboBox) {
            guard displayedSuggestions != values else { return }
            displayedSuggestions = values
            comboBox.removeAllItems()
            comboBox.addItems(withObjectValues: values)
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let comboBox = notification.object as? NSComboBox else { return }
            parent.text = comboBox.stringValue
        }

        func comboBoxSelectionDidChange(_ notification: Notification) {
            guard let comboBox = notification.object as? NSComboBox else { return }
            parent.text = comboBox.stringValue
        }
    }
}
