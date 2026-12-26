import SwiftUI

/// One option in a menu. The system draws the checkmark, lines up the titles, and tells VoiceOver which is selected.
struct MenuChoice: View {
    private let title: String
    private let subtitle: String?
    private let color: Color?
    private let isSelected: Bool
    private let action: () -> Void

    init(_ title: String, subtitle: String? = nil, color: Color? = nil, isSelected: Bool, action: @escaping () -> Void) {
        self.title = title
        self.subtitle = subtitle
        self.color = color
        self.isSelected = isSelected
        self.action = action
    }

    var body: some View {
        Toggle(isOn: Binding(get: { isSelected }, set: { _ in action() })) {
            Text(title)
            if let subtitle {
                Text(subtitle)
            }
            // Menus ignore SwiftUI colors, so the dot carries its own.
            if let color, let dot = UIImage(systemName: "circle.fill")?.withTintColor(UIColor(color), renderingMode: .alwaysOriginal) {
                Image(uiImage: dot)
            }
        }
    }
}
