import Retainwise
import SwiftUI

struct ContentView: View {
    var body: some View {
        TabView {
            NavigationView { HomeScreen() }
                .tabItem { Label("Home", systemImage: "house") }
            NavigationView { SettingsScreen() }
                .tabItem { Label("Settings", systemImage: "gear") }
        }
    }
}

struct HomeScreen: View {
    @EnvironmentObject var events: EventFeed
    @State private var userId = "user_42"
    @State private var surveyKey = "nps"

    var body: some View {
        Form {
            Section("Person") {
                TextField("User id", text: $userId)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                Button("Identify") {
                    // In your app, userHash comes from your server: HMAC-SHA256 of the user id with your identity secret.
                    Retainwise.identify(userId: userId, traits: ["first_name": "Ada", "email": .string("\(userId)@example.com"), "plan": "pro"])
                    Retainwise.group(id: "acc_1", traits: ["name": "Orbitly", "seats": 12])
                }
                Button("Log out (reset)", role: .destructive) { Retainwise.reset() }
            }
            Section("Surveys") {
                Button("Track report_exported") { Retainwise.track("report_exported", properties: ["format": "csv"]) }
                TextField("Survey key", text: $surveyKey)
                    .textInputAutocapitalization(.never)
                    .disableAutocorrection(true)
                Button("Show it (forced, test key only)") { Retainwise.show(survey: surveyKey, force: true) }
                Button("Preview every question type") {
                    if let s = try? Survey.decode(Data(DemoSurvey.json.utf8)) { Retainwise.preview(s, traits: ["first_name": "Ada"]) }
                }
                Button("Close the survey") { Retainwise.close() }
            }
            Section("Events") {
                if events.lines.isEmpty { Text("None yet").foregroundColor(.secondary) }
                ForEach(Array(events.lines.enumerated()), id: \.offset) { _, line in Text(line).font(.footnote.monospaced()) }
            }
        }
        .navigationTitle("retainwise demo")
        .retainwiseScreen("Home")
    }
}

struct SettingsScreen: View {
    @State private var language = "en"

    var body: some View {
        Form {
            Picker("Survey language", selection: $language) {
                ForEach(["en", "fr", "de", "es"], id: \.self) { Text($0) }
            }
            .onChange(of: language) { l in Retainwise.set(language: l) }
            Text("SDK \(Retainwise.version)").foregroundColor(.secondary)
        }
        .navigationTitle("Settings")
        .retainwiseScreen("Settings")
    }
}

/// A survey payload with every kind of step, for Preview (nothing is saved).
enum DemoSurvey {
    static let json = """
    {"id":"00000000-0000-4000-8000-0000000000de","version":1,"locale":"en","delay_ms":0,"org":"Tidewell",
     "appearance":{"position":"bottom-right","color":"#2846EB","radius":12,"theme":"auto","powered_by":true},
     "questions":[
      {"id":"score","type":"nps","text":"Hi {{first_name | there}}, how likely are you to recommend Tidewell?","required":true,
       "labels":{"low":"Not likely","high":"Very likely"},"logic":[{"op":"lte","value":6,"goto":"fix"}]},
      {"id":"love","type":"multi","text":"What do you love?","required":true,
       "options":[{"id":"speed","label":"Speed"},{"id":"price","label":"Price"},{"id":"support","label":"Support"}]},
      {"id":"review","type":"button","text":"Would you leave us a review?","required":false,"label":"Write a review",
       "url":"https://example.com/review","promoters_only":true},
      {"id":"fix","type":"text","text":"What should we fix first?","required":false,"placeholder":"A sentence or two","voice":true,
       "show_if":{"match":"all","rules":[{"q":"score","op":"lte","value":6}]}},
      {"id":"editor","type":"stars","text":"Rate the new editor","required":true},
      {"id":"ease","type":"ces","text":"Tidewell made it easy to get done what I came to do.","required":true,
       "labels":{"low":"Strongly disagree","high":"Strongly agree"}},
      {"id":"plan","type":"single","text":"Which plan are you on?","required":true,"options":[{"id":"free","label":"Free"},{"id":"pro","label":"Pro"}]},
      {"id":"again","type":"yesno","text":"Would you buy again?","required":true},
      {"id":"reach","type":"contact","text":"Can we follow up?","required":false,"fields":["name","email"],"privacy":"We only use this to reply."},
      {"id":"note","type":"message","text":"One last thing","body":"We read every answer.","required":false,"label":"Got it"},
      {"id":"thanks","type":"thanks","text":"Thank you, {{first_name | friend}}!","body":"Our team reads every answer.","required":false}
     ]}
    """
}
