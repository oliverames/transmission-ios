import SwiftUI
import UIKit

/// The icons in Resources. Each one is an Icon Composer file, so iOS draws its dark, clear and tinted versions.
enum AppIcon: String, CaseIterable, Identifiable {
    case original, glass, black, red, blue, green

    var id: Self { self }

    /// `nil` is the icon that the app comes with.
    var alternateName: String? { self == .original ? nil : "AppIcon\(rawValue.capitalized)" }
    var previewName: String { "IconPreview\(rawValue.capitalized)" }

    var title: LocalizedStringResource {
        switch self {
        case .original: "Original"
        case .glass: "Glass"
        case .black: "Black"
        case .red: "Red"
        case .blue: "Blue"
        case .green: "Green"
        }
    }

    init(alternateName: String?) {
        self = Self.allCases.first { $0.alternateName == alternateName } ?? .original
    }
}

struct AppIconSettingsView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var chosen = AppIcon(alternateName: UIApplication.shared.alternateIconName)
    @State private var isChanging = false
    @State private var problem: String?

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: dynamicTypeSize.isAccessibilitySize ? 150 : 96), spacing: 16)], spacing: 24) {
                ForEach(AppIcon.allCases) { icon in
                    Button { choose(icon) } label: { label(for: icon) }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(icon == chosen ? .isSelected : [])
                }
            }
            .padding(20)
            .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 26))
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("App Icon")
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.selection, trigger: chosen)
        .alert("The Icon Was Not Changed", item: $problem) { _ in
            Button("OK", role: .cancel) {}
        } message: { Text($0) }
    }

    private func label(for icon: AppIcon) -> some View {
        VStack(spacing: 8) {
            Image(decorative: icon.previewName)
                .resizable()
                .scaledToFit()
                .frame(width: 76, height: 76)
                .padding(5)
                .overlay {
                    if icon == chosen {
                        RoundedRectangle(cornerRadius: 23, style: .continuous)
                            .strokeBorder(TransmissionTheme.actionTint, lineWidth: 3)
                    }
                }
            Text(icon.title)
                .font(.subheadline)
                .fontWeight(icon == chosen ? .semibold : .regular)
                .foregroundStyle(icon == chosen ? TransmissionTheme.actionTint : .primary)
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
    }

    private func choose(_ icon: AppIcon) {
        guard !isChanging, icon != chosen else { return }
        isChanging = true
        chosen = icon
        Task {
            defer { isChanging = false }
            do {
                try await UIApplication.shared.setAlternateIconName(icon.alternateName)
            } catch {
                chosen = AppIcon(alternateName: UIApplication.shared.alternateIconName)
                problem = error.localizedDescription
            }
        }
    }
}
