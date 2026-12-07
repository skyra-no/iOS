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

1. In Xcode, choose **File → Add Package Dependencies…**.
2. Enter `https://github.com/skyra-no/iOS`.
3. Choose **Up to Next Minor Version** and enter `0.3.0`.
4. Add the **Skyra** product to your app target.

## 2. Set up Skyra when the app starts

Call `Skyra.configure` in your `App` struct's `init`:

```swift
import Skyra
import SwiftUI

@main
struct ShopApp: App {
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

If your app starts from an `AppDelegate`, call it in
`application(_:didFinishLaunchingWithOptions:)` instead. After that, `Skyra.shared`
works anywhere in the app: in views, view models, routers and coordinators.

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
let survey = try? await Skyra.shared.getSurveys(traits: ["screen": "product"]).first
```

`survey` is the survey Skyra wants to show this visitor right now, or `nil`. Traits are
`[String: String]`. The ones you pass here are added to the configured ones, and the
dashboard's audience rules match on them: a survey aimed at the product screen comes
back when you pass `["screen": "product"]`.

Ask when the visitor arrives somewhere a survey may show: when a screen appears, after
an order goes through, or on a route change. Asking again, for example when SwiftUI
shows the screen a second time, is harmless. Skyra decides from what the visitor has
already done, and won't show a survey it shouldn't.

`try?` turns every error into "no survey this time". The request gives up after 1.5
seconds and isn't retried. To find out why there's no survey, use `do`/`catch` and see
[Errors](#errors).

## 4. Show the survey

Place `SkyraSurveyView` where the survey should appear, as part of the page:

```swift
import Skyra
import SwiftUI

struct ProductPage: View {
    @State private var survey: SkyraSurvey?

    var body: some View {
        ScrollView {
            ProductDetails()
            SkyraSurveyView(survey)
            SimilarProducts()
        }
        .task {
            survey = try? await Skyra.shared.getSurveys(traits: ["screen": "product"]).first
        }
    }
}
```

The view shows the survey where you place it, and nothing when there's none. It hides
itself when the visitor is done.

It also works in a sheet: `.sheet(item: $survey) { SkyraSurveyView($0) }`.

You can also ask in a view model or router, and show `SkyraSurveyView(model.survey)` in
the page.

### Change how it looks

The view shows this page, filling in `{{lang}}`, `{{config}}` and `{{slug}}`:

```html
<!doctype html>
<html lang="{{lang}}">
  <head>
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <style>
      html, body { margin: 0; background: transparent; }
      body { display: flow-root; padding: 12px 16px; --skyra-app-chrome-position: static; }
      skyra-survey { display: block; }
    </style>
    <script>{{config}}</script>
    <script src="https://survey.skyra.no/skyra-survey.js"></script>
  </head>
  <body>
    <skyra-survey slug="{{slug}}"></skyra-survey>
  </body>
</html>
```

To change it, copy it, edit the HTML or CSS, and pass it in:

```swift
SkyraSurveyView(survey, template: myTemplate)
```

Keep the three placeholders and the widget's script. The page is available as
`SkyraSurveyView.defaultTemplate`.

## What the SDK remembers

For each survey, the SDK keeps the visitor's last step:

| `SkyraState.Status` | Meaning | Effect on the next `getSurveys` |
| --- | --- | --- |
| `.capture` | The survey loaded and its session started. The visitor may not have answered yet. | Still returned, first, and continues at the same question. |
| `.completed` | The visitor finished. | Left out until **Retake in** has passed. |
| `.rejected` | The visitor closed it with × before finishing. | Left out until **Retrigger after** has passed. |
| `.selected` | Only found in older data. | Still returned. |

Skyra also shows each app survey to only its share of visitors. A visitor who isn't
picked gets nothing for a while, at least an hour, however often the app asks. One who
started answering always gets it back.

The share of visitors and the retake and retrigger times are set on the survey in
Skyra, so you can change them without an app update. A survey's entry is dropped 400
days after it last changed.

To show a survey to a visitor only once, set **Retake in** and **Retrigger after** to
their longest, 12 months. To keep a group of users from seeing surveys, send a trait
such as `surveys: "off"` and exclude it with an audience rule on each survey.

## Errors

| Error | Meaning |
| --- | --- |
| `SkyraError.notConfigured` | `Skyra.shared` was used before `Skyra.configure`. |
| `SkyraError.invalidConfiguration` | A setting is not usable. Traits: at most 50 traits, `channel` included; names of letters, digits, `_` and `-`; values up to 256 characters. |
| `SkyraError.invalidTraits` | A trait passed to `getSurveys` breaks the same rules, or configured and passed traits together, with `channel`, exceed 50. |
| `SkyraError.invalidState` | What was stored is not readable or has no valid visitor ID. |
| `SkyraError.storageFailure` | The state could not be read or written. |
| `SkyraError.requestTooLarge` | The request would exceed the service's 64 KB limit. Send fewer or shorter traits. |
| `SkyraError.decisionHTTPStatus(code)` | Skyra answered with this status. 404 means it doesn't know the organisation. |
| `SkyraError.invalidDecisionResponse` | Skyra's answer could not be understood. |

`getSurveys` can also throw `URLError`, for example on a timeout, and
`CancellationError` when its task is cancelled, such as when the visitor leaves the
screen before Skyra answers.

## Troubleshooting

**No survey comes back.**
- Replace `try?` with `do`/`catch` and print the error.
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

**The survey doesn't show in SwiftUI previews.** Previews don't run your `App` struct,
so Skyra isn't configured there. Call `Skyra.configure` inside the preview to see a
survey; it then asks Skyra for real.

**A finished survey comes back straight away, or progress is lost.** App surveys
aren't fully switched on for your organisation: ask support@skyra.no.

To show the survey in a web view of your own, see
[your own web view](Reference.md#your-own-web-view).
