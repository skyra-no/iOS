// The one Skyra instance an app sets up at startup and reaches from anywhere: views, view models,
// routers. Apps that keep their own instance never touch this.
import Foundation

public extension Skyra {
    /// Sets up `Skyra.shared`. Call it once where your app starts, such as your `App` struct's `init`
    /// or `application(_:didFinishLaunchingWithOptions:)`. It makes no request and returns at once.
    ///
    /// Calling it again replaces the shared instance, for example when the visitor changes the app's
    /// language. Nothing is lost: the visitor's state is kept in storage, not in the instance.
    static func configure(
        _ configuration: SkyraConfiguration,
        storage: SkyraStorage? = nil
    ) throws {
        SharedInstance.current = try Skyra(configuration: configuration, storage: storage)
    }

    /// The instance set up by `configure(_:storage:)`. Throws `SkyraError.notConfigured` until then.
    static var shared: Skyra {
        get throws {
            guard let skyra = SharedInstance.current else {
                throw SkyraError.notConfigured
            }

            return skyra
        }
    }
}

/// Holds the shared instance behind a lock, so any thread can read it while another configures.
enum SharedInstance {
    private static let lock = NSLock()
    private static let box = Box()

    private final class Box: @unchecked Sendable {
        var skyra: Skyra?
    }

    static var current: Skyra? {
        get { lock.withLock { box.skyra } }
        set { lock.withLock { box.skyra = newValue } }
    }
}
