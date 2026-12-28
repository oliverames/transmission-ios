import SwiftUI

struct FeedsSettingsView: View {
    @Environment(TransmissionStore.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var isAddingFeed = false
    @State private var editedRule: FeedList.Rule?
    @State private var removedFeed: FeedList.Feed?
    /// The match whose torrent file is being fetched.
    @State private var openingMatch: String?

    private var feeds: Feeds { store.feeds }

    var body: some View {
        List {
            if !feeds.list.feeds.isEmpty {
                matches
                feedList
                rules
            }
        }
        .overlay {
            if feeds.list.feeds.isEmpty {
                ContentUnavailableView {
                    Label("No Feeds", systemImage: SettingsCategory.feeds.symbolName)
                } description: {
                    Text("Transmission checks RSS feeds for titles you are looking for and tells you when one appears. You choose what to add.")
                } actions: {
                    Button("Add Feed") { isAddingFeed = true }
                        .glassButton()
                }
            }
        }
        .settingsPageTitle(.feeds)
        .refreshable { await feeds.check() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Add Feed", systemImage: "plus") { isAddingFeed = true }
                    .tint(TransmissionTheme.glassTint)
            }
        }
        .sheet(isPresented: $isAddingFeed) { AddFeedSheet() }
        .sheet(item: $editedRule) { FeedRuleSheet(rule: $0) }
        .alert("Remove This Feed?", item: $removedFeed) { feed in
            Button("Remove", role: .destructive) { withAnimation { feeds.remove(feed: feed.id) } }
            Button("Cancel", role: .cancel) {}
        } message: { feed in
            Text("“\(feed.title)” is removed with its matches and the rules that are only for it. Transfers stay.")
        }
        .task {
            if feeds.contents.isEmpty { await feeds.check() }
        }
        .onDisappear { feeds.markSeen() }
    }

    private var matches: some View {
        Section {
            if feeds.list.matches.isEmpty {
                Text(feeds.list.rules.isEmpty ? "Add a rule to say what you are looking for." : "Nothing yet.")
                    .foregroundStyle(.secondary)
            }
            ForEach(feeds.list.matches) { match in
                Button { add(match) } label: { row(match) }
                    .buttonStyle(.plain)
                    .disabled(openingMatch != nil)
                    .accessibilityHint("Adds the transfer")
                    .contextMenu {
                        if let url = URL(string: match.address), url.scheme != "magnet" {
                            Button("Open in Safari", systemImage: "safari") { openURL(url) }
                        }
                        Button("Dismiss", systemImage: "xmark") { dismiss([match.id]) }
                    }
                    .swipeActions {
                        Button("Dismiss", systemImage: "xmark") { dismiss([match.id]) }
                            .tint(.gray)
                    }
            }
        } header: {
            HStack {
                Text("Matches")
                Spacer()
                if feeds.list.matches.count > 1 {
                    Button("Dismiss All") { dismiss(Set(feeds.list.matches.map(\.id))) }
                        .font(.caption.weight(.semibold))
                        .textCase(nil)
                }
            }
        } footer: {
            if !feeds.list.matches.isEmpty { Text("Tap a match to add it.") }
        }
    }

    private func row(_ match: FeedList.Match) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(match.title)
                    .fontWeight(match.isUnseen ? .semibold : .regular)
                HStack(spacing: 4) {
                    Text(feeds.list.feeds.first { $0.id == match.feedID }?.title ?? "")
                        .lineLimit(1)
                    if let date = match.date {
                        Text(verbatim: "·")
                        Text(date, format: .relative(presentation: .named))
                            .fixedSize()
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if openingMatch == match.id {
                ProgressView()
            } else {
                Image(systemName: "plus.circle")
                    .foregroundStyle(TransmissionTheme.actionTint)
            }
        }
        .contentShape(.rect)
    }

    private var feedList: some View {
        Section {
            ForEach(feeds.list.feeds) { feed in
                VStack(alignment: .leading, spacing: 2) {
                    Text(feed.title)
                    if let problem = feed.problem {
                        Text(problem)
                            .font(.caption)
                            .foregroundStyle(TransmissionTheme.errorText)
                    } else {
                        // Only the server, because the rest of the address can hold a personal key.
                        Text(feed.host)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .swipeActions {
                    Button("Remove", systemImage: "trash", role: .destructive) { removedFeed = feed }
                }
                .contextMenu {
                    Button("Remove…", systemImage: "trash", role: .destructive) { removedFeed = feed }
                }
            }
        } header: {
            HStack {
                Text("Feeds")
                Spacer()
                if feeds.isChecking {
                    ProgressView()
                        .accessibilityLabel("Checking")
                } else if let last = feeds.list.feeds.compactMap(\.checkedAt).max() {
                    Text("Checked \(last, format: .relative(presentation: .named))", comment: "The variable is such as 5 minutes ago.")
                        .font(.caption)
                        .textCase(nil)
                }
            }
        } footer: {
            Text("Transmission checks when you open it, and now and then in the background when iOS allows it. Pull down to check now.")
        }
    }

    private var rules: some View {
        Section {
            ForEach(feeds.list.rules) { rule in
                Button { editedRule = rule } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(rule.words.isEmpty ? String(localized: "Everything", comment: "A rule that matches each item of a feed.") : rule.words)
                            .foregroundStyle(.primary)
                        let details = details(of: rule)
                        if !details.isEmpty {
                            Text(details)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            .onDelete { offsets in
                for rule in offsets.map({ feeds.list.rules[$0] }) { feeds.remove(rule: rule.id) }
            }
            Button("Add Rule", systemImage: "plus.circle") { editedRule = FeedList.Rule() }
        } header: {
            Text("Looking For")
        }
    }

    private func details(of rule: FeedList.Rule) -> String {
        var parts: [String] = []
        if !rule.unwantedWords.isEmpty { parts.append(String(localized: "Without \(rule.unwantedWords)", comment: "The variable is words that may not be in a title.")) }
        if let feed = feeds.list.feeds.first(where: { $0.id == rule.feedID }) { parts.append(feed.title) }
        if let group = store.groups.first(where: { $0.id == rule.groupID }) { parts.append(group.name) }
        return parts.joined(separator: " · ")
    }

    private func dismiss(_ ids: Set<String>) {
        withAnimation { feeds.finish(ids) }
    }

    private func add(_ match: FeedList.Match) {
        openingMatch = match.id
        Task {
            await store.add(match)
            openingMatch = nil
        }
    }
}

private struct AddFeedSheet: View {
    @Environment(TransmissionStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var problem: String?
    @State private var loading: Task<Void, Never>?
    @FocusState private var isEditing: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://example.com/feed.xml", text: $address)
                        .keyboardType(.URL)
                        .submitLabel(.go)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($isEditing)
                        .onAppear { isEditing = true }
                        .onSubmit(add)
                        .onChange(of: address) { problem = nil }
                } header: {
                    Text("Feed Address")
                } footer: {
                    if let problem {
                        Text(problem)
                            .foregroundStyle(TransmissionTheme.errorText)
                    } else {
                        Text("The address of an RSS or Atom feed. It is kept on this device.")
                    }
                }
                if loading != nil {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Reading the feed…")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Section {
                        PasteButton(payloadType: String.self) { strings in
                            address = strings.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        }
                        .buttonBorderShape(.capsule)
                        .tint(TransmissionTheme.actionTint)
                    }
                }
            }
            .navigationTitle("Add Feed")
            .sheetTitleBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                        .tint(TransmissionTheme.glassTint)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add", systemImage: "checkmark", role: .confirm, action: add)
                        .tint(TransmissionTheme.glassTint)
                        .disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || loading != nil)
                }
            }
        }
        .onDisappear { loading?.cancel() }
    }

    private func add() {
        guard loading == nil else { return }
        problem = nil
        loading = Task {
            do {
                try await store.feeds.add(address)
                dismiss()
            } catch {
                if !Task.isCancelled {
                    problem = error.localizedDescription
                    AccessibilityNotification.Announcement(error.localizedDescription).post()
                }
            }
            loading = nil
        }
    }
}

private struct FeedRuleSheet: View {
    @State var rule: FeedList.Rule
    @Environment(TransmissionStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Words in the Title", text: $rule.words)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Without These Words", text: $rule.unwantedWords)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Title")
                } footer: {
                    Text("A title matches when it has every word of the first field and none of the second. Leave the first empty to match everything.")
                }

                Section {
                    Picker("Feed", selection: $rule.feedID) {
                        Text("All Feeds").tag(UUID?.none)
                        ForEach(store.feeds.list.feeds) { Text($0.title).tag(Optional($0.id)) }
                    }
                    if !store.groups.isEmpty {
                        Picker("Group", selection: $rule.groupID) {
                            Text("Automatic", comment: "The group is chosen by the rules of the groups.").tag(UUID?.none)
                            ForEach(store.groups) { Text($0.name).tag(Optional($0.id)) }
                        }
                    }
                }

                let titles = store.feeds.titles(matching: rule)
                Section {
                    ForEach(Array(titles.prefix(5).enumerated()), id: \.offset) { _, title in
                        Text(title)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("\(titles.count) titles match now")
                }
            }
            .navigationTitle(isNew ? "New Rule" : "Edit Rule")
            .sheetTitleBar()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark", role: .cancel) { dismiss() }
                        .tint(TransmissionTheme.glassTint)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", systemImage: "checkmark", role: .confirm) {
                        rule.words = rule.words.trimmingCharacters(in: .whitespacesAndNewlines)
                        rule.unwantedWords = rule.unwantedWords.trimmingCharacters(in: .whitespacesAndNewlines)
                        withAnimation { store.feeds.save(rule) }
                        // Matches are announced, so this is when permission makes sense.
                        Task { await store.requestNotificationPermission() }
                        dismiss()
                    }
                    .tint(TransmissionTheme.glassTint)
                }
            }
        }
    }

    private var isNew: Bool { !store.feeds.list.rules.contains { $0.id == rule.id } }
}
