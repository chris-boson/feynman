import Foundation

/// Lets a client store new tokens until its sign-in ends, because one may arrive just after the owner signed out.
final class TokenKeeper: @unchecked Sendable {
    private let save: (String) -> Void
    private let lock = NSLock()
    private var isOpen = true

    init(_ save: @escaping (String) -> Void) { self.save = save }

    func keep(_ token: String) { lock.withLock { if isOpen { save(token) } } }
    func close() { lock.withLock { isOpen = false } }
}
