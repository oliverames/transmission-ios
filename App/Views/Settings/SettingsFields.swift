import SwiftUI

/// What a field shows while someone edits it, next to the value it stands for.
/// Only typed text is saved, and a change from elsewhere, such as a stepper, replaces what is shown.
struct FieldDraft: Equatable {
    var shown = ""
    /// The text that needs no saving: it came from the value or was already saved.
    private var saved = ""
    /// The value after the last save, which can differ from the typed text when it was out of range.
    private var value = ""

    mutating func show(_ newValue: String) {
        shown = newValue
        saved = newValue
        value = newValue
    }

    mutating func valueChanged(to newValue: String) {
        if newValue != value { show(newValue) }
    }

    /// Hands typed text to `store`, which returns the value that came of it.
    mutating func save(_ store: (String) -> String) {
        guard shown != saved else { return }
        saved = shown
        value = store(shown)
    }
}

/// Keeps edits local until typing pauses or the field loses focus, so a half-typed address or port
/// never reaches the running session.
struct CommittedTextField: View {
    private let title: String
    @Binding private var text: String
    private let axis: Axis
    private let isSecure: Bool
    private let isNumber: Bool

    @State private var draft = FieldDraft()
    @FocusState private var isFocused: Bool

    init(_ title: String, text: Binding<String>, axis: Axis = .horizontal, isSecure: Bool = false, isNumber: Bool = false) {
        self.title = title
        _text = text
        self.axis = axis
        self.isSecure = isSecure
        self.isNumber = isNumber
    }

    var body: some View {
        Group {
            if isSecure {
                SecureField(title, text: $draft.shown)
            } else {
                TextField(title, text: $draft.shown, axis: axis)
            }
        }
        .focused($isFocused)
        .keyboardType(isNumber ? .numberPad : .default)
        .onSubmit(commit)
        .onAppear { draft.show(text) }
        .onDisappear(perform: commit)
        .onChange(of: text) { _, newValue in
            if isFocused { draft.valueChanged(to: newValue) } else { draft.show(newValue) }
        }
        .onChange(of: isFocused) { _, focused in
            if !focused {
                commit()
                draft.show(text)
            }
        }
        .task(id: draft.shown) {
            // A password is stored only when the field is left, not each time typing pauses.
            guard isFocused, !isSecure else { return }
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { commit() }
        }
    }

    private func commit() {
        draft.save { typed in
            text = typed
            return text
        }
    }
}

/// Ends typing, because the number pad has no Return key. It sits in the row, where it covers nothing.
private struct DoneTypingButton: View {
    let isTyping: FocusState<Bool>.Binding

    var body: some View {
        Button("Done") { isTyping.wrappedValue = false }
            .buttonStyle(.borderless)
            .fontWeight(.semibold)
            .fixedSize()
    }
}

struct CommittedPortField: View {
    private let title: String
    @Binding private var port: Int
    @FocusState private var isTyping: Bool

    init(_ title: String, port: Binding<Int>) {
        self.title = title
        _port = port
    }

    var body: some View {
        HStack(spacing: 12) {
            CommittedTextField(title, text: Binding(
                get: { String(port) },
                set: { newValue in
                    if let value = Int(newValue), (1...65_535).contains(value) { port = value }
                }
            ), isNumber: true)
            .focused($isTyping)
            .multilineTextAlignment(.trailing)
            .frame(minWidth: 80)
            .fixedSize()
            if isTyping { DoneTypingButton(isTyping: $isTyping) }
        }
    }
}

/// A speed to type, with a stepper for small changes. While someone types, Done takes the stepper's place.
struct SpeedField: View {
    private let title: LocalizedStringResource
    @Binding private var speed: Int
    private let range: ClosedRange<Int>
    private let step: Int
    @FocusState private var isTyping: Bool
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    init(_ title: LocalizedStringResource, speed: Binding<Int>, in range: ClosedRange<Int>, step: Int) {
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
                ), isNumber: true)
                .focused($isTyping)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(minWidth: 60)
                .fixedSize()
                .accessibilityLabel(Text("\(title) in kilobytes per second", comment: "The variable is Download or Upload."))
                Text("KB/s")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            if isTyping {
                // The size of the stepper, so nothing moves.
                DoneTypingButton(isTyping: $isTyping)
                    .frame(minWidth: 94, minHeight: 32)
            } else {
                Stepper(title, value: $speed, in: range, step: step)
                    .labelsHidden()
                    .accessibilityValue("\(speed) KB/s")
            }
        }
    }
}
