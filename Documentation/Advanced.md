# Advanced use

The [guide](Installation.md) uses the package's defaults: `SkyraSurveyView` shows the
survey, and the state is kept in UserDefaults. This page is for writing your own web
view or storage.

## Your own web view

To show a survey in a `WKWebView` you already have, or with HTML of your own, build the
page and register the handler yourself:

```swift
let html = try skyra.page(for: survey)

configuration.userContentController.add(
    skyra.messageHandler(listener: self),
    name: Skyra.messageHandlerName
)
webView.loadHTMLString(html, baseURL: URL(string: "https://app.acme.com")!)
```

- `page(for:)` builds the page `SkyraSurveyView` shows, from `Skyra.defaultTemplate`.
  For different HTML, pass `template:` with `{{lang}}`, `{{config}}` and `{{slug}}`. You
  then own that page, and changes to ours won't reach it.
- Use an `https` base URL. The host doesn't have to exist.
- Register one handler under `Skyra.messageHandlerName`; registering the name twice
  crashes the app. Remove it when you're done with the web view.
- Your `SkyraSurveyListener` is told each change after it's stored. Close the survey at
  once on `.rejected`, and about 3 seconds after `.completed`.
- The web view isn't sized to the survey. Give it a height.

## Your own storage

Most apps don't need this. By default the SDK keeps its state in the app's standard
UserDefaults. Use your own storage if you want Skyra's data apart from the app's
settings, for example to clear it on logout without touching anything else, or to
keep it encrypted or in a file.

```swift
try Skyra.configure(
    SkyraConfiguration(organization: "acme"),
    storage: SkyraUserDefaultsStorage(defaults: UserDefaults(suiteName: "com.acme.skyra")!)
)
```

Don't use a UserDefaults suite shared by the app and an extension, such as a widget:
if both write at the same time, one can overwrite the other's changes.

Your own `SkyraStorage` implements `update(key:_:)`. It must read, change and write
the value in one go, so nothing else writes in between, and throw if it fails.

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

## How the state is kept

### Merge rules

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

### JSON shape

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
