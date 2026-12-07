# Skyra iOS SDK

Shows Skyra surveys in an iOS app. The SDK keeps the visitor's survey state on the
device, asks Skyra which survey to show, and shows it as part of your SwiftUI page.
Beta, iOS only.

## Requirements

- iOS 15+ and Xcode 16.0+. The package compiles in Swift 5 language mode; your app can
  use Swift 5 or Swift 6.
- No dependencies. The package bundles a privacy manifest. It adds about 110 KB to
  your app's download.
- App surveys switched on for your organisation by Skyra, and an app survey in the
  dashboard. See [what you need](Documentation/Installation.md#what-you-need).

## Install

Add `https://github.com/skyra-no/iOS` in Xcode with **Up to Next Minor Version** from
`0.3.0`, and add the **Skyra** product to your app target. Until 1.0, a minor version
can change the API and a patch version can't. Versions are published as git tags
only. See the [changelog](CHANGELOG.md) for what changed.

## Quick start

```swift
import Skyra
import SwiftUI

@main
struct MyApp: App {
    init() {
        try? Skyra.configure(SkyraConfiguration(organization: "acme", language: "nb"))
    }

    var body: some Scene {
        WindowGroup { HomeView() }
    }
}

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

The view shows nothing when there's no survey, is as tall as the survey when there is
one, and hides itself when the visitor is done. Who sees which survey, and how often,
is set in the Skyra dashboard.

## Documentation

- [Guide](Documentation/Installation.md): set up Skyra, ask for a survey and show it,
  using the package's defaults.
- [Advanced use](Documentation/Advanced.md): your own web view or storage.
- [DIY](Documentation/DIY.md): call the decision service and show the survey without
  this package.

## Privacy

The SDK stores a visitor ID, survey states, times and session IDs, and the widget's
progress for a survey in progress. It sends the visitor ID and survey states to Skyra
with each request. See [data and privacy](Documentation/Privacy.md).

## Support

Skyra maintains this SDK and doesn't take pull requests. Report bugs and questions in
[GitHub Issues](https://github.com/skyra-no/iOS/issues) or at support@skyra.no, with
`Skyra.version`, the Xcode and iOS versions, steps to reproduce and the error. Remove
personal data from logs.

## License

[MIT](LICENSE) · Copyright (c) 2026 Skyra.
