import SwiftUI

struct MessageLogView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(TransmissionStore.self) private var store
    @State private var searchText = ""
    @State private var filterSeverity: LogSeverity? = nil
    @State private var copyCount = 0
    @State private var isConfirmingClear = false
    @State private var showsCopied = false

    private var visibleEntries: [LogEntryItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return store.logEntries.reversed().filter { entry in
            if let filterSeverity, entry.level.rawValue > filterSeverity.rawValue {
                return false
            }
            if !query.isEmpty {
                return entry.message.lowercased().contains(query) || entry.name.lowercased().contains(query)
            }
            return true
        }
    }

    var body: some View {
        @Bindable var store = store

        List {
            if visibleEntries.isEmpty, !searchText.isEmpty {
                ContentUnavailableView.search(text: searchText)
            } else if visibleEntries.isEmpty {
                ContentUnavailableView(
                    "No Log Messages",
                    systemImage: "text.alignleft",
                    description: Text("libtransmission messages at or above \(store.logLevel.label) severity appear here.")
                )
            } else {
                ForEach(visibleEntries) { entry in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(entry.level.label.localizedUppercase)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(entry.level.color)
                                .fixedSize()
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(entry.level.color.opacity(0.14), in: Capsule())

                            if !entry.name.isEmpty, !dynamicTypeSize.isAccessibilitySize {
                                Text(entry.name)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                            }

                            Spacer()

                            Text(entry.timestamp.formatted(date: Calendar.current.isDateInToday(entry.timestamp) ? .omitted : .abbreviated, time: .standard))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .fixedSize()
                        }

                        if !entry.name.isEmpty, dynamicTypeSize.isAccessibilitySize {
                            Text(entry.name)
                                .font(.caption.weight(.semibold))
                        }

                        Text(entry.message)
                            .font(.system(.caption, design: .monospaced))
                    }
                    .padding(.vertical, 2)
                    .contextMenu {
                        Button("Copy Message", systemImage: "doc.on.doc") { copy(LogText.line(entry)) }
                    }
                    .swipeActions(edge: .leading) {
                        Button("Copy", systemImage: "doc.on.doc") { copy(LogText.line(entry)) }
                    }
                }
            }
        }
        .overlay(alignment: .bottom) {
            if showsCopied {
                Label("Copied", systemImage: "checkmark")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.bottom, 16)
                    .transition(.opacity)
                    .accessibilityHidden(true)
            }
        }
        .sensoryFeedback(.success, trigger: copyCount)
        .task(id: copyCount) {
            guard copyCount > 0 else { return }
            withAnimation { showsCopied = true }
            AccessibilityNotification.Announcement(String(localized: "Copied")).post()
            guard (try? await Task.sleep(for: .seconds(1.5))) != nil else { return }
            withAnimation { showsCopied = false }
        }
        .navigationTitle("Message Log")
        .searchable(text: $searchText, prompt: "Filter messages")
        .searchToolbarBehavior(.minimize)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Group {
                    Menu {
                        Button {
                            copy(LogText.plain(store.logEntries))
                        } label: {
                            Text("Copy Log")
                        }
                        Button {
                            copy(LogText.redacted(store.logEntries, transferNames: store.torrents.map(\.name)))
                        } label: {
                            Text("Copy Without Names and Addresses")
                            Text("Safer to post or send to someone")
                        }
                    } label: {
                        Label("Copy Log", systemImage: "doc.on.doc")
                    }
                    .disabled(store.logEntries.isEmpty)

                    Menu {
                        Section("Engine Log Level") {
                            ForEach(LogSeverity.allCases) { level in
                                MenuChoice(level.label, isSelected: store.logLevel == level) {
                                    store.logLevel = level
                                }
                            }
                        }

                        Section("Filter Display") {
                            MenuChoice(String(localized: "All Captured"), isSelected: filterSeverity == nil) {
                                filterSeverity = nil
                            }
                            ForEach(LogSeverity.allCases) { level in
                                MenuChoice(String(localized: "\(level.label) & Above", comment: "Shows messages of this severity and worse ones."), isSelected: filterSeverity == level) {
                                    filterSeverity = level
                                }
                            }
                        }
                    } label: {
                        Label("Log Level and Filter", systemImage: "line.3.horizontal.decrease")
                    }

                    ShareLink(item: LogFile(entries: store.logEntries), preview: SharePreview("Transmission Log")) {
                        Label("Share Log", systemImage: "square.and.arrow.up")
                    }
                    .disabled(store.logEntries.isEmpty)

                    Button(role: .destructive) {
                        isConfirmingClear = true
                    } label: {
                        Label("Clear Log", systemImage: "trash")
                    }
                    .disabled(store.logEntries.isEmpty)
                    .confirmationDialog("Clear the message log?", isPresented: $isConfirmingClear, titleVisibility: .visible) {
                        Button("Clear Log", role: .destructive) { store.clearLogs() }
                        Button("Cancel", role: .cancel) {}
                    }
                }
                .tint(TransmissionTheme.glassTint)
            }
        }
    }

    private func copy(_ text: String) {
        UIPasteboard.general.string = text
        copyCount += 1
    }
}

/// Shares the log as a named text file, so Save to Files keeps a readable name.
private struct LogFile: Transferable {
    /// Written as text only when it is shared.
    let entries: [LogEntryItem]

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .plainText) { Data(LogText.plain($0.entries).utf8) }
            .suggestedFileName("\(String(localized: "Transmission Log")).txt")
    }
}
