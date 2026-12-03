# Use Skyra surveys in an iOS app

## How it works

**Skyra** decides which survey a visitor sees, how many visitors see it and when it
may come back, and runs the survey itself: the questions, the answers and sending
them to Skyra. The survey runs in a web view, the same way it does on a website.

**The SDK** remembers what each visitor did with each survey, asks Skyra which
survey to show, and stores what the survey reports from the web view.

**You** add the SDK, ask for a survey when the screen changes, and show the survey
you get in a web view, using the page and handler the SDK gives you.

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

In your project: Xcode 16.0+ and an app supporting iOS 15+.

## 1. Add the SDK

1. In Xcode, choose **File → Add Package Dependencies…**.
2. Enter `https://github.com/skyra-no/iOS`.
3. Choose **Up to Next Minor Version** and enter `0.2.0`.
4. Add the **Skyra** product to your app target.

## 2. Create one instance

```swift
import Skyra

let skyra = try Skyra(configuration: .init(
    organization: "acme",
    language: "nb",
    traits: ["plan": "premium"]
))
```

Create it once, for example at app start, and keep it. It's safe to use from any
thread.

| Setting | Meaning |
| --- | --- |
| `organization` | Your organisation's slug in Skyra, such as `acme`: the `org` in your website's installation script. Required. |
| `language` | The language you'd like surveys in, such as `nb` or `en-GB`. A preference: see `language` in step 3. |
| `traits` | Traits that hold for the whole session, such as `plan`. |
| `persistence` | `.persistent` (default) keeps what visitors did in UserDefaults; `.ephemeral` keeps it in memory. |

To keep it somewhere else, see [custom storage](Reference.md#custom-storage).

## 3. Ask for a survey

Call `getSurveys` when the screen or a trait changes:

```swift
let surveys: [SkyraSurvey]
do {
    surveys = try await skyra.getSurveys(traits: ["screen": "checkout"])
} catch {
    print("Skyra:", error)   // see Errors below
    surveys = []
}
guard let survey = surveys.first else { return }   // nothing to show
```

Show the first survey; one the visitor has started always comes first. An empty list,
or an error, means show nothing.

Each `SkyraSurvey` has:

| Field | Meaning |
| --- | --- |
| `slug` | The survey, as `organisation/survey`, such as `acme/feedback`. |
| `language` | The language to show it in. Skyra picks the first language the survey has from: your configured `language`, the device's preferred language, then the survey's main language. `nb` and `no` count as the same, so you can ask for `nb` and get `no`. |

The traits you pass are added to the configured ones for this call. Screens are
traits: a survey aimed at the checkout screen comes back when you pass
`["screen": "checkout"]`. The request gives up after 1.5 seconds and isn't retried,
so a slow network means no survey this time.

## 4. Show the survey in a web view

The survey runs inside the web view, so the app can't see what the visitor does
there. The SDK gives you two things to connect them: a page that loads the survey,
and a handler that receives what the survey reports and stores it.

```swift
let html = """
    <!doctype html>
    <html lang="\(survey.language)">
      <head>
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <script>\(try skyra.widgetConfig())</script>
        <script src="https://survey.skyra.no/skyra-survey.js"></script>
      </head>
      <body>
        <skyra-survey slug="\(survey.slug)"></skyra-survey>
      </body>
    </html>
    """

let configuration = WKWebViewConfiguration()
configuration.userContentController.add(skyra.messageHandler, name: Skyra.messageHandlerName)
let webView = WKWebView(frame: .zero, configuration: configuration)
webView.loadHTMLString(html, baseURL: URL(string: "https://app.acme.com")!)
```

- `widgetConfig()` tells the survey your organisation and your traits, and has it
  report to the app.
- `skyra.messageHandler` receives every report, for example "started", "on question
  2" or "finished", and stores it. That's how the next `getSurveys` knows a survey
  was finished. It ignores reports from frames embedded in your page.
- Register one handler under `Skyra.messageHandlerName`: this one, or the one with a
  listener [below](#hearing-what-the-visitor-does). WebKit raises an exception, and the
  app crashes, when the same name is registered twice.
- `<html lang="\(survey.language)">` shows the survey in the language Skyra chose, which
  can differ from your configured language.
- Use an `https` `baseURL`. The host doesn't have to exist; nothing is loaded from it.
- When you're done with the web view, for example when its screen is dismissed, call
  `configuration.userContentController.removeScriptMessageHandler(forName: Skyra.messageHandlerName)`.
  The configuration holds on to the handler until then.

Everything is stored as it happens, so there's nothing to do when the web view
closes. A visitor who leaves halfway continues at the same question next time.

### Hearing what the visitor does

To react to the survey, for example to close the web view, implement
`SkyraSurveyListener` and register `skyra.messageHandler(listener:)` **instead of**
`skyra.messageHandler`:

```swift
final class SurveyViewController: UIViewController, SkyraSurveyListener {
    func surveyDidChange(_ slug: String, to state: SkyraState.Status) {
        switch state {
        case .rejected:
            dismiss(animated: true)
        case .completed:
            // A thank-you card may be showing: give the visitor time to read it.
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                self.dismiss(animated: true)
            }
        default:
            break
        }
    }
}

// Where you set up the web view, in place of skyra.messageHandler:
configuration.userContentController.add(
    skyra.messageHandler(listener: self),
    name: Skyra.messageHandlerName
)
```

The listener is called on the main thread, after the change is stored, once per
change:

| State | When |
| --- | --- |
| `.capture` | The survey has loaded and its session has started, before the first answer. |
| `.completed` | The visitor finished: after the last answer, or, when the survey ends with a thank-you card, as soon as that card shows. |
| `.rejected` | The visitor pressed the close button (×) on a question before finishing. |

`.selected` isn't reported for app surveys.

Your app closes the web view, as in the example:

- **On `.rejected`, close at once.** Every question has a close button (×, named
  "Lukk" or "Close" for VoiceOver). Pressing it records the survey as closed: the
  listener gets `.rejected`, and the survey stays away until **Retrigger after** has
  passed.
- **On `.completed`, close after about 3 seconds.** A survey that ends with a thank-you
  card reports `.completed` as soon as the card shows, and the card stays on screen. It
  has no ×; its own button ("Lukk" or "Close") reports nothing more, because the survey
  is already finished. Closing at once would hide the card. A survey without a
  thank-you card reports `.completed` on the last answer, and the 3 seconds is just a
  short pause.

The handler holds the listener weakly, so the view controller can be its own
listener.

## What the SDK remembers

For each survey, the SDK keeps the visitor's last step:

| `SkyraState.Status` | Meaning | Effect on the next `getSurveys` |
| --- | --- | --- |
| `.selected` | The survey was shown and no session has started. The survey doesn't report it for app surveys. | Still returned. |
| `.capture` | The survey loaded and its session started. The visitor may not have answered yet. | Still returned, first, and continues at the same question. |
| `.completed` | The visitor finished. | Left out until **Retake in** has passed. |
| `.rejected` | The visitor closed it with × on a question before finishing. | Left out until **Retrigger after** has passed. |

Skyra also shows each app survey to only its share of visitors. A visitor who isn't
picked gets nothing for a while, at least an hour, however often the app asks. One who
started answering always gets it back.

The share of visitors and the retake and retrigger times are set on the survey in
Skyra, so you can change them without an app update. A survey's entry is dropped 400
days after it last changed.
Merge rules and the stored format are in the [reference](Reference.md).

## Errors

| Error | Meaning |
| --- | --- |
| `SkyraError.invalidConfiguration` | A setting is not usable. Traits: at most 50 traits, `channel` included; names of letters, digits, `_` and `-`; values up to 256 characters. |
| `SkyraError.invalidTraits` | A trait passed to `getSurveys` breaks the same rules, or configured and passed traits together, with `channel`, exceed 50. |
| `SkyraError.invalidState` | What was stored or passed in is not readable or has no valid visitor ID. |
| `SkyraError.storageFailure` | The state could not be read or written. |
| `SkyraError.requestTooLarge` | The request would exceed the service's 64 KB limit. Send fewer or shorter traits. |
| `SkyraError.decisionHTTPStatus(code)` | Skyra answered with this status. 404 means it doesn't know the organisation. |
| `SkyraError.invalidDecisionResponse` | Skyra's answer could not be understood. |

`getSurveys` can also throw `URLError`, for example on a timeout, and
`CancellationError` when its task is cancelled.

## Troubleshooting

**No survey comes back.**
- Check the survey: published, inline, set to **App** under **Where to show**, and the
  traits you pass match its audience rules, including the screen. If **Where to show**
  has no **App** choice, ask support@skyra.no.
- **Show to how many visitors?** below 100%: this visitor wasn't picked. Use 100% while
  testing.
- Audience rules aren't saved unless Audience targeting is on.
- `print(try skyra.state())`. A `Completed` or `Rejected` survey is left out until its
  retake or retrigger time has passed. Use `.ephemeral` persistence while testing to
  start empty on each launch.
- `decisionHTTPStatus(404)`: the organisation slug is wrong.
- `URLError` timeout: Skyra didn't answer within 1.5 seconds.

**The app crashes when it sets up the web view.** A handler is registered twice under
`Skyra.messageHandlerName`, for example both `skyra.messageHandler` and
`skyra.messageHandler(listener:)`. Register one.

**A finished survey comes back straight away, or progress is lost, or `skyra.state()`
stays empty after answering.** No handler is registered under
`Skyra.messageHandlerName`, or app surveys aren't fully switched on for your
organisation: ask support@skyra.no.
