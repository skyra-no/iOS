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
        onDone: @escaping (SkyraState.Status) -> Void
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
    private let onDone: (SkyraState.Status) -> Void
    private var finished = false

    init(
        slug: String,
        completedDelay: TimeInterval,
        onDone: @escaping (SkyraState.Status) -> Void
    ) {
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
            onDone(state)
        } else {
            // Held weakly: when the web view loads another survey, this one is no longer reported.
            let delay = UInt64(completedDelay * 1_000_000_000)
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: delay)
                self?.onDone(state)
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
/// `onDone` is told when the view hides itself: `.completed` or `.rejected`, or `nil` when the
/// survey couldn't be shown, for example offline. Use it to close a sheet the survey is in, or
/// for your own analytics:
///
///     .sheet(item: $survey) { survey in
///         SkyraSurveyView(survey, onDone: { _ in self.survey = nil })
///     }
///
/// To change how it looks, pass `css`. It's added after the page's own style, so yours wins:
///
///     SkyraSurveyView(survey, css: "body { padding: 24px; }")
public struct SkyraSurveyView: View {
    private let survey: SkyraSurvey?
    private let skyra: Skyra?
    private let css: String
    private let onDone: ((SkyraState.Status?) -> Void)?
    @State private var height: CGFloat = 0
    /// The answer whose survey is done. A new answer for the same survey shows it again.
    @State private var done: UUID?

    /// How long a survey may take to appear before the view gives up, for example offline.
    private static let loadTimeout: UInt64 = 10_000_000_000

    public init(
        _ survey: SkyraSurvey?,
        skyra: Skyra? = nil,
        css: String = "",
        onDone: ((SkyraState.Status?) -> Void)? = nil
    ) {
        self.survey = survey
        self.skyra = skyra
        self.css = css
        self.onDone = onDone
    }

    public var body: some View {
        if let survey, done != survey.answer {
            SurveyWebView(
                survey: survey,
                skyra: skyra ?? Skyra.shared,
                css: css,
                onHeight: { height = $0 },
                onDone: { finish(survey, $0) }
            )
            // As tall as the survey where there's room, such as in a ScrollView. Where there isn't,
            // such as in a sheet, it takes the room it gets and scrolls itself. At least 1 point, so
            // the widget sees itself on screen before it has measured.
            .frame(minHeight: 1, idealHeight: max(height, 1), maxHeight: max(height, 1))
            .task(id: survey.answer) {
                // A survey that never appears, for example offline, would otherwise stay forever.
                try? await Task.sleep(nanoseconds: Self.loadTimeout)
                if !Task.isCancelled, height == 0 {
                    finish(survey, nil)
                }
            }
        }
    }

    private func finish(_ survey: SkyraSurvey, _ state: SkyraState.Status?) {
        guard done != survey.answer else {
            return
        }

        done = survey.answer
        height = 0
        onDone?(state)
    }
}

/// Scrolls only when it's shorter than the survey, so in a page the page scrolls instead.
private final class SurveyWebKitView: WKWebView {
    /// The survey's height as the page measured it. The scroll view's own content size lags behind.
    var surveyHeight: CGFloat = 0 {
        didSet { updateScrolling() }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        updateScrolling()
    }

    func updateScrolling() {
        scrollView.isScrollEnabled = surveyHeight > bounds.height + 1
    }
}

private struct SurveyWebView: UIViewRepresentable {
    let survey: SkyraSurvey
    let skyra: Skyra
    let css: String
    let onHeight: (CGFloat) -> Void
    /// The visitor's last state, or nil when there was nothing to show.
    let onDone: (SkyraState.Status?) -> Void

    /// The survey the web view shows, so a new one is loaded only when it changes.
    final class Coordinator {
        var loaded: String?
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> WKWebView {
        let webView = SurveyWebKitView(frame: .zero, configuration: WKWebViewConfiguration())
        webView.isOpaque = false
        webView.backgroundColor = .clear
        webView.scrollView.backgroundColor = .clear
        webView.scrollView.bounces = false
        webView.updateScrolling()
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        guard context.coordinator.loaded != survey.slug else {
            return
        }

        context.coordinator.loaded = survey.slug
        guard let page = try? skyra.page(for: survey, css: css) else {
            // Nothing to show. Hiding after this update keeps SwiftUI from changing state mid-update.
            let done = onDone
            Task { @MainActor in done(nil) }
            return
        }

        skyra.load(
            survey,
            into: webView,
            page: page,
            completedDelay: 3,
            onHeight: { [weak webView] in
                (webView as? SurveyWebKitView)?.surveyHeight = $0
                onHeight($0)
            },
            onDone: { onDone($0) }
        )
    }
}
#endif
