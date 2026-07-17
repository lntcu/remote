import ApplicationServices
import Carbon.HIToolbox
import Combine
import Foundation
import Network

@MainActor
final class HelperServer: ObservableObject {
    @Published private(set) var pairingCode = LockWire.makePairingCode()
    @Published private(set) var status = "Starting..."
    @Published private(set) var isRunning = false
    @Published private(set) var pairedDeviceNames: [String] = []
    @Published private(set) var hasAccessibilityPermission = AXIsProcessTrusted()

    private struct StoredPhone: Codable {
        var deviceName: String
        var secret: String
    }

    private let pairingsKey = "pairedPhones"
    private var listener: NWListener?
    private var pairings: [String: StoredPhone] = [:]
    private var usedNonces = Set<String>()
    private var sessions: [UUID: HelperSession] = [:]
    private let trackpadEventSource = CGEventSource(stateID: .hidSystemState)

    init() {
        loadPairings()
    }

    func start() {
        guard listener == nil else { return }

        do {
            let tcpOptions = NWProtocolTCP.Options()
            tcpOptions.noDelay = true
            let listener = try NWListener(using: NWParameters(tls: nil, tcp: tcpOptions))
            let computerName = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
            listener.service = NWListener.Service(name: "Mac Lock \(computerName)", type: LockWire.serviceType)

            listener.newConnectionHandler = { [weak self] connection in
                DispatchQueue.main.async {
                    self?.accept(connection)
                }
            }

            listener.stateUpdateHandler = { [weak self] state in
                DispatchQueue.main.async {
                    switch state {
                    case .ready:
                        self?.isRunning = true
                        self?.status = "Waiting for your phone. Pair with code \(self?.pairingCode ?? "")."
                    case .failed(let error):
                        self?.isRunning = false
                        self?.status = "Listener failed: \(error.localizedDescription)"
                        self?.listener?.cancel()
                        self?.listener = nil
                    case .cancelled:
                        self?.isRunning = false
                    default:
                        break
                    }
                }
            }

            self.listener = listener
            listener.start(queue: .main)
        } catch {
            status = "Could not start helper: \(error.localizedDescription)"
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        sessions.values.forEach { $0.cancel() }
        sessions.removeAll()
        isRunning = false
        status = "Stopped."
    }

    func refreshPairingCode() {
        pairingCode = LockWire.makePairingCode()
        status = isRunning ? "Waiting for your phone. Pair with code \(pairingCode)." : "Pairing code refreshed."
    }

    func refreshAccessibilityPermission() {
        hasAccessibilityPermission = AXIsProcessTrusted()
    }

    func requestAccessibilityPermission() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        hasAccessibilityPermission = AXIsProcessTrustedWithOptions(options)
        if !hasAccessibilityPermission {
            status = "Allow Mac Lock Helper in System Settings > Privacy & Security > Accessibility."
        }
    }

    private func accept(_ connection: NWConnection) {
        let sessionID = UUID()
        let session = HelperSession(connection: connection, handler: { [weak self] message, reply in
            Task { @MainActor in
                self?.handle(message, reply: reply)
            }
        }, onFinish: { [weak self] in
            DispatchQueue.main.async {
                self?.sessions.removeValue(forKey: sessionID)
            }
        })
        sessions[sessionID] = session
        session.start()
    }

    private func handle(_ message: LockWire.Message, reply: @escaping (LockWire.Message) -> Void) {
        switch message.type {
        case .pair:
            handlePair(message, reply: reply)
        case .unpair:
            handleUnpair(message, reply: reply)
        case .lock:
            handleLock(message, reply: reply)
        case .trackpadStart:
            handleTrackpadStart(message, reply: reply)
        case .trackpadEvent:
            handleTrackpadEvent(message, reply: reply)
        case .trackpadStop:
            handleTrackpadStop(message, reply: reply)
        default:
            reply(LockWire.Message(type: .error, deviceID: nil, deviceName: nil, code: nil, secret: nil, nonce: nil, signature: nil, ok: false, text: "Unsupported request."))
        }
    }

    private func handlePair(_ message: LockWire.Message, reply: @escaping (LockWire.Message) -> Void) {
        let deviceName = cleanDeviceName(message.deviceName)
        guard let deviceID = cleanDeviceID(message.deviceID) else {
            status = "Rejected pairing attempt from \(deviceName)."
            reply(LockWire.Message(type: .pairResponse, deviceID: nil, deviceName: nil, code: nil, secret: nil, nonce: nil, signature: nil, ok: false, text: "Missing phone identity."))
            return
        }

        guard message.code == pairingCode else {
            status = "Rejected pairing attempt from \(deviceName)."
            reply(LockWire.Message(type: .pairResponse, deviceID: nil, deviceName: nil, code: nil, secret: nil, nonce: nil, signature: nil, ok: false, text: "Incorrect pairing code."))
            return
        }

        let secret = LockWire.newSecret()
        pairings[deviceID] = StoredPhone(deviceName: deviceName, secret: secret)
        savePairings()
        refreshPairingCode()
        status = "Paired with \(deviceName)."
        reply(LockWire.Message(type: .pairResponse, deviceID: nil, deviceName: nil, code: nil, secret: secret, nonce: nil, signature: nil, ok: true, text: "Paired."))
    }

    private func handleUnpair(_ message: LockWire.Message, reply: @escaping (LockWire.Message) -> Void) {
        let deviceName = cleanDeviceName(message.deviceName)
        guard let deviceID = cleanDeviceID(message.deviceID), let storedPhone = pairings[deviceID] else {
            reply(LockWire.Message(type: .unpairResponse, deviceID: nil, deviceName: nil, code: nil, secret: nil, nonce: nil, signature: nil, ok: true, text: "Already unpaired."))
            return
        }
        guard let nonce = message.nonce,
              let signature = message.signature,
              !usedNonces.contains(nonce),
              signature == LockWire.signature(for: LockWire.unpairPayload(nonce: nonce), secret: storedPhone.secret) else {
            status = "Rejected unauthenticated unpair request from \(deviceName)."
            reply(LockWire.Message(type: .unpairResponse, deviceID: nil, deviceName: nil, code: nil, secret: nil, nonce: nil, signature: nil, ok: false, text: "Authentication failed.", authenticationRequired: true))
            return
        }

        usedNonces.insert(nonce)
        pairings.removeValue(forKey: deviceID)
        savePairings()
        status = "Unpaired from \(storedPhone.deviceName)."
        reply(LockWire.Message(type: .unpairResponse, deviceID: nil, deviceName: nil, code: nil, secret: nil, nonce: nil, signature: nil, ok: true, text: "Unpaired."))
    }

    private func handleLock(_ message: LockWire.Message, reply: @escaping (LockWire.Message) -> Void) {
        let deviceName = cleanDeviceName(message.deviceName)
        guard let deviceID = cleanDeviceID(message.deviceID), let storedPhone = pairings[deviceID] else {
            status = "Rejected lock command from unpaired device \(deviceName)."
            reply(LockWire.Message(type: .lockResponse, deviceID: nil, deviceName: nil, code: nil, secret: nil, nonce: nil, signature: nil, ok: false, text: "This phone is not paired.", authenticationRequired: true))
            return
        }

        guard let nonce = message.nonce, let signature = message.signature, !usedNonces.contains(nonce) else {
            status = "Rejected duplicate or invalid lock command from \(deviceName)."
            reply(LockWire.Message(type: .lockResponse, deviceID: nil, deviceName: nil, code: nil, secret: nil, nonce: nil, signature: nil, ok: false, text: "Invalid lock request."))
            return
        }

        let expectedSignature = LockWire.signature(for: LockWire.lockPayload(nonce: nonce), secret: storedPhone.secret)
        guard signature == expectedSignature else {
            status = "Rejected unauthenticated lock command from \(deviceName)."
            reply(LockWire.Message(type: .lockResponse, deviceID: nil, deviceName: nil, code: nil, secret: nil, nonce: nil, signature: nil, ok: false, text: "Authentication failed.", authenticationRequired: true))
            return
        }

        refreshAccessibilityPermission()
        guard hasAccessibilityPermission else {
            requestAccessibilityPermission()
            let text = "Allow Mac Lock Helper in System Settings > Privacy & Security > Accessibility, then try again."
            status = text
            reply(LockWire.Message(type: .lockResponse, deviceID: nil, deviceName: nil, code: nil, secret: nil, nonce: nil, signature: nil, ok: false, text: text))
            return
        }

        usedNonces.insert(nonce)
        trimUsedNoncesIfNeeded()
        status = "Lock command accepted from \(storedPhone.deviceName)."
        reply(LockWire.Message(type: .lockResponse, deviceID: nil, deviceName: nil, code: nil, secret: nil, nonce: nil, signature: nil, ok: true, text: "Locking Mac."))

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            self.lockMac()
        }
    }

    private func lockMac() {
        guard let source = CGEventSource(stateID: .hidSystemState),
              let keyDown = CGEvent(
                keyboardEventSource: source,
                virtualKey: CGKeyCode(kVK_ANSI_Q),
                keyDown: true
              ),
              let keyUp = CGEvent(
                keyboardEventSource: source,
                virtualKey: CGKeyCode(kVK_ANSI_Q),
                keyDown: false
              ) else {
            status = "Could not create the system lock shortcut."
            return
        }

        keyDown.flags = [.maskCommand, .maskControl]
        keyUp.flags = [.maskCommand, .maskControl]
        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }

    private func handleTrackpadStart(_ message: LockWire.Message, reply: @escaping (LockWire.Message) -> Void) {
        guard let nonce = message.nonce else {
            rejectTrackpad("Invalid trackpad request.", reply: reply)
            return
        }
        guard let phone = authenticateTrackpad(message, payload: LockWire.trackpadStartPayload(nonce: nonce), reply: reply) else {
            return
        }

        refreshAccessibilityPermission()
        guard hasAccessibilityPermission else {
            requestAccessibilityPermission()
            rejectTrackpad(
                "Allow Mac Lock Helper in System Settings > Privacy & Security > Accessibility, then try again.",
                reply: reply
            )
            return
        }

        status = "Trackpad connected from \(phone.deviceName)."
        reply(trackpadResponse(ok: true, text: "Trackpad connected."))
    }

    private func handleTrackpadEvent(_ message: LockWire.Message, reply: @escaping (LockWire.Message) -> Void) {
        guard let nonce = message.nonce,
              let action = message.trackpadAction else {
            rejectTrackpad("Invalid trackpad command.", reply: reply)
            return
        }

        let deltaX = min(max(message.deltaX ?? 0, -250), 250)
        let deltaY = min(max(message.deltaY ?? 0, -250), 250)
        let payload = LockWire.trackpadPayload(action: action, deltaX: deltaX, deltaY: deltaY, nonce: nonce)
        guard authenticateTrackpad(message, payload: payload, reply: reply) != nil else {
            return
        }

        guard hasAccessibilityPermission else {
            rejectTrackpad("Accessibility permission was removed from Mac Lock Helper.", reply: reply)
            return
        }

        guard postTrackpadEvent(action: action, deltaX: deltaX, deltaY: deltaY) else {
            rejectTrackpad("Could not create a pointer event.", reply: reply)
            return
        }
        reply(trackpadResponse(ok: true))
    }

    private func handleTrackpadStop(_ message: LockWire.Message, reply: @escaping (LockWire.Message) -> Void) {
        guard let nonce = message.nonce,
              let phone = authenticateTrackpad(message, payload: LockWire.trackpadStopPayload(nonce: nonce), reply: reply) else {
            return
        }
        status = "Trackpad disconnected from \(phone.deviceName)."
        reply(trackpadResponse(ok: true, text: "Trackpad disconnected."))
    }

    private func authenticateTrackpad(
        _ message: LockWire.Message,
        payload: String,
        reply: @escaping (LockWire.Message) -> Void
    ) -> StoredPhone? {
        guard let deviceID = cleanDeviceID(message.deviceID), let phone = pairings[deviceID] else {
            rejectTrackpad("This phone is not paired.", authenticationRequired: true, reply: reply)
            return nil
        }
        guard let nonce = message.nonce,
              let signature = message.signature,
              !usedNonces.contains(nonce),
              signature == LockWire.signature(for: payload, secret: phone.secret) else {
            rejectTrackpad("Trackpad authentication failed.", authenticationRequired: true, reply: reply)
            return nil
        }

        usedNonces.insert(nonce)
        trimUsedNoncesIfNeeded()
        return phone
    }

    private func postTrackpadEvent(action: LockWire.TrackpadAction, deltaX: Int, deltaY: Int) -> Bool {
        guard let source = trackpadEventSource,
              let location = CGEvent(source: nil)?.location else {
            return false
        }

        switch action {
        case .move:
            let destination = CGPoint(x: location.x + CGFloat(deltaX), y: location.y + CGFloat(deltaY))
            guard let event = CGEvent(
                mouseEventSource: source,
                mouseType: .mouseMoved,
                mouseCursorPosition: destination,
                mouseButton: .left
            ) else { return false }
            event.post(tap: .cghidEventTap)

        case .scroll:
            guard let event = CGEvent(
                scrollWheelEvent2Source: source,
                units: .pixel,
                wheelCount: 2,
                wheel1: Int32(clamping: deltaY),
                wheel2: Int32(clamping: deltaX),
                wheel3: 0
            ) else { return false }
            event.post(tap: .cghidEventTap)

        case .leftClick:
            guard postClick(source: source, location: location, button: .left) else { return false }

        case .rightClick:
            guard postClick(source: source, location: location, button: .right) else { return false }
        }
        return true
    }

    private func postClick(source: CGEventSource, location: CGPoint, button: CGMouseButton) -> Bool {
        let downType: CGEventType = button == .left ? .leftMouseDown : .rightMouseDown
        let upType: CGEventType = button == .left ? .leftMouseUp : .rightMouseUp
        guard let down = CGEvent(mouseEventSource: source, mouseType: downType, mouseCursorPosition: location, mouseButton: button),
              let up = CGEvent(mouseEventSource: source, mouseType: upType, mouseCursorPosition: location, mouseButton: button) else {
            return false
        }
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }

    private func rejectTrackpad(
        _ text: String,
        authenticationRequired: Bool = false,
        reply: @escaping (LockWire.Message) -> Void
    ) {
        status = text
        reply(trackpadResponse(ok: false, text: text, authenticationRequired: authenticationRequired))
    }

    private func trackpadResponse(
        ok: Bool,
        text: String? = nil,
        authenticationRequired: Bool = false
    ) -> LockWire.Message {
        LockWire.Message(
            type: .trackpadResponse,
            deviceID: nil,
            deviceName: nil,
            code: nil,
            secret: nil,
            nonce: nil,
            signature: nil,
            ok: ok,
            text: text,
            authenticationRequired: authenticationRequired
        )
    }

    private func cleanDeviceName(_ name: String?) -> String {
        let trimmed = (name ?? "Unknown iPhone").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Unknown iPhone" : trimmed
    }

    private func cleanDeviceID(_ id: String?) -> String? {
        let trimmed = (id ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func trimUsedNoncesIfNeeded() {
        if usedNonces.count > 500 {
            usedNonces.removeAll(keepingCapacity: true)
        }
    }

    private func loadPairings() {
        guard let data = UserDefaults.standard.data(forKey: pairingsKey),
              let decoded = try? JSONDecoder().decode([String: StoredPhone].self, from: data) else {
            return
        }
        pairings = decoded
        pairedDeviceNames = decoded.values.map(\.deviceName).sorted()
    }

    private func savePairings() {
        guard let data = try? JSONEncoder().encode(pairings) else { return }
        UserDefaults.standard.set(data, forKey: pairingsKey)
        pairedDeviceNames = pairings.values.map(\.deviceName).sorted()
    }
}

private final class HelperSession {
    private let connection: NWConnection
    private let handler: (LockWire.Message, @escaping (LockWire.Message) -> Void) -> Void
    private let onFinish: () -> Void
    private var buffer = Data()
    private var timeoutWorkItem: DispatchWorkItem?
    private var isFinished = false

    init(
        connection: NWConnection,
        handler: @escaping (LockWire.Message, @escaping (LockWire.Message) -> Void) -> Void,
        onFinish: @escaping () -> Void
    ) {
        self.connection = connection
        self.handler = handler
        self.onFinish = onFinish
    }

    func start() {
        resetInactivityTimeout()
        connection.start(queue: .main)
        receive()
    }

    func cancel() {
        finish()
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if error != nil {
                self.finish()
                return
            }
            if let data {
                self.buffer.append(data)
                self.resetInactivityTimeout()
                self.processBufferedMessages()
            }
            if isComplete {
                self.finish()
            } else {
                self.receive()
            }
        }
    }

    private func processBufferedMessages() {
        while let newlineIndex = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer.prefix(through: newlineIndex))
            buffer.removeSubrange(...newlineIndex)
            do {
                let message = try LockWire.decodeLine(line)
                handler(message) { [weak self] response in
                    self?.send(response)
                }
            } catch {
                send(LockWire.Message(type: .error, deviceID: nil, deviceName: nil, code: nil, secret: nil, nonce: nil, signature: nil, ok: false, text: "Malformed request."))
            }
        }
    }

    private func send(_ response: LockWire.Message) {
        do {
            let data = try LockWire.encodeLine(response)
            connection.send(content: data, completion: .contentProcessed { [weak self] error in
                if error != nil {
                    self?.finish()
                } else {
                    self?.resetInactivityTimeout()
                }
            })
        } catch {
            finish()
        }
    }

    private func resetInactivityTimeout() {
        timeoutWorkItem?.cancel()
        let timeoutWorkItem = DispatchWorkItem { [weak self] in
            self?.finish()
        }
        self.timeoutWorkItem = timeoutWorkItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 300, execute: timeoutWorkItem)
    }

    private func finish() {
        guard !isFinished else { return }
        isFinished = true
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        connection.cancel()
        onFinish()
    }
}
