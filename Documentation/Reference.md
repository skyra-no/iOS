# Reference

Details behind the [guide](Installation.md). You don't need them to integrate the SDK.

## Your own instance

`Skyra.shared` is one instance for the whole app. If you'd rather pass Skyra in
explicitly, for example through your own dependency container or in tests, create an
instance and keep it:

```swift
let skyra = try Skyra(configuration: .init(organization: "acme"))

let survey = try? await skyra.getSurveys(traits: ["screen": "product"]).first
SkyraSurveyView(survey, skyra: skyra)
```

Instances for the same organisation share the same stored state, so they always agree
on what the visitor has done.

`getSurveys` returns every survey Skyra allows right now, in Skyra's order. A survey the
visitor has started always comes first, so show the first one.

## Your own page

`SkyraSurveyView` builds the page for you. If you need your own, for example in a web
view you already have, start from the page `SkyraSurveyView` uses:

```swift
let html = """
    <!doctype html>
    <html lang="\(survey.language)">
      <head>
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
          html, body { margin: 0; background: transparent; }
          #skyra {
            display: flow-root;
            padding: 12px 16px;
            --skyra-app-chrome-position: static;
          }
          skyra-survey { display: block; }
        </style>
        <script>\(try skyra.widgetConfig(for: survey))</script>
        <script src="https://survey.skyra.no/skyra-survey.js"></script>
      </head>
      <body>
        <div id="skyra"><skyra-survey slug="\(survey.slug)"></skyra-survey></div>
      </body>
    </html>
    """

configuration.userContentController.add(
    skyra.messageHandler(listener: self),
    name: Skyra.messageHandlerName
)
webView.loadHTMLString(html, baseURL: URL(string: "https://app.acme.com")!)
```

- `<html lang>` shows the survey in the language Skyra chose, which can differ from
  your configured language.
- `widgetConfig(for:)` gives the survey your organisation, the traits it was asked with
  and the visitor's state, and has it report to the app.
- `--skyra-app-chrome-position: static` gives the close button (×) its own row above
  the heading.
- Use an `https` base URL. The host doesn't have to exist; nothing is loaded from it.
- Register one handler under `Skyra.messageHandlerName`. WebKit raises an exception,
  and the app crashes, when the same name is registered twice. Remove it with
  `removeScriptMessageHandler(forName:)` when you're done with the web view.

The handler stores everything the survey reports. Your `SkyraSurveyListener` is told
when a survey's state changes, on the main thread, after it's stored. Close or hide the
survey at once on `.rejected`, and about 3 seconds after `.completed`, so a thank-you
card can be read. Use `skyra.messageHandler` instead if you don't need to be told.

Unlike `SkyraSurveyView`, this page doesn't size the web view to the survey. Give the
web view a height, or show it full screen.

## Merge rules

`sync` is the only call that writes state.

- The visitor ID that was created first is kept. Visitor IDs are ULIDs, which include
  their creation time; one dated in the future throws `SkyraError.invalidState`.
- For each survey, the entry with the later `lastSync` (Unix milliseconds) wins. On
  equal times the state further along wins: `Selected`, `Capture`, `Rejected`,
  `Completed`.
- Entries for other organisations, entries more than 400 days old, entries dated more
  than five minutes ahead and malformed entries are ignored.
- Progress is kept only while a survey is `Capture`: at most 64 KB per survey and
  1 MB in total.
- At most 200 surveys are kept. Over a limit, the oldest goes first.

Syncing the same state twice changes nothing.

## JSON shape

`SkyraState(json:)`, `SkyraState(jsonObject:)` and `json()` use this shape. A survey
in progress also carries a `progress` object.

```json
{
  "visitorId": "01JD8ZQ6K3Y7M2N4P5R6S7T8V9",
  "surveys": {
    "acme/feedback": { "state": "Completed", "lastSync": 1794832273590, "sessionId": "01JD8ZR1M4XQ2B7C9D0E1F2G3H" }
  }
}
```

## Custom storage

Most apps don't need this. By default the SDK keeps its state in the app's standard
UserDefaults. Use your own storage if you want Skyra's data apart from the app's
settings, for example to clear it on logout without touching anything else, or to
keep it encrypted or in a file.

```swift
let skyra = try Skyra(
    configuration: .init(organization: "acme"),
    storage: SkyraUserDefaultsStorage(defaults: UserDefaults(suiteName: "com.acme.skyra")!)
)
```

Don't use a UserDefaults suite shared by the app and an extension, such as a widget:
if both write at the same time, one can overwrite the other's changes.

Your own `SkyraStorage` implements `update(key:_:)`. It must read, change and write
the value in one go, so nothing else writes in between, and throw if it fails.
