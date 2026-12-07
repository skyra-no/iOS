# Use Skyra surveys in an iOS app

## How it works

**Skyra** decides which survey a visitor sees, how many visitors see it and when it
may come back, and runs the survey itself: the questions, the answers and sending
them to Skyra. You set all of this up in the dashboard.

**The SDK** remembers what each visitor did with each survey, asks Skyra which survey
to show, and shows it in your app as part of the page.

**You** set Skyra up once, place a survey view where a survey may show, and tell Skyra
where the visitor is with traits such as `screen`.

## What you need

From Skyra (ask at support@skyra.no):

- your organisation's slug;
- app surveys switched on for your organisation.

In the Skyra dashboard, a published inline survey that runs in the app: in the
survey's **Publish** step, under **Where to show**, choose **App**. An app survey never
shows on your website. Set **Show to how many visitors?**, **Retake in** and
**Retrigger after** in the same place.

To show a survey only on some screens, or to some users, add audience rules on traits
such as `screen`. They need **Audience targeting**, switched on by an organisation
admin under **Settings → General → Early access · Organisation**. A survey without
audience rules doesn't need it.

In your project: Xcode 16.0+ and an app supporting iOS 15+. The examples use SwiftUI.

## 1. Add the SDK

Add `https://github.com/skyra-no/iOS` with **Up to Next Minor Version** from `0.3.0`.

## 2. Set up Skyra when the app starts

```swift
import Skyra
import SwiftUI

@main
struct MyApp: App {
    init() {
        try? Skyra.configure(SkyraConfiguration(
            organization: "acme",
            language: "nb"
        ))
    }

    var body: some Scene {
        WindowGroup { ContentView() }
    }
}
```

After that, `Skyra.shared` works anywhere in the app.

| Setting | Meaning |
| --- | --- |
| `organization` | Your organisation's slug in Skyra, such as `acme`: the `org` in your website's installation script. Required. |
| `language` | The language you'd like surveys in, such as `nb` or `en-GB`. Skyra picks the first language the survey has from: this one, the device's preferred language, then the survey's main language. `nb` and `no` count as the same. |
| `traits` | Traits that hold for the whole session, such as `plan`. |
| `persistence` | `.persistent` (default) keeps what visitors did in UserDefaults; `.ephemeral` keeps it in memory. |

`configure` throws only when a setting is unusable, such as a misspelled slug. When a
session trait changes, for example after login, call `configure` again with the new
traits. Nothing is lost: what the visitor has done is kept in storage, not in the
instance.

## 3. Ask for a survey

```swift
let survey = try? await Skyra.shared.getSurveys(traits: ["screen": "home"]).first
```

`survey` is the survey to show, or `nil`. Skyra matches the traits against the survey's
audience rules, so a survey aimed at the home screen comes back with `["screen": "home"]`.

Ask wherever a survey may show. Asking again is harmless.

`try?` means an error just shows no survey. To see why, use `do`/`catch`
([Errors](#errors)).

## 4. Show the survey

Place `SkyraSurveyView` where the survey should appear, as part of the page:

```swift
import Skyra
import SwiftUI

struct HomeView: View {
    @State private var survey: SkyraSurvey?

    var body: some View {
        ScrollView {
            HomeContent()
            SkyraSurveyView(survey)
                .padding(.horizontal)
        }
        .task {
            survey = try? await Skyra.shared.getSurveys(traits: ["screen": "home"]).first
        }
    }
}
```

The view shows the survey where you place it, and nothing when there's none. It hides
itself when the visitor is done.

`onDone` tells you when that happens: `.completed`, `.rejected`, or `nil` if the survey
couldn't be shown, for example offline. In a sheet, use it to close the sheet:

```swift
.sheet(item: $survey) { survey in
    SkyraSurveyView(survey, onDone: { _ in self.survey = nil })
}
```

### Layout and look

The view has no padding or background of its own, and scrolls inside when it has less
room than the survey. The survey's colours and fonts are set in the Skyra dashboard. To
change the page's HTML, see [advanced use](Advanced.md#your-own-web-view).

## What the SDK remembers

For each survey, the SDK keeps the visitor's last step:

| `SkyraState.Status` | Meaning | Effect on the next `getSurveys` |
| --- | --- | --- |
| `.capture` | The survey loaded and its session started. The visitor may not have answered yet. | Still returned, first, and continues at the same question. |
| `.completed` | The visitor finished. | Left out until **Retake in** has passed. |
| `.rejected` | The visitor closed it with × before finishing. | Left out until **Retrigger after** has passed. |

Skyra also shows each app survey to only its share of visitors. A visitor who isn't
picked gets nothing for a while, at least an hour, however often the app asks. One who
started answering always gets it back.

The share of visitors and the retake and retrigger times are set on the survey in
Skyra, so you can change them without an app update.

To show a survey to a visitor only once, set **Retake in** and **Retrigger after** to
their longest, 12 months. To keep a group of users from seeing surveys, send a trait
such as `surveys: "off"` and exclude it with an audience rule on each survey.

## Errors

| Error | Meaning |
| --- | --- |
| `SkyraError.notConfigured` | `Skyra.shared` was used before `Skyra.configure`. `SkyraSurveyView` shows nothing and calls `onDone(nil)`. |
| `SkyraError.invalidConfiguration` | A setting is not usable. Traits: at most 49; names of letters, digits, `_` and `-`; values up to 256 characters. |
| `SkyraError.invalidTraits` | A trait passed to `getSurveys` breaks the same rules, or configured and passed traits together exceed 49. |
| `SkyraError.invalidState` | What was stored is not readable or has no valid visitor ID. |
| `SkyraError.storageFailure` | The state could not be read or written. |
| `SkyraError.requestTooLarge` | The request would exceed the service's 64 KB limit. Send fewer or shorter traits. |
| `SkyraError.decisionHTTPStatus(code)` | Skyra answered with this status. 404 means it doesn't know the organisation. |
| `SkyraError.invalidDecisionResponse` | Skyra's answer could not be understood. |

`getSurveys` can also throw `URLError` and `CancellationError`. It gives up after 1.5
seconds and doesn't retry.

## Troubleshooting

**No survey comes back.**
- Check the survey: published, inline, set to **App** under **Where to show**, and the
  traits you pass match its audience rules, including the screen. If **Where to show**
  has no **App** choice, ask support@skyra.no.
- **Show to how many visitors?** below 100%: this visitor wasn't picked. Use 100% while
  testing.
- Audience rules aren't saved unless Audience targeting is on.
- `print(try Skyra.shared.state())`. A `Completed` or `Rejected` survey is left out until
  its retake or retrigger time has passed. Use `.ephemeral` persistence while testing to
  start empty on each launch.
- If your app only allows some hosts, allow `ingest.skyra.no` (the decision service)
  and `survey.skyra.no` (the survey itself).

**The survey doesn't show in SwiftUI previews.** Call `Skyra.configure` in the preview.
It then asks Skyra for real.

**A finished survey comes back straight away, or progress is lost.** App surveys
aren't fully switched on for your organisation: ask support@skyra.no.

To show the survey in a web view of your own, see
[advanced use](Advanced.md#your-own-web-view).
