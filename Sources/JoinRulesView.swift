import AppKit
import EventKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings tab for the Join button: the user's rules, a live check against upcoming meetings,
/// and the list of meeting services RestStop recognizes.
struct JoinRulesTab: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var calendar = CalendarService.shared
    // "--demo-rule" opens the rule sheet straight away, for the pictures the build check takes.
    @State private var editing: JoinRule? = CommandLine.arguments.contains("--demo-rule") ? JoinRule() : nil

    var body: some View {
        Form {
            Section {
                if store.s.joinRules.isEmpty {
                    Text("No rules yet, so every meeting opens in your Mac's default app for that link.")
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(store.s.joinRules.enumerated()), id: \.element.id) { i, rule in
                    HStack(alignment: .firstTextBaseline) {
                        Toggle("", isOn: Binding(
                            get: { rule.enabled },
                            set: { on in if let j = index(of: rule.id) { store.s.joinRules[j].enabled = on } }))
                            .labelsHidden().toggleStyle(.checkbox)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(i + 1). \(rule.name)").fontWeight(.medium)
                            Text(summary(rule)).font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { move(rule.id, by: -1) } label: { Image(systemName: "arrow.up") }
                            .buttonStyle(.borderless).disabled(i == 0).help("Check this rule earlier")
                        Button { move(rule.id, by: 1) } label: { Image(systemName: "arrow.down") }
                            .buttonStyle(.borderless).disabled(i == store.s.joinRules.count - 1).help("Check this rule later")
                        Button("Edit") { editing = rule }.controlSize(.small)
                        Button { store.s.joinRules.removeAll { $0.id == rule.id } } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).help("Delete this rule")
                    }
                }
                Button("Add a rule…") { editing = JoinRule() }
            } header: { Text("Join rules") } footer: {
                Text("When you press Join, RestStop checks these rules from the top. The first one that fits the meeting decides which app or browser opens it. If none fits, your Mac's default app opens the link.")
            }

            Section {
                if !calendar.eventsAuthorized {
                    HStack {
                        Text("Allow calendar access to check your rules against your real meetings.")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Allow…") { calendar.requestOrOpenSettings() }
                    }
                } else {
                    let upcoming: [(EKEvent, JoinPlan)] = Array(calendar.events
                        .filter { $0.endDate > Date() && !store.s.alertExcludedCalendars.contains($0.calendar?.calendarIdentifier ?? "") }
                        .compactMap { e in AlertManager.plan(for: e, store.s).map { (e, $0) } }
                        .prefix(8))
                    if upcoming.isEmpty {
                        Text("No meetings with a Zoom, Meet, Teams or similar link in the next day.").foregroundStyle(.secondary)
                    }
                    ForEach(upcoming.indices, id: \.self) { i in
                        let (e, plan) = upcoming[i]
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(e.title ?? "Event").lineLimit(1)
                                Spacer()
                                Text(e.startDate.formatted(date: .omitted, time: .shortened)).foregroundStyle(.secondary).monospacedDigit()
                            }
                            Text(JoinLauncher.describe(plan)).font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
            } header: { Text("What Join will do for your next meetings") }

            Section {
                ForEach($store.s.meetingProviders) { $p in
                    HStack {
                        TextField("Name", text: $p.name).labelsHidden().frame(width: 150)
                        ListField(prompt: "Web addresses, comma separated", items: $p.domains)
                        Button { store.s.meetingProviders.removeAll { $0.id == p.id } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).help("Stop recognizing this service")
                    }
                }
                HStack {
                    Button("Add a service") { store.s.meetingProviders.append(MeetingProvider(name: "New service", domains: [])) }
                    Spacer()
                    Button("Reset to the built-in list") { store.s.meetingProviders = MeetingProvider.defaults }
                }
            } header: { Text("Meeting services RestStop looks for") } footer: {
                Text("A calendar link counts as a meeting link when its web address is one of these, for example zoom.us. Add your company's own service here if it isn't listed.")
            }
        }
        .formStyle(.grouped)
        .onAppear { refreshCalendar() }
        .onChange(of: calendar.eventsAuthorized) { _, _ in refreshCalendar() }
        .sheet(item: $editing) { rule in
            JoinRuleEditor(rule: rule, providers: store.s.meetingProviders, onCancel: { editing = nil }) { saved in
                if let j = index(of: saved.id) { store.s.joinRules[j] = saved } else { store.s.joinRules.append(saved) }
                editing = nil
            }
        }
    }

    private func index(of id: String) -> Int? { store.s.joinRules.firstIndex { $0.id == id } }

    /// Loads meetings for the check above even when meeting alerts are off.
    private func refreshCalendar() {
        calendar.refreshIfNeeded(wantReminders: store.s.alertsEnabled && store.s.alertReminders, force: true)
    }

    private func move(_ id: String, by step: Int) {
        guard let i = index(of: id) else { return }
        let j = i + step
        guard store.s.joinRules.indices.contains(j) else { return }
        store.s.joinRules.swapAt(i, j)
    }

    private func summary(_ r: JoinRule) -> String {
        var parts: [String] = []
        if !r.calendarIDs.isEmpty {
            let names = r.calendarIDs.compactMap { calendar.store.calendar(withIdentifier: $0)?.title }
            parts.append("Calendar: " + (names.isEmpty ? "\(r.calendarIDs.count) chosen" : names.joined(separator: ", ")))
        }
        if !r.terms.isEmpty { parts.append("Client: " + r.terms.joined(separator: ", ")) }
        if !r.providerID.isEmpty {
            parts.append(store.s.meetingProviders.first { $0.id == r.providerID }?.name ?? "A removed service")
        }
        let when = parts.isEmpty ? "Any meeting" : parts.joined(separator: " · ")
        return "\(when) → \(RuleText.target(r))"
    }
}

/// A text box for a comma-separated list. It keeps exactly what you type while you type it; a plain
/// binding would tidy the text on every keystroke and swallow the comma you just typed.
struct ListField: View {
    let prompt: String
    @Binding var items: [String]
    @State private var text = ""

    private static func parse(_ text: String) -> [String] {
        text.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    var body: some View {
        TextField(prompt, text: $text)
            .labelsHidden()
            .onAppear { text = items.joined(separator: ", ") }
            .onChange(of: text) { _, new in
                let parsed = Self.parse(new)
                if parsed != items { items = parsed }
            }
            .onChange(of: items) { _, new in
                if Self.parse(text) != new { text = new.joined(separator: ", ") }   // changed elsewhere, e.g. Reset
            }
    }
}

enum RuleText {
    static func target(_ r: JoinRule) -> String {
        switch r.openWith {
        case .systemDefault: return "default app"
        case .app: return r.appBundleID.isEmpty ? "an app (not chosen yet)" : Sensors.appName(r.appBundleID)
        case .browser:
            guard !r.browserBundleID.isEmpty else { return "a browser (not chosen yet)" }
            var t = Sensors.appName(r.browserBundleID)
            if !r.browserProfile.isEmpty {
                let name = BrowserProfiles.list(r.browserBundleID).first { $0.folder == r.browserProfile }?.name ?? r.browserProfile
                t += " (\(name))"
            }
            return t
        }
    }
}

/// The sheet for adding or changing one rule, in the same order the user thinks about it:
/// which meetings, which meeting app, then how to open it.
struct JoinRuleEditor: View {
    @State var rule: JoinRule
    let providers: [MeetingProvider]
    let onCancel: () -> Void
    let onSave: (JoinRule) -> Void
    @ObservedObject private var calendar = CalendarService.shared
    @State private var browsers: [String] = []
    @State private var profiles: [BrowserProfiles.Profile] = []

    init(rule: JoinRule, providers: [MeetingProvider], onCancel: @escaping () -> Void, onSave: @escaping (JoinRule) -> Void) {
        _rule = State(initialValue: rule)
        self.providers = providers
        self.onCancel = onCancel
        self.onSave = onSave
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Rule name", text: $rule.name)
                }
                Section {
                    if calendar.eventsAuthorized {
                        ForEach(calendar.store.calendars(for: .event).sorted { $0.title < $1.title }, id: \.calendarIdentifier) { cal in
                            Toggle(isOn: Binding(
                                get: { rule.calendarIDs.contains(cal.calendarIdentifier) },
                                set: { on in
                                    rule.calendarIDs.removeAll { $0 == cal.calendarIdentifier }
                                    if on { rule.calendarIDs.append(cal.calendarIdentifier) }
                                })) {
                                HStack {
                                    Circle().fill(Color(nsColor: cal.color)).frame(width: 9, height: 9)
                                    Text(cal.title)
                                    Text(cal.source.title).foregroundStyle(.secondary).font(.callout)
                                }
                            }
                        }
                    } else {
                        Text("Allow calendar access (Meeting Alerts tab) to pick calendars.").foregroundStyle(.secondary)
                    }
                    TextField("Client (optional)", text: $rule.clientTerms, prompt: Text("names, words or email domains, comma separated"))
                } header: { Text("1. Which meetings") } footer: {
                    Text("Tick no calendars to match any calendar. Client words are looked for in the title, notes, organizer and invitee emails, so “acme.com” catches everyone from Acme.")
                }
                Section("2. Which meeting app") {
                    Picker("Meeting link is", selection: $rule.providerID) {
                        Text("Any meeting service").tag("")
                        ForEach(providers) { Text($0.name).tag($0.id) }
                    }
                }
                Section {
                    Picker("Open it in", selection: $rule.openWith) {
                        Text("My Mac's default app").tag(JoinRule.OpenWith.systemDefault)
                        Text("A specific app (e.g. Zoom, Teams)").tag(JoinRule.OpenWith.app)
                        Text("A browser").tag(JoinRule.OpenWith.browser)
                    }
                    if rule.openWith == .app {
                        HStack {
                            Text(rule.appBundleID.isEmpty ? "No app chosen" : Sensors.appName(rule.appBundleID))
                                .foregroundStyle(rule.appBundleID.isEmpty ? Color.secondary : Color.primary)
                            Spacer()
                            Button("Choose app…") { chooseApp() }
                        }
                    }
                    if rule.openWith == .browser {
                        Picker("Browser", selection: $rule.browserBundleID) {
                            Text("Choose…").tag("")
                            ForEach(browsers, id: \.self) { Text(Sensors.appName($0)).tag($0) }
                        }
                        if BrowserProfiles.supportsProfiles(rule.browserBundleID) {
                            if profiles.isEmpty {
                                TextField("Profile folder", text: $rule.browserProfile, prompt: Text("e.g. Profile 1 (blank = last used)"))
                            } else {
                                Picker("Profile", selection: $rule.browserProfile) {
                                    Text("Last used").tag("")
                                    ForEach(profiles, id: \.folder) { Text($0.name).tag($0.folder) }
                                    if !rule.browserProfile.isEmpty, !profiles.contains(where: { $0.folder == rule.browserProfile }) {
                                        Text(rule.browserProfile).tag(rule.browserProfile)
                                    }
                                }
                            }
                        }
                    }
                } header: { Text("3. How to open it") } footer: {
                    Text("Profiles work with Chrome, Edge, Brave, Vivaldi and Chromium.")
                }
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("Cancel", action: onCancel).keyboardShortcut(.cancelAction)
                Button("Save") { onSave(rule) }.keyboardShortcut(.defaultAction)
                    .disabled(rule.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding()
        }
        .frame(width: 560, height: 600)
        .onAppear {
            browsers = BrowserProfiles.browsers()
            if !rule.browserBundleID.isEmpty, !browsers.contains(rule.browserBundleID) { browsers.append(rule.browserBundleID) }
            profiles = BrowserProfiles.list(rule.browserBundleID)
        }
        .onChange(of: rule.browserBundleID) { _, id in
            profiles = BrowserProfiles.list(id)
            if !BrowserProfiles.supportsProfiles(id) { rule.browserProfile = "" }
        }
    }

    private func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier {
            rule.appBundleID = id
        }
    }
}
