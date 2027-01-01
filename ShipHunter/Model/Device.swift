/// What the app runs on. The iPhone has its own screens (Views/Phone) and a few defaults of its own; the iPad keeps everything it had (Sam, 2026-12-31).
enum Device {
    /// Set once, when the app starts, before anything reads it.
    nonisolated(unsafe) static var phone = false
    static var name: String { phone ? "iPhone" : "iPad" }
    static var system: String { phone ? "iOS" : "iPadOS" }
}
