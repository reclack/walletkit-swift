// iOS only: the SDK behind this is asked for on iOS alone, so that the
// kit keeps its platform floor and its tests on a Mac. Everything here
// exists to open another app on a phone, which a Mac has none of.
#if os(iOS)
import Foundation
import WalletConnectSign

/// The relay socket, on URLSession.
///
/// The Sign SDK ships no socket at all: it asks for a `WebSocketFactory` and
/// their examples answer with Starscream. URLSession has carried web sockets
/// since iOS 13, so the dependency buys nothing an app cannot already do, and
/// a transport library in a payments app is a transport library to keep
/// patched.
///
/// Their protocol is callback-shaped and predates Sendable, so this is a
/// class behind a lock rather than an actor: `isConnected` is read
/// synchronously by code we do not own.
public final class RelaySocketFactory: WebSocketFactory {
    public init() {}

    public func create(with url: URL) -> WebSocketConnecting {
        RelaySocket(url: url)
    }
}

final class RelaySocket: NSObject, WebSocketConnecting {
    init(url: URL) {
        self.request = URLRequest(url: url)
        super.init()
    }

    // MARK: - WebSocketConnecting

    var request: URLRequest

    var onConnect: (() -> Void)?
    var onDisconnect: ((Error?) -> Void)?
    var onText: ((String) -> Void)?

    var isConnected: Bool {
        lock.withLock { connected }
    }

    func connect() {
        lock.withLock {
            guard task == nil else { return }

            // Its own session, so a cancelled socket cannot cancel anything
            // else the app has in flight on `.shared`.
            let session = URLSession(
                configuration: .default, delegate: self, delegateQueue: nil
            )
            self.session = session
            let task = session.webSocketTask(with: request)
            self.task = task
            task.resume()
            listen(on: task)
        }
    }

    func disconnect() {
        let (task, session) = lock.withLock {
            defer {
                self.task = nil
                self.session = nil
                self.connected = false
            }
            return (self.task, self.session)
        }

        task?.cancel(with: .goingAway, reason: nil)
        // Without this the session holds this object through its delegate and
        // neither is ever released.
        session?.finishTasksAndInvalidate()
    }

    func write(string: String, completion: (() -> Void)?) {
        guard let task = lock.withLock({ self.task }) else {
            completion?()
            return
        }
        task.send(.string(string)) { _ in completion?() }
    }

    // MARK: - Private

    private let lock = NSLock()
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var connected = false

    /// Reads one frame and asks for the next.
    ///
    /// Recursive rather than a loop because URLSession hands over one frame
    /// per call, and a receive that fails is the socket closing: stopping is
    /// correct, and `onDisconnect` has already been sent by the delegate.
    private func listen(on task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let message):
                switch message {
                case .string(let text):
                    self.onText?(text)
                case .data(let data):
                    // The relay speaks JSON text. Binary is not theirs, but
                    // decoding it is cheaper than dropping a frame that was.
                    if let text = String(data: data, encoding: .utf8) {
                        self.onText?(text)
                    }
                @unknown default:
                    break
                }
                self.listen(on: task)
            case .failure:
                break
            }
        }
    }
}

extension RelaySocket: URLSessionWebSocketDelegate {
    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didOpenWithProtocol protocol: String?
    ) {
        lock.withLock { connected = true }
        onConnect?()
    }

    func urlSession(
        _ session: URLSession,
        webSocketTask: URLSessionWebSocketTask,
        didCloseWith closeCode: URLSessionWebSocketTask.CloseCode,
        reason: Data?
    ) {
        lock.withLock { connected = false }
        onDisconnect?(nil)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        // Reconnection is theirs to decide: their handler watches this and
        // backs off. Reconnecting here would race it.
        let wasConnected = lock.withLock {
            defer { connected = false }
            return connected
        }
        if wasConnected || error != nil { onDisconnect?(error) }
    }
}
#endif
