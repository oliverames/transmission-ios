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

    /// Saves typed text first, so a step starts from the number in the field.
    mutating func step(by amount: Int, in range: ClosedRange<Int>, _ store: (String) -> String) {
        save(store)
        guard let current = Int(value) else { return }
        show(store(String(min(max(current + amount, range.lowerBound), range.upperBound))))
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

    private let sharedDraft: Binding<FieldDraft>?

    @State private var ownDraft = FieldDraft()
    @FocusState private var isFocused: Bool

    init(_ title: String, text: Binding<String>, axis: Axis = .horizontal, isSecure: Bool = false, isNumber: Bool = false, draft: Binding<FieldDraft>? = nil) {
        self.title = title
        _text = text
        self.axis = axis
        self.isSecure = isSecure
        self.isNumber = isNumber
        sharedDraft = draft
    }

    private var draft: Binding<FieldDraft> { sharedDraft ?? $ownDraft }

    var body: some View {
        Group {
            if isSecure {
                SecureField(title, text: draft.shown)
            } else {
                TextField(title, text: draft.shown, axis: axis)
            }
        }
        .focused($isFocused)
        .keyboardType(isNumber ? .numberPad : .default)
        .toolbar {
            // The number pad has no Return key. Without the check, every field on the page would add a button.
            if isNumber && isFocused {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { isFocused = false }
                }
            }
        }
        .onSubmit(commit)
        .onAppear { draft.wrappedValue.show(text) }
        .onDisappear(perform: commit)
        .onChange(of: text) { _, newValue in
            if isFocused { draft.wrappedValue.valueChanged(to: newValue) } else { draft.wrappedValue.show(newValue) }
        }
        .onChange(of: isFocused) { _, focused in
            if !focused {
                commit()
                draft.wrappedValue.show(text)
            }
        }
        .task(id: draft.wrappedValue.shown) {
            // A password is stored only when the field is left, not each time typing pauses.
            guard isFocused, !isSecure else { return }
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { commit() }
        }
    }

    private func commit() {
        draft.wrappedValue.save { typed in
            text = typed
            return text
        }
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
        ), isNumber: true)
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
    @State private var draft = FieldDraft()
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
                    set: { _ = store($0) }
                ), isNumber: true, draft: $draft)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .frame(minWidth: 60)
                .fixedSize()
                .accessibilityLabel("\(title) in kilobytes per second")
                Text("KB/s")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            Stepper(
                title,
                onIncrement: speed < range.upperBound ? { draft.step(by: step, in: range, store) } : nil,
                onDecrement: speed > range.lowerBound ? { draft.step(by: -step, in: range, store) } : nil
            )
            .labelsHidden()
            .accessibilityValue("\(speed) KB/s")
        }
    }

    private func store(_ typed: String) -> String {
        if let number = Int(typed) { speed = min(max(number, range.lowerBound), range.upperBound) }
        return String(speed)
    }
}
