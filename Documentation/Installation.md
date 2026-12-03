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
- the `app-surveys` and `widget-store` features switched on for your organisation.
  `app-surveys` lets a survey run in the app, with its share of visitors and its
  retake and retrigger times. `widget-store` lets the survey in the web view report
  back to the app.

In the Skyra dashboard, a published inline survey set to run in the app: in the
survey's **Publish** step, under **Where to show**, choose **App**. An app survey never
shows on your website. Set **Show to how many visitors?**, **Retake in** and
**Retrigger after** in the same place.

If `app-surveys` is on but **Where to show** has no **Website** / **App** choice, set
the survey up the older way instead: no URL rules and the audience rule **Include if
`channel` equals `app`**. The SDK sends that trait with every request.

Audience rules, such as one on the screen, need **Audience targeting**, switched on
by an organisation admin under **Settings → General → Early access · Organisation**.
The older setup needs it too.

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
| `language` | The language your app shows its content in, such as `nb` or `en-GB`. |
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

- `widgetConfig()` tells the survey your organisation, your traits, and where to
  report: to the app instead of cookies.
- `skyra.messageHandler` receives every report, for example "started", "on question
  2" or "finished", and stores it. That's how the next `getSurveys` knows a survey
  was finished. It ignores reports from frames embedded in your page.
- `<html lang>` makes the survey use the language Skyra chose.
- Use an `https` `baseURL`. The host doesn't have to exist; nothing is loaded from it.
- When the web view goes away, call
  `configuration.userContentController.removeScriptMessageHandler(forName: Skyra.messageHandlerName)`.

Everything is stored as it happens, so there's nothing to do when the web view
closes. A visitor who leaves halfway continues at the same question next time.

### Closing the web view when the survey ends

The survey doesn't close the web view itself. To hear when a survey changes, for
example to close the web view when it's finished, implement `SkyraSurveyListener` and
pass it to the handler. It's called after the change is stored:

```swift
final class SurveyViewController: UIViewController, SkyraSurveyListener {
    func surveyDidChange(_ slug: String, to state: SkyraState.Status) {
        if state == .completed || state == .rejected {
            dismiss(animated: true)
        }
    }
}

// Where you set up the web view:
configuration.userContentController.add(
    skyra.messageHandler(listener: self),
    name: Skyra.messageHandlerName
)
```

The handler holds the listener weakly, so the view controller can be its own
listener.

## What the SDK remembers

For each survey, the SDK keeps the visitor's last step:

| State | Set when | Effect on the next `getSurveys` |
| --- | --- | --- |
| `Selected` | The survey was shown. | Still returned. |
| `Capture` | The visitor started answering. | Still returned, first. |
| `Completed` | The visitor finished. | Left out until the survey's retake time has passed. |
| `Rejected` | The visitor closed it unfinished. | Left out until the survey's retrigger time has passed. |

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
| `SkyraError.invalidConfiguration` | A setting is not usable. Traits: at most 49, names of letters, digits, `_` and `-`, values up to 256 characters. |
| `SkyraError.invalidTraits` | A trait passed to `getSurveys` breaks the same rules, or configured and passed traits together exceed 49. |
| `SkyraError.invalidState` | What was stored or passed in is not readable or has no valid visitor ID. |
| `SkyraError.storageFailure` | The state could not be read or written. |
| `SkyraError.requestTooLarge` | The request would exceed the service's 64 KB limit. Send fewer or shorter traits. |
| `SkyraError.decisionHTTPStatus(code)` | Skyra answered with this status. 404 means it doesn't know the organisation. |
| `SkyraError.invalidDecisionResponse` | Skyra's answer could not be understood. |

`getSurveys` can also throw `URLError`, for example on a timeout, and
`CancellationError` when its task is cancelled.

## Troubleshooting

**No survey comes back.**
- Check the survey: published, inline, set to **App** under **Where to show** (or the
  older setup), and the traits you pass match its audience rules, including the screen.
- **Show to how many visitors?** below 100%: this visitor wasn't picked. Use 100% while
  testing.
- Audience rules or the older `channel` rule aren't saved unless Audience targeting is on.
- `print(try skyra.state())`. A `Completed` or `Rejected` survey is left out until its
  retake or retrigger time has passed. Use `.ephemeral` persistence while testing to
  start empty on each launch.
- `decisionHTTPStatus(404)`: the organisation slug is wrong.
- `URLError` timeout: Skyra didn't answer within 1.5 seconds.

**A finished survey comes back straight away.** `app-surveys` isn't switched on.

**Progress is lost, or `skyra.state()` stays empty after answering.** `widget-store`
isn't switched on, or `skyra.messageHandler` isn't registered under
`Skyra.messageHandlerName`.
