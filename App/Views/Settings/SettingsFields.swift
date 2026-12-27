import SwiftUI

/// Keeps edits local until typing pauses or the field loses focus, so a half-typed address or port
/// never reaches the running session.
struct CommittedTextField: View {
    private let title: String
    @Binding private var text: String
    private let axis: Axis
    private let isSecure: Bool

    @State private var editedText = ""
    @FocusState private var isFocused: Bool

    init(_ title: String, text: Binding<String>, axis: Axis = .horizontal, isSecure: Bool = false) {
        self.title = title
        _text = text
        self.axis = axis
        self.isSecure = isSecure
    }

    var body: some View {
        Group {
            if isSecure {
                SecureField(title, text: $editedText)
            } else {
                TextField(title, text: $editedText, axis: axis)
            }
        }
        .focused($isFocused)
        .onSubmit(commit)
        .onAppear { editedText = text }
        .onDisappear(perform: commit)
        .onChange(of: text) { _, newValue in
            if !isFocused { editedText = newValue }
        }
        .onChange(of: isFocused) { _, focused in
            if !focused {
                commit()
                editedText = text
            }
        }
        .task(id: editedText) {
            // A password is stored only when the field is left, not each time typing pauses.
            guard isFocused, !isSecure else { return }
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { commit() }
        }
    }

    private func commit() {
        if editedText != text { text = editedText }
    }
}

struct CommittedPortField: View {
    private let title: String
    @Binding private var port: Int

    init(_ title: String, port: Binding<Int>) {
        self.title = title
        _port = port
    }

    var body: some View {
        CommittedTextField(title, text: Binding(
            get: { String(port) },
            set: { newValue in
                if let value = Int(newValue), (1...65_535).contains(value) { port = value }
            }
        ))
        .keyboardType(.numberPad)
        .multilineTextAlignment(.trailing)
        .frame(minWidth: 80)
        .fixedSize()
    }
}

/// A speed to type, with a stepper for small changes.
struct SpeedField: View {
    private let title: String
    @Binding private var speed: Int
    private let range: ClosedRange<Int>
    private let step: Int
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(_ title: String, speed: Binding<Int>, in range: ClosedRange<Int>, step: Int) {
        self.title = title
        _speed = speed
        self.range = range
        self.step = step
    }

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        layout {
            Text(title)
            if !dynamicTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
            HStack(spacing: 4) {
                CommittedTextField("\(range.lowerBound)", text: Binding(
                    get: { String(speed) },
                    set: { if let typed = Int($0) { speed = min(max(typed, range.lowerBound), range.upperBound) } }
                ))
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(minWidth: 60)
                .fixedSize()
                .accessibilityLabel("\(title) in kilobytes per second")
                Text("KB/s")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            Stepper(title, value: $speed, in: range, step: step)
                .labelsHidden()
                .accessibilityValue("\(speed) KB/s")
        }
    }
}
