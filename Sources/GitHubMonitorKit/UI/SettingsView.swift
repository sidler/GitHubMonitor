import AppKit
import Combine
import SwiftUI

/// Settings in tabs rather than one long form: account, filters and general
/// preferences together run to several screens, and burying "launch at login"
/// under two scrolls is a good way to make it undiscoverable.
struct SettingsView: View {
    @Bindable var state: AppState
    let controller: RefreshController

    var body: some View {
        TabView(selection: $state.selectedSettingsTab) {
            AccountSettingsView(state: state, controller: controller)
                .tabItem { Label("Account", systemImage: "person.crop.circle") }
                .tag(SettingsTab.account)

            ListsSettingsView(state: state, controller: controller)
                .tabItem { Label("Lists", systemImage: "list.bullet.rectangle") }
                .tag(SettingsTab.lists)

            Form {
                RepositoryFilterView(state: state, controller: controller)
                FilterSettingsView(settings: state.settings)
            }
            .formStyle(.grouped)
            .tabItem { Label("Filters", systemImage: "line.3.horizontal.decrease.circle") }
            .tag(SettingsTab.filters)

            GeneralSettingsView(state: state, settings: state.settings, controller: controller)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)

            FullReviewSettingsView(settings: state.settings, state: state, controller: controller)
                .tabItem { Label("Full review", systemImage: "sparkles") }
                .tag(SettingsTab.fullReview)

            RequestsSettingsView(state: state)
                .tabItem { Label("Requests", systemImage: "arrow.up.arrow.down.circle") }
                .tag(SettingsTab.requests)
        }
        .padding(.top, 8)
    }
}

/// Where the clones live, and what a full review asks for.
///
/// Its own page rather than a section under General: the brief is a
/// dozen lines of prose somebody edits, and every other setting there is
/// a switch or a number.
private struct FullReviewSettingsView: View {
    @Bindable var settings: Settings
    /// For the analysis, which runs in the controller and says where it is
    /// in the state.
    let state: AppState
    let controller: RefreshController

    var body: some View {
        Form {
            Section("Where the clones live") {
                Text("*Full review* clones each repository it reviews into this folder, once, and checks every pull request out beside the clone at its own commit. Your own checkouts are never touched. The tree a review reads is removed when it is done, and the one your editor opens when the pull request is closed; the clone stays, so the next review only fetches. Who wrote each line of a diff is read from the same clone.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    TextField(
                        "", text: $settings.fullReviewRoot,
                        // With the home folder as `~`: shorter to read, and
                        // a screenshot of this page names nobody.
                        prompt: Text(
                            NSString(string: RepositoryClones.defaultRoot.path)
                                .abbreviatingWithTildeInPath
                        )
                    )
                    .textFieldStyle(.roundedBorder)
                    Button("Choose\u{2026}", action: choose)
                        .controlSize(.small)
                    Button("Show in Finder", action: reveal)
                        .controlSize(.small)
                    if !settings.fullReviewRoot.isEmpty {
                        Button("Use the default") { settings.fullReviewRoot = "" }
                            .controlSize(.small)
                    }
                }

                Text("Laid out as `<folder>/owner/name`. A clone is the repository's history without its files, so a large one is still a few hundred megabytes. Cloning and fetching use this app's GitHub token.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            BriefSection(
                explanation: "What *Full review* asks for when Claude Code reads a pull request with the whole repository open. It can read anything in the checkout and run nothing. The shape of the answer stays with the app; this is the brief: what to look for, how much to say, and which language to say it in.",
                brief: $settings.fullReviewBrief,
                standard: FullReview.defaultBrief
            )

            repositories

            voice
        }
        .formStyle(.grouped)
    }

    /// What is added to the brief in one repository.
    private var repositories: some View {
        Section("Per repository") {
            Text("Added after the brief when a pull request of that repository is reviewed: where its rules are written down, what to watch for, which folders not to bother with.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(settings.repositoryBriefs.keys.sorted(), id: \.self) { repository in
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(repository).font(.callout.weight(.medium))
                        Spacer(minLength: 8)
                        Button("Remove") { settings.repositoryBriefs[repository] = nil }
                            .controlSize(.small)
                    }
                    GrowingEditor(
                        text: Binding(
                            get: { settings.repositoryBriefs[repository] ?? "" },
                            // A box on its way out may still report its
                            // text, which must not bring the entry back.
                            set: { written in
                                guard settings.repositoryBriefs[repository] != nil else { return }
                                settings.repositoryBriefs[repository] = written
                            }
                        ),
                        empty: "Nothing added yet."
                    )
                }
            }

            Menu("Add a Repository") {
                ForEach(repositoriesWithoutBrief, id: \.self) { repository in
                    Button(repository) { settings.repositoryBriefs[repository] = "" }
                }
            }
            .fixedSize()
            .controlSize(.small)
            .disabled(repositoriesWithoutBrief.isEmpty)
            .help("The repositories your lists currently show")
        }
    }

    private var repositoriesWithoutBrief: [String] {
        Set(state.allPullRequests.map(\.repository))
            .subtracting(settings.repositoryBriefs.keys)
            .sorted()
    }

    /// The reviewer's own voice, learned from their reviews.
    private var voice: some View {
        Section("Your voice") {
            Text("Learned from your last \(VoiceProfile.wanted) reviews that say something, across every repository: how you write and what you look for. It is added after the brief, and the brief wins where they disagree. *Analyse* sends those reviews to Claude Code in full \u{2014} private repositories and code included.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button(action: controller.learnVoice) {
                    if state.voiceAnalysis.isRunning {
                        ProgressView().controlSize(.small)
                    }
                    Text(analyseLabel)
                }
                .disabled(state.voiceAnalysis.isRunning)
                .controlSize(.small)

                Text(learned)
                    .font(.caption)
                    .foregroundStyle(failed == nil ? Ink.secondary : Ink.red)
                    .lineLimit(2)

                Spacer(minLength: 8)

                if !settings.fullReviewVoice.isEmpty {
                    Button("Clear") {
                        settings.fullReviewVoice = ""
                        settings.fullReviewVoiceLearned = nil
                        settings.fullReviewVoiceReviews = 0
                    }
                    .controlSize(.small)
                }
            }

            GrowingEditor(
                text: $settings.fullReviewVoice,
                empty: "Not learned yet \u{2014} the brief alone is used."
            )
        }
    }

    private var analyseLabel: String {
        switch state.voiceAnalysis {
        case .fetching(let found): "Reading your reviews\u{2026} \(found)/\(VoiceProfile.wanted)"
        case .reading: "Analysing\u{2026}"
        default: settings.fullReviewVoice.isEmpty ? "Analyse" : "Analyse again"
        }
    }

    private var failed: String? {
        if case .failed(let why) = state.voiceAnalysis { return why }
        return nil
    }

    /// When and from how many, and what the last analysis cost -- or why
    /// it did not work.
    private var learned: String {
        if let failed { return failed }
        guard let date = settings.fullReviewVoiceLearned, !settings.fullReviewVoice.isEmpty else {
            return ""
        }
        var said = "Learned \(date.formatted(date: .abbreviated, time: .omitted)) from "
            + "\(settings.fullReviewVoiceReviews) review\(settings.fullReviewVoiceReviews == 1 ? "" : "s")"
        if case .done(let cost?) = state.voiceAnalysis {
            said += " \u{00B7} \(FullReviewWords.dollars(cost))"
        }
        return said
    }

    /// The folder, picked rather than typed: a typo here is a clone made
    /// somewhere nobody will find it.
    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Use this folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings.fullReviewRoot = url.path
    }

    private func reveal() {
        let root = RepositoryClones.root(from: settings.fullReviewRoot)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([root])
    }
}

/// A brief somebody edits, with the way back to the default.
private struct BriefSection: View {
    let explanation: LocalizedStringKey
    @Binding var brief: String
    let standard: String

    var body: some View {
        Section("The brief") {
            Text(explanation)
                .font(.caption)
                .foregroundStyle(.secondary)

            GrowingEditor(text: $brief)

            HStack {
                Text("Empty means the default.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Button("Restore the default") { brief = standard }
                    .controlSize(.small)
                    .disabled(brief == standard)
            }
        }
    }
}

/// A box of prose somebody edits, as tall as what is in it.
///
/// A text editor scrolls inside itself and offers no height of its own,
/// and in a form that left a box a dozen lines high with the rest of the
/// text scrolled out of sight. The same words, invisible, underneath and
/// wrapping at the same width, give it the height they need -- plus a
/// line, so the next one typed has somewhere to go.
private struct GrowingEditor: View {
    @Binding var text: String
    /// Said in the box while it is empty.
    var empty: String = ""

    private static let font = Font.system(size: 11, design: .monospaced)

    var body: some View {
        ZStack(alignment: .topLeading) {
            Text(text + "\n ")
                .font(Self.font)
                .padding(.horizontal, 5)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .opacity(0)
                .accessibilityHidden(true)
            TextEditor(text: $text)
                .font(Self.font)
            if text.isEmpty, !empty.isEmpty {
                Text(empty)
                    .font(Self.font)
                    .foregroundStyle(Ink.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .allowsHitTesting(false)
            }
        }
        .frame(minHeight: 120)
        .overlay(
            RoundedRectangle(cornerRadius: 5)
                .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
        )
    }
}

/// Filters that are not about repositories: drafts and notification reasons.
/// They live here rather than under General because that is what they are.
private struct FilterSettingsView: View {
    @Bindable var settings: Settings

    var body: some View {
        Group {
            Section("Pull requests") {
                // No switch here any more: drafts are a property of a list,
                // set where the list is on screen. Saying where keeps this
                // from reading as though the setting had been dropped.
                Text("Drafts are shown or hidden per list, from the eye in the window's toolbar or beside the list in the popover. They count in the menu bar only while shown.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Mentions") {
                Text("Which notification reasons count towards the badge.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach(NotificationReason.selectable, id: \.self) { reason in
                    Toggle(reason.label, isOn: reasonBinding(reason))
                        .toggleStyle(.switch)
                        .controlSize(.small)
                }

                if settings.notificationReasons.isEmpty {
                    Label(
                        "With nothing selected the mention count stays at zero.",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.caption)
                    .foregroundStyle(Ink.orange)
                }
            }
        }
    }

    private func reasonBinding(_ reason: NotificationReason) -> Binding<Bool> {
        Binding(
            get: { settings.notificationReasons.contains(reason) },
            set: { isOn in
                var reasons = settings.notificationReasons
                if isOn {
                    reasons.insert(reason)
                } else {
                    reasons.remove(reason)
                }
                settings.notificationReasons = reasons
            }
        )
    }
}

@MainActor
private final class LoginItemModel: ObservableObject {
    @Published var message: String?

    /// Mirrors the system's own view rather than the stored preference, so a
    /// registration the system refused does not show as enabled.
    func syncFromSystem(into settings: Settings) {
        let actual = LaunchAtLogin.isEnabled
        if settings.launchAtLogin != actual {
            settings.launchAtLogin = actual
        }
        message = LaunchAtLogin.statusMessage(after: nil)
    }

    func apply(_ enabled: Bool, to settings: Settings) {
        do {
            try LaunchAtLogin.setEnabled(enabled)
            settings.launchAtLogin = enabled
            message = LaunchAtLogin.statusMessage(after: nil)
        } catch {
            // Put the switch back where the system actually is.
            settings.launchAtLogin = LaunchAtLogin.isEnabled
            message = LaunchAtLogin.statusMessage(after: error)
        }
    }
}

/// Asking for an update by hand, and what came of it beside the button.
private struct UpdateCheckRow: View {
    let updates: UpdateChecker
    let settings: Settings

    var body: some View {
        HStack(spacing: 8) {
            Button("Check Now") { Task { await updates.checkNow() } }
                .disabled(updates.isChecking)

            if updates.isChecking {
                ProgressView().controlSize(.small)
            } else {
                Text(said)
                    .font(.caption)
                    .foregroundStyle(failed ? Ink.red : Ink.secondary)
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            if !updates.isChecking, case .newer(let version) = updates.answer {
                Button("Open Release Page") {
                    NSWorkspace.shared.open(AppVersion.releasePage(for: version))
                }
            }
        }
        .controlSize(.small)
    }

    private var failed: Bool {
        if case .failed = updates.answer { return true }
        return false
    }

    private var said: String {
        switch updates.answer {
        case .upToDate: "You have the latest version."
        case .newer(let version): "Version \(version) is available."
        case .failed(let why): why
        case nil: settings.lastUpdateCheck.map { "Last checked \(RelativeTime.string(for: $0))" } ?? ""
        }
    }
}

private struct GeneralSettingsView: View {
    @Bindable var state: AppState
    /// The same object as `state.settings`, bound separately because the
    /// controls here write straight into it.
    @Bindable var settings: Settings
    let controller: RefreshController

    @StateObject private var loginItem = LoginItemModel()

    private func chooseCheckouts() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Use this folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        settings.checkoutsRoot = url.path
    }

    var body: some View {
        Form {
            Section("Menu bar") {
                Picker("Display", selection: $settings.statusBarStyle) {
                    ForEach(StatusBarStyle.allCases, id: \.self) { style in
                        Text(style.label).tag(style)
                    }
                }
                .pickerStyle(.inline)

                Text("The counts are whichever lists are switched on for the menu bar in the Lists tab. A single total adds them up.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Waiting reviews") {
                Picker("Mark after", selection: $settings.agingDays) {
                    ForEach([1, 2, 3, 5, 7], id: \.self) { days in
                        Text(days == 1 ? "1 day" : "\(days) days").tag(days)
                    }
                }
                Picker("Call it overdue after", selection: $settings.overdueDays) {
                    ForEach([3, 5, 7, 10, 14], id: \.self) { days in
                        Text("\(days) days").tag(days)
                    }
                }

                Text("The date in a pull request row turns orange, then red, once your review has been waiting that long. Only a review asked of you by name carries a clock \u{2014} a request made of a team names the team, not you.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Sidebar") {
                Toggle("Hide the repository row when a list has only one", isOn: $settings.hidesSingleRepository)
                    .toggleStyle(.switch)

                Text("A section covering a single repository names it in a row of its own, below a count that already covers everything. Switching this on gives that line back to the lists.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Diff") {
                Stepper(value: $settings.diffFontSize,
                        in: Settings.smallestDiffFontSize...Settings.largestDiffFontSize,
                        step: 1) {
                    // A LabeledContent here would huddle against the label
                    // instead of sitting under the values of the rows above:
                    // a Stepper's label is given only the width it asks for.
                    HStack {
                        Text("Text size")
                        Spacer()
                        Text(verbatim: "\(Int(settings.diffFontSize)) pt").monospacedDigit()
                    }
                }

                Picker("Layout", selection: $settings.diffLayout) {
                    ForEach(DiffLayout.allCases, id: \.self) { option in
                        Text(option.label).tag(option)
                    }
                }

                Picker("Read", selection: $settings.diffPaging) {
                    ForEach(DiffPaging.allCases, id: \.self) { option in
                        Text(option.label).tag(option)
                    }
                }

                Picker("Syntax colours", selection: $settings.syntaxScheme) {
                    ForEach(SyntaxScheme.allCases, id: \.self) { option in
                        Text(option.label).tag(option)
                    }
                }

                Toggle("Show line numbers", isOn: $settings.showsDiffLineNumbers)
                    .toggleStyle(.switch)

                // Shown at the size and in the colours being chosen,
                // because "13 pt" answers a different question than the
                // one being asked.
                CodeText(
                    source: "func send(_ m: Message) throws -> Int { return 42 } // \"sent\"",
                    language: .swift,
                    font: .system(size: settings.diffFontSize).monospaced()
                )
                .lineLimit(1)

                Text("The patch only. File names and the tree beside them keep their size, and \u{2318}+ and \u{2318}\u{2212} change this while a diff is open. The numbers are the line's place in both files \u{2014} before the change, then after. Side by side puts the old file beside the new one, and can also be switched from the diff's own header.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Editor") {
                Picker("Open code in", selection: $settings.editor) {
                    ForEach(ExternalEditor.allCases, id: \.self) { option in
                        Text(option.label).tag(option)
                    }
                }
                LabeledContent("Your checkouts are in") {
                    HStack {
                        Text(verbatim: settings.checkoutsRoot.isEmpty ? "Not needed" : settings.checkoutsRoot)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Button("Choose\u{2026}") { chooseCheckouts() }
                        if !settings.checkoutsRoot.isEmpty {
                            Button("Clear") { settings.checkoutsRoot = "" }
                        }
                    }
                }

                Text("\u{2303}\u{2318}E in a diff opens the line under the pointer, in a copy of the pull request at its own commit. The app makes it from the clone *Full review* uses, and removes it once the pull request is closed, unless you have changed or added something in it. Name the folder of your own checkouts to open those instead, as they stand \u{2014} whichever branch that is. One is found by the address of its remote, in the folder or up to two below it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Refresh") {
                Picker("Every", selection: $settings.refreshInterval) {
                    Text("1 minute").tag(TimeInterval(60))
                    Text("5 minutes").tag(TimeInterval(300))
                    Text("15 minutes").tag(TimeInterval(900))
                    Text("30 minutes").tag(TimeInterval(1800))
                }
                .onChange(of: settings.refreshInterval) {
                    controller.restartTimer()
                }
                Text("GitHub asks clients not to poll faster than its own suggested interval; the app never goes below that, even at 1 minute.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Text(RefreshCost.sentence(
                    lastRefreshCost: state.lastRefreshCost,
                    interval: settings.refreshInterval
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Section("GitHub's hourly budget") {
                budgetRow("Queries (lists, charts)", budget: state.budgets.graphQL)
                budgetRow("Notifications", budget: state.budgets.rest)

                Text("Two separate allowances, read from GitHub's own answers. Refreshing stops on its own below \(RateBudget.pauseFloor) query points and picks up again when they are restored.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Updates") {
                Toggle("Check for updates", isOn: $settings.checksForUpdates)
                    .toggleStyle(.switch)

                UpdateCheckRow(updates: controller.updates, settings: settings)

                Text("Asks GitHub once a day for the latest release of this app, without your token. A newer one is mentioned in the menu bar panel; nothing is downloaded or installed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Startup") {
                Toggle("Launch at login", isOn: loginItemBinding)
                    .toggleStyle(.switch)

                if let message = loginItem.message {
                    Label(message, systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(Ink.orange)
                }

                Text("The login item points at the app's current location, so moving the app afterwards breaks it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task { loginItem.syncFromSystem(into: settings) }
    }

    @ViewBuilder
    private func budgetRow(_ name: String, budget: RateBudget?) -> some View {
        LabeledContent(name) {
            if let budget, !budget.isStale() {
                HStack(spacing: 8) {
                    Text(verbatim: "\(budget.remaining) of \(budget.limit)")
                        .monospacedDigit()
                        .foregroundStyle(budget.isLow ? Ink.orange : Color(nsColor: .labelColor))
                    if let reset = budget.resetAt {
                        Text("resets \(RelativeTime.clock(reset))")
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                // Either nothing has been fetched yet, or the hour has turned
                // and what we knew is worth nothing.
                Text("not measured since the last reset").foregroundStyle(.secondary)
            }
        }
    }

    private var loginItemBinding: Binding<Bool> {
        Binding(
            get: { settings.launchAtLogin },
            set: { loginItem.apply($0, to: settings) }
        )
    }
}
