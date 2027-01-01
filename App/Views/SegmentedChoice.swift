import SwiftUI
import UIKit

/// A segmented control whose segments are as wide as their words, so more of them fit than in a segmented `Picker`.
/// Its ideal width shows every word in full, which lets `ViewThatFits` replace it when there is too little room.
struct SegmentedChoice<Value: Hashable>: UIViewRepresentable {
    let label: String
    let options: [Value]
    let title: (Value) -> String
    @Binding var selection: Value

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UISegmentedControl {
        let control = UISegmentedControl(items: options.map(title))
        control.apportionsSegmentWidthsByContent = true
        control.accessibilityLabel = label
        control.addTarget(context.coordinator, action: #selector(Coordinator.changed), for: .valueChanged)
        return control
    }

    func updateUIView(_ control: UISegmentedControl, context: Context) {
        context.coordinator.onChange = { index in
            guard options.indices.contains(index) else { return }
            selection = options[index]
        }
        let typeSize = context.environment.dynamicTypeSize
        if context.coordinator.lastDynamicTypeSize != typeSize {
            context.coordinator.lastDynamicTypeSize = typeSize
            control.setTitleTextAttributes([.font: UIFont.preferredFont(forTextStyle: .footnote)], for: .normal)
        }
        let index = options.firstIndex(of: selection) ?? UISegmentedControl.noSegment
        if control.selectedSegmentIndex != index { control.selectedSegmentIndex = index }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UISegmentedControl, context: Context) -> CGSize? {
        let ideal = uiView.intrinsicContentSize
        guard let width = proposal.width, width.isFinite else { return ideal }
        return CGSize(width: max(width, ideal.width), height: max(ideal.height, 36))
    }

    @MainActor
    final class Coordinator: NSObject {
        var onChange: (Int) -> Void = { _ in }
        var lastDynamicTypeSize: DynamicTypeSize?

        @objc func changed(_ control: UISegmentedControl) {
            onChange(control.selectedSegmentIndex)
        }
    }
}
