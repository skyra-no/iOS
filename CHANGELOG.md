# Changelog

Until 1.0, a new minor version can change the API. A patch version does not.

## 0.3.0

- `Skyra.configure(_:storage:)` sets Skyra up once when the app starts, and
  `Skyra.shared` reaches it from any view, view model or router. Using `shared` before
  `configure` makes its calls throw `SkyraError.notConfigured`.
- `SkyraSurveyView(survey)` shows a survey from `getSurveys` where you place it, as part
  of the page. The SDK builds the page, so the app writes no HTML. The view is as tall
  as the survey, and hides itself when the visitor is done: at once after ×, and
  3 seconds after the thank-you card. Given `nil`, it shows nothing. `onDone:` tells
  you when it hides, for example to close a sheet: `.completed`, `.rejected`, or `nil`
  when the survey couldn't be shown. It has no padding or background of its own: lay it
  out with SwiftUI.
- `skyra.page(for:template:)` builds the same page for your own web view.
- `SkyraSurvey` is `Identifiable` by its slug.
- Each survey remembers the traits it was asked with. `widgetConfig(for:)` passes them
  to the widget and replaces `widgetConfig()`, which is removed.

## 0.2.0

- `Skyra.messageHandler` receives what the survey in a web view reports and stores
  it. Register it under `Skyra.messageHandlerName` instead of writing your own
  `WKScriptMessageHandler`.
- `SkyraSurveyListener`, passed with `skyra.messageHandler(listener:)`, is told when a
  survey changes state, for example to close the web view when it's finished.

## 0.1.0

First version. Requires Xcode 16.0 or later and iOS 15 or later.

- `Skyra.getSurveys(traits:)` asks the decision service which surveys to show.
- `Skyra.widgetConfig()` gives a web view the configuration and saved state for the Skyra widget.
- `Skyra.sync(_:)` merges the widget's state into the state stored on the device.
- `Skyra.state()` returns the stored state.
