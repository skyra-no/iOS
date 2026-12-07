// The shared instance, surveys that remember their moment, and the survey view's page and closing.
import Foundation
import XCTest
@testable import Skyra

final class SharedInstanceTests: XCTestCase {
    override func tearDown() {
        SharedInstance.current = nil
        super.tearDown()
    }

    func testSharedThrowsNotConfiguredUntilConfigured() async throws {
        SharedInstance.current = nil
        do {
            _ = try await Skyra.shared.getSurveys()
            XCTFail("Expected notConfigured")
        } catch {
            XCTAssertEqual(error as? SkyraError, .notConfigured)
        }
        XCTAssertThrowsError(try Skyra.shared.state()) {
            XCTAssertEqual($0 as? SkyraError, .notConfigured)
        }
        XCTAssertThrowsError(try Skyra.shared.page(for: Fixture.feedback)) {
            XCTAssertEqual($0 as? SkyraError, .notConfigured)
        }

        try Skyra.configure(.init(organization: "org", persistence: .ephemeral))

        XCTAssertEqual(Skyra.shared.configuration.organization, "org")
        XCTAssertNoThrow(try Skyra.shared.state())
    }

    func testConfiguringAgainReplacesTheInstanceAndKeepsTheState() throws {
        let storage = SkyraMemoryStorage()
        try Skyra.configure(.init(organization: "org", language: "nb"), storage: storage)
        let first = Skyra.shared
        let visitor = try first.state().visitorId

        try Skyra.configure(.init(organization: "org", language: "en"), storage: storage)

        XCTAssertFalse(Skyra.shared === first)
        XCTAssertEqual(Skyra.shared.configuration.language, "en")
        XCTAssertEqual(try Skyra.shared.state().visitorId, visitor)
    }

    func testAnUnusableConfigurationKeepsTheCurrentInstance() throws {
        try Skyra.configure(.init(organization: "org", persistence: .ephemeral))
        let configured = Skyra.shared

        XCTAssertThrowsError(try Skyra.configure(.init(organization: "not a slug"))) {
            XCTAssertEqual($0 as? SkyraError, .invalidConfiguration)
        }
        XCTAssertTrue(Skyra.shared === configured)
    }
}

final class SurveyMomentTests: XCTestCase {
    func testASurveyIsIdentifiedByItsSlugAndEqualRegardlessOfItsMoment() {
        let asked = Fixture.feedback.asked(with: ["screen": "checkout"])

        XCTAssertEqual(asked.id, "org/feedback")
        XCTAssertEqual(asked, Fixture.feedback)
        XCTAssertEqual(Set([asked, Fixture.feedback]).count, 1)
    }

    func testEachAnswerIsNewEvenForTheSameSurvey() async throws {
        let sdk = try Fixture.sdk(service: StubDecisionService(answer: [Fixture.feedback]))

        let first = try await sdk.getSurveys()[0]
        let second = try await sdk.getSurveys()[0]

        XCTAssertEqual(first, second, "Same survey")
        XCTAssertNotEqual(first.answer, second.answer, "So a view shows it again after it was done")
    }

    func testEachSurveyTellsTheWidgetTheTraitsItWasAskedWith() async throws {
        let sdk = try Fixture.sdk(
            service: StubDecisionService(answer: [Fixture.feedback]),
            configuration: .init(
                organization: "org",
                traits: ["plan": "premium"],
                persistence: .ephemeral
            )
        )

        let checkout = try await sdk.getSurveys(traits: ["screen": "checkout"])[0]
        _ = try await sdk.getSurveys(traits: ["screen": "profile"])

        XCTAssertTrue(try sdk.widgetConfig(for: checkout).contains(
            #""traits":{"channel":"app","plan":"premium","screen":"checkout"}"#
        ))
        XCTAssertTrue(try sdk.widgetConfig(for: Fixture.feedback).contains(
            #""traits":{"channel":"app","plan":"premium"}"#
        ), "A survey the app made itself carries the configured traits only")
    }

    func testATemplateGetsTheSurveysLanguageSlugAndConfig() throws {
        let sdk = try Fixture.sdk()
        let page = try sdk.page(
            for: SkyraSurvey(slug: "org/feedback", language: "nb"),
            template: #"<html lang="{{lang}}"><script>{{config}}</script><b slug="{{slug}}">"#
        )

        XCTAssertTrue(page.hasPrefix(#"<html lang="nb"><script>(() => {"#))
        XCTAssertTrue(page.contains("window.SKYRA_CONFIG"))
        XCTAssertTrue(page.hasSuffix(#"</script><b slug="org/feedback">"#))
    }

    func testTheDefaultPageAddsTheAppsCSSAfterItsOwnStyle() throws {
        let sdk = try Fixture.sdk()
        let page = try sdk.page(
            for: SkyraSurvey(slug: "org/feedback", language: "nb"),
            css: "body { padding: 24px; } </style><script>"
        )

        let own = try XCTUnwrap(page.range(of: "padding: 12px 16px"))
        let app = try XCTUnwrap(page.range(of: "body { padding: 24px; }"))
        XCTAssertLessThan(own.lowerBound, app.lowerBound)
        XCTAssertFalse(page.contains("</style><script>"), "CSS can't end the style element")
        XCTAssertTrue(page.contains(#"<skyra-survey slug="org/feedback">"#))
        XCTAssertFalse(page.contains("{{"))
    }

    func testThePageEscapesTheSlugAndNeverReadsTheConfigAsAPlaceholder() throws {
        let sdk = try Fixture.sdk()
        try sdk.sync(SkyraState(widget: [
            "state": ["_id": Fixture.olderVisitor],
            "progress": ["org/feedback": ["note": "{{slug}}", "lastSync": Fixture.now]],
        ] as [String: Any]))

        let page = try sdk.page(
            for: SkyraSurvey(slug: #"org/a"><script>"#, language: "nb"),
            template: #"{{config}}|{{slug}}"#
        )

        XCTAssertTrue(page.hasSuffix(#"|org/a&quot;&gt;&lt;script&gt;"#))
        XCTAssertTrue(page.contains("{{slug}}"), "Stored text stays as it was")
    }
}

#if canImport(WebKit)
import WebKit

/// A survey loaded into a web view: what the page posts is stored, its height is reported, and it
/// is done at the right time.
@MainActor
final class SurveyLoadTests: XCTestCase {
    private func post(_ slug: String, _ state: String) -> String {
        """
        <script>window.webkit.messageHandlers.skyra.postMessage({"state":{"_id":"\(Fixture.olderVisitor)",
        "\(slug)":{"state":"\(state)","lastSync":\(Fixture.now)}},"progress":{}})</script>
        """
    }

    private func load(
        _ page: String,
        sdk: Skyra,
        into existing: WKWebView? = nil,
        delay: TimeInterval = 0.3,
        events: @escaping (String) -> Void
    ) -> WKWebView {
        let webView = existing ?? WKWebView()
        sdk.load(
            Fixture.feedback,
            into: webView,
            page: page,
            completedDelay: delay,
            onHeight: { events("height \(Int($0))") },
            onDone: { events("done \($0.rawValue)") }
        )
        return webView
    }

    private func run(until condition: () throws -> Bool) {
        let deadline = Date().addingTimeInterval(10)
        while (try? condition()) != true, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }

    private func run(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    func testClosingWithTheCloseButtonIsDoneAtOnce() throws {
        let sdk = try Fixture.sdk()
        var events: [String] = []
        let webView = load(post("org/feedback", "Rejected"), sdk: sdk) { events.append($0) }

        run { events == ["done Rejected"] }

        XCTAssertEqual(events, ["done Rejected"])
        XCTAssertEqual(try sdk.state().surveys["org/feedback"]?.state, .rejected)
        _ = webView
    }

    func testFinishingIsDoneAfterTheDelaySoTheThankYouCardCanBeRead() throws {
        let sdk = try Fixture.sdk()
        var events: [String] = []
        let webView = load(post("org/feedback", "Completed"), sdk: sdk, delay: 1) {
            events.append($0)
        }

        run { try sdk.state().surveys["org/feedback"] != nil }
        run(0.5)
        XCTAssertEqual(events, [], "Stored at once, still showing")

        run(1)
        XCTAssertEqual(events, ["done Completed"])
        _ = webView
    }

    func testStartingOrAnotherSurveyIsNotDone() throws {
        let sdk = try Fixture.sdk()
        var events: [String] = []
        let page = post("org/feedback", "Capture") + post("org/other", "Rejected")
        let webView = load(page, sdk: sdk) { events.append($0) }

        run { try sdk.state().surveys["org/other"] != nil }
        run(0.5)

        XCTAssertEqual(events, [])
        XCTAssertEqual(try sdk.state().surveys["org/feedback"]?.state, .capture)
        _ = webView
    }

    func testTheSameStateTwiceIsDoneOnce() throws {
        let sdk = try Fixture.sdk()
        var events: [String] = []
        let page = post("org/feedback", "Rejected") + post("org/feedback", "Rejected")
        let webView = load(page, sdk: sdk) { events.append($0) }

        run { events == ["done Rejected"] }
        run(0.5)

        XCTAssertEqual(events, ["done Rejected"])
        _ = webView
    }

    func testLoadingAgainIntoTheSameWebViewReplacesTheHandlers() throws {
        let sdk = try Fixture.sdk()
        var first: [String] = []
        var second: [String] = []
        let webView = load("<p>waiting</p>", sdk: sdk) { first.append($0) }

        _ = load(post("org/feedback", "Rejected"), sdk: sdk, into: webView) { second.append($0) }
        run { second == ["done Rejected"] }

        XCTAssertEqual(first, [])
        XCTAssertEqual(second, ["done Rejected"])
    }

    func testTheHeightFollowsTheSurveyAndIsZeroUntilItShows() throws {
        let sdk = try Fixture.sdk()
        var heights: [String] = []
        let page = """
        <style>body { margin: 0 } #skyra { display: flow-root; padding: 12px 16px }
        skyra-survey { display: block }</style>
        <div id="skyra"><skyra-survey></skyra-survey></div>
        <script>
          const survey = document.querySelector("skyra-survey")
          setTimeout(() => { survey.style.height = "200px" }, 300)
          setTimeout(() => { survey.style.height = "120px" }, 600)
        </script>
        """
        let webView = load(page, sdk: sdk) { heights.append($0) }

        run { heights.last == "height 144" }

        XCTAssertEqual(
            heights,
            ["height 0", "height 224", "height 144"],
            "Survey plus 12 points above and below"
        )
        _ = webView
    }
}
#endif
