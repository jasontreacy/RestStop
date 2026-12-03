// Checks the logic that needs no windows: Join rules, saved settings, posture tips, working hours. Run: ./test.sh
import Foundation

var failures = 0
func check(_ ok: Bool, _ what: String, line: Int = #line) {
    print(ok ? "ok   \(what)" : "FAIL \(what) (line \(line))")
    if !ok { failures += 1 }
}

let providers = MeetingProvider.defaults
func ctx(cal: String = "work", title: String = "Sync", notes: String? = nil, location: String? = nil,
         url: String? = nil, attendees: [String] = []) -> MeetingContext {
    MeetingContext(calendarID: cal, calendarTitle: cal.capitalized, title: title, location: location, notes: notes,
                   url: url, organizer: nil, attendees: attendees)
}

// Finding links
let zoomNotes = "Join here: https://acme.zoom.us/j/123?pwd=abc. Backup https://meet.google.com/abc-defg-hij"
let found = JoinRules.links(in: [zoomNotes], providers: providers)
check(found.count == 2, "finds both links")
check(found.first?.url.absoluteString == "https://acme.zoom.us/j/123?pwd=abc", "trims trailing period from link")
check(found.first?.provider.id == "zoom", "subdomain of zoom.us counts as Zoom")
check(JoinRules.links(in: ["https://notzoom.us/j/1 https://example.com"], providers: providers).isEmpty, "ignores look-alike and plain links")
let safe = "https://nam12.safelinks.protection.outlook.com/?url=https%3A%2F%2Fteams.microsoft.com%2Fl%2Fmeetup-join%2F19%253ameeting&data=x"
check(JoinRules.links(in: [safe], providers: providers).first?.provider.id == "teams", "unwraps Outlook safe links")
check(JoinRules.links(in: ["<https://teams.microsoft.com/l/meetup-join/abc>"], providers: providers).first?.url.absoluteString
      == "https://teams.microsoft.com/l/meetup-join/abc", "handles links in angle brackets")
var custom = providers
custom.append(MeetingProvider(id: "corp", name: "Corp Video", domains: ["video.corp.example"]))
check(JoinRules.links(in: ["https://video.corp.example/room/1"], providers: custom).first?.provider.id == "corp", "user-added service is recognized")
check(JoinRules.links(in: ["https://zoom.us/j/1"], providers: []).isEmpty, "removing every service means no Join links")

// Rules
var clientRule = JoinRule(); clientRule.name = "Acme in Chrome"; clientRule.clientTerms = "acme.com, Acme Corp"
clientRule.openWith = .browser; clientRule.browserBundleID = "com.google.Chrome"; clientRule.browserProfile = "Profile 2"
var calRule = JoinRule(); calRule.name = "Personal"; calRule.calendarIDs = ["home"]
var zoomRule = JoinRule(); zoomRule.name = "Zoom app"; zoomRule.providerID = "zoom"; zoomRule.openWith = .app; zoomRule.appBundleID = "us.zoom.xos"
let rules = [clientRule, calRule, zoomRule]

let acme = ctx(notes: "https://zoom.us/j/9", attendees: ["Pat pat@acme.com"])
check(JoinRules.plan(for: acme, rules: rules, providers: providers)?.rule?.name == "Acme in Chrome", "client email domain wins over later Zoom rule")
let home = ctx(cal: "home", notes: "https://zoom.us/j/9")
check(JoinRules.plan(for: home, rules: rules, providers: providers)?.rule?.name == "Personal", "calendar rule matches")
let other = ctx(notes: "https://zoom.us/j/9")
check(JoinRules.plan(for: other, rules: rules, providers: providers)?.rule?.name == "Zoom app", "provider rule matches")
let meet = ctx(notes: "https://meet.google.com/abc")
let meetPlan = JoinRules.plan(for: meet, rules: rules, providers: providers)
check(meetPlan != nil && meetPlan?.rule == nil, "no rule fits → default app")
check(JoinRules.plan(for: ctx(notes: "no link"), rules: rules, providers: providers) == nil, "no link → no Join button")
let both = ctx(notes: "https://meet.google.com/abc then https://zoom.us/j/5")
check(JoinRules.plan(for: both, rules: [zoomRule], providers: providers)?.link.absoluteString == "https://zoom.us/j/5", "provider rule picks its own link")
var off = clientRule; off.enabled = false
check(JoinRules.plan(for: acme, rules: [off], providers: providers)?.rule == nil, "turned-off rule is skipped")
check(JoinRules.plan(for: ctx(title: "ACME CORP weekly", notes: "https://zoom.us/j/1"), rules: rules, providers: providers)?.rule?.name
      == "Acme in Chrome", "client words match title, any case")

// Saved settings
let old = Data(#"{"workMinutes": 25}"#.utf8)
let decoded = Settings.decode(old)
check(decoded?.workMinutes == 25 && decoded?.meetingProviders == MeetingProvider.defaults && decoded?.joinRules == [], "older settings load with default rules")
let partial = Data(#"{"joinRules": [{"name": "Only a name"}]}"#.utf8)
check(Settings.decode(partial)?.joinRules.first?.name == "Only a name", "a rule missing fields still loads")
let roundTrip = try! JSONEncoder().encode(Settings())
check(Settings.decode(roundTrip) == Settings(), "settings survive save and load")

// Posture tips
var ps = Settings()
let tipsSeen = Set((0..<ps.postureTips.count).map { ps.postureMessage($0) })
check(tipsSeen.count == ps.postureTips.count, "cycles through every posture tip")
check(ps.postureMessage(1) != ps.postureMessage(2), "next posture tip differs")
check(ps.postureMessage(-1) == ps.postureTips.last, "negative counts don't crash")
ps.postureVaried = false
check(ps.postureMessage(3) == ps.postureText, "single-message mode uses my text")
ps.postureVaried = true; ps.postureTips = ["", "  "]
check(ps.postureMessage(0) == ps.postureText, "blank tip list falls back to my text")

// Links for the Zoom and Teams apps
func appLink(_ link: String, _ app: String) -> String? {
    URL(string: link).flatMap { JoinRules.appLink($0, appBundleID: app) }?.absoluteString
}
check(appLink("https://acme.zoom.us/j/123456?pwd=abc.1", "us.zoom.xos") == "zoommtg://acme.zoom.us/join?action=join&confno=123456&pwd=abc.1",
      "Zoom link becomes a Zoom app link")
check(appLink("https://zoom.us/my/pat", "us.zoom.xos") == nil, "Zoom personal-name link is left alone")
check(appLink("https://meet.google.com/abc", "us.zoom.xos") == nil, "the Zoom app isn't handed another service's link")
let teamsLink = "https://teams.microsoft.com/l/meetup-join/19%3ameeting_x%40thread.v2/0?context=%7b%22Tid%22%3a%221%22%7d"
check(appLink(teamsLink, "com.microsoft.teams2") == teamsLink.replacingOccurrences(of: "https://", with: "msteams://"),
      "Teams link becomes a Teams app link and is otherwise untouched")
check(appLink("https://zoom.us/j/1", "com.google.Chrome") == nil, "other apps get the plain link")

// Working hours
var h = Settings(); h.hoursEnabled = true; h.hoursStart = 9 * 60; h.hoursEnd = 18 * 60; h.hoursDays = [2, 3, 4, 5, 6]
check(h.withinHours(weekday: 2, minute: 10 * 60), "Monday 10:00 is inside 9 to 6 on weekdays")
check(!h.withinHours(weekday: 2, minute: 18 * 60), "6:00 pm is outside")
check(!h.withinHours(weekday: 1, minute: 10 * 60), "Sunday is outside")
h.hoursStart = 22 * 60; h.hoursEnd = 6 * 60; h.hoursDays = [6]   // a Friday night shift
check(h.withinHours(weekday: 6, minute: 23 * 60), "Friday 11 pm is inside a Friday overnight shift")
check(h.withinHours(weekday: 7, minute: 2 * 60), "Saturday 2 am still belongs to Friday's shift")
check(!h.withinHours(weekday: 6, minute: 2 * 60), "Friday 2 am does not")
h.hoursEnabled = false
check(h.withinHours(weekday: 1, minute: 0), "working hours off means always")

// Which meeting the menu shows
struct Meeting { let name: String; let start: Date; let end: Date }
let noon = Date(timeIntervalSince1970: 1_800_000_000)
func meeting(_ name: String, _ from: Double, _ to: Double) -> Meeting {   // minutes from "now"
    Meeting(name: name, start: noon.addingTimeInterval(from * 60), end: noon.addingTimeInterval(to * 60))
}
func menuPick(_ items: [Meeting]) -> String? {
    MeetingPicker.forMenu(items, now: noon, start: { $0.start }, end: { $0.end })?.name
}
check(menuPick([meeting("Focus", -240, 240), meeting("Standup", -5, 25)]) == "Standup", "a meeting inside a long block is shown, not the block")
check(menuPick([meeting("Focus", -240, 240), meeting("Client", 10, 40)]) == "Client", "a meeting starting within 15 minutes wins")
check(menuPick([meeting("Focus", -240, 240), meeting("Later", 60, 90)]) == "Focus", "otherwise the one going on now")
check(menuPick([meeting("Done", -90, -30), meeting("Later", 60, 90)]) == "Later", "finished meetings are skipped")
check(menuPick([meeting("Tomorrow", 13 * 60, 14 * 60)]) == nil, "nothing in the next 12 hours shows nothing")

print(failures == 0 ? "All logic checks passed" : "\(failures) check(s) failed")
exit(failures == 0 ? 0 : 1)
