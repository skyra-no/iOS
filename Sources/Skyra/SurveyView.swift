// Shows one survey in a web view: the SDK builds the page, stores what the survey reports, follows
// the survey's height, and hides it when the visitor is done. The app decides where it shows.
#if canImport(WebKit)
import WebKit

extension Skyra {
    /// Loads `survey` into `webView`: registers the handlers (replacing any registered under the same
    /// names), then loads the page. Tests pass a page that does not load the widget from the network.
    @MainActor
    func load(
        _ survey: SkyraSurvey,
        into webView: WKWebView,
        page: String,
        completedDelay: TimeInterval,
        onHeight: @escaping (CGFloat) -> Void,
        onDone: @escaping () -> Void
    ) {
        let closer = SurveyCloser(slug: survey.slug, completedDelay: completedDelay, onDone: onDone)
        let controller = webView.configuration.userContentController
        controller.removeScriptMessageHandler(forName: Self.messageHandlerName)
        controller.removeScriptMessageHandler(forName: Self.heightHandlerName)
        controller.add(
            SkyraMessageHandler(skyra: self, owning: closer),
            name: Self.messageHandlerName
        )
        controller.add(HeightHandler(onHeight: onHeight), name: Self.heightHandlerName)
        controller.removeAllUserScripts()
        controller.addUserScript(WKUserScript(
            source: Self.heightScript,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        ))
        webView.loadHTMLString(page, baseURL: Self.pageURL)
    }

    /// The page's address. Nothing is loaded from it; the widget needs an `https` page.
    static var pageURL: URL {
        let host = Bundle.main.bundleIdentifier?.lowercased() ?? "app"
        return URL(string: "https://\(host)") ?? URL(string: "https://app")!
    }
}

/// Decides when one survey is done: at once after ×, and after a delay once finished, so a
/// thank-you card can be read.
@MainActor
final class SurveyCloser: SkyraSurveyListener {
    private let slug: String
    private let completedDelay: TimeInterval
    private let onDone: () -> Void
    private var finished = false

    init(slug: String, completedDelay: TimeInterval, onDone: @escaping () -> Void) {
        self.slug = slug
        self.completedDelay = completedDelay
        self.onDone = onDone
    }

    func surveyDidChange(_ slug: String, to state: SkyraState.Status) {
        guard slug == self.slug, !finished, state == .rejected || state == .completed else {
            return
        }

        finished = true
        if state == .rejected {
            onDone()
        } else {
            // Held weakly: when the web view loads another survey, this one is no longer reported.
            let delay = UInt64(completedDelay * 1_000_000_000)
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: delay)
                self?.onDone()
            }
        }
    }
}

/// Receives the survey's height from the page. Only the page itself may report it.
@MainActor
final class HeightHandler: NSObject, WKScriptMessageHandler {
    private let onHeight: (CGFloat) -> Void

    init(onHeight: @escaping (CGFloat) -> Void) {
        self.onHeight = onHeight
    }

    func userContentController(
        _ controller: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        guard
            message.frameInfo.isMainFrame, let height = message.body as? Double,
            height.isFinite, height >= 0
        else {
            return
        }

        onHeight(CGFloat(height.rounded(.up)))
    }
}
#endif

#if canImport(UIKit) && canImport(WebKit)
import SwiftUI

/// Shows a survey from `getSurveys(traits:)` where you place it, as part of the page:
///
///     SkyraSurveyView(survey)
///
/// It is as tall as the survey, stores what the visitor does as it happens, and hides itself when
/// the visitor is done: at once after ×, and 3 seconds after they finish, so a thank-you card can
/// be read. With no survey, or when Skyra isn't configured, it shows nothing and takes no space.
/// It uses `Skyra.shared` unless you pass your own instance.
///
/// To change how the page looks, pass your own `template`. Start from `defaultTemplate`: the
/// view fills in `{{lang}}`, `{{config}}` and `{{slug}}`, and still stores, sizes and hides.
public struct SkyraSurveyView: View {
    /// The page the view shows by default.
    public static let defaultTemplate = """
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
    """

    private let survey: SkyraSurvey?
    private let skyra: Skyra?
    private let template: String
    @State private var height: CGFloat = 0
    @State private var done: String?

    public init(
        _ survey: SkyraSurvey?,
        skyra: Skyra? = nil,
        template: String = SkyraSurveyView.defaultTemplate
    ) {
        self.survey = survey
        self.skyra = skyra
        self.template = template
    }

    public var body: some View {
        if let survey, done != survey.slug, let skyra = skyra ?? (try? Skyra.shared) {
            SurveyWebView(
                survey: survey,
                skyra: skyra,
                template: template,
                onHeight: { height = $0 },
                onDone: { done = survey.slug }
            )
            // At least 1 point, so the widget sees itself on screen before it has measured.
            .frame(height: max(height, 1))
        }
    }
}

private struct SurveyWebView: UIViewRepresentable {
    let survey: SkyraSurvey
    let skyra: Skyra
    let template: String
    let onHeight: (CGFloat) -> Void
    let onDone: () -> Void

    /// The survey the web view shows, so a new one is loaded only when it changes.
    final class Coordinator {
        var loaded: String?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> WKWebView {
        let webView = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        // The view is as tall as the survey, so the page scrolls with the app's own content.
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.isScrollEnabled = false
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        guard context.coordinator.loaded != survey.slug else {
            return
        }

        context.coordinator.loaded = survey.slug
        guard let page = try? skyra.surveyPage(for: survey, template: template) else {
            // Nothing to show. Hiding after this update keeps SwiftUI from changing state mid-update.
            let done = onDone
            Task { @MainActor in done() }
            return
        }

        skyra.load(
            survey,
            into: webView,
            page: page,
            completedDelay: 3,
            onHeight: onHeight,
            onDone: onDone
        )
    }
}
#endif
