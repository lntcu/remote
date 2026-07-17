import Combine
import Foundation
import Network
import UIKit

@MainActor
final class PhoneController: ObservableObject {
    struct DiscoveredMac: Identifiable, Hashable {
        var id: String { serviceName }
        let serviceName: String
        let name: String
        let endpointSummary: String
        let endpoint: NWEndpoint
    }

    @Published private(set) var discoveredMacs: [DiscoveredMac] = []
    @Published var selectedMac: DiscoveredMac?
    @Published private(set) var status = "Open the Mac helper, then keep both devices on the same Wi-Fi network."
    @Published private(set) var isBrowsing = false
    @Published private(set) var isBusy = false
    @Published private(set) var isTrackpadConnecting = false
    @Published private(set) var isTrackpadConnected = false
    @Published private(set) var trackpadStatus = "Connect to a paired Mac to begin."
    @Published private(set) var reauthenticationMacID: String?

    private var browser: NWBrowser?
    private var activeClient: OneShotClient?
    private var backgroundClients: [UUID: OneShotClient] = [:]
    private var trackpadClient: TrackpadClient?
    private var pendingTrackpadEvents: [PendingTrackpadEvent] = []
    private var isTrackpadEventInFlight = false
    private var pairedMacs: [String: LockWire.PairedMac] = [:]
    private let pairedMacsKey = "pairedMacs"
    private let deviceIDKey = "phoneDeviceID"
    private let deviceID: String

    private struct PendingTrackpadEvent {
        let action: LockWire.TrackpadAction
        var deltaX: Int
        var deltaY: Int
    }

    init() {
        deviceID = Self.loadOrCreateDeviceID(key: deviceIDKey)
        loadPairings()
    }

    func startBrowsing() {
        guard browser == nil else { return }

        let browser = NWBrowser(for: .bonjour(type: LockWire.serviceType, domain: nil), using: .tcp)
        self.browser = browser
        isBrowsing = true
        status = "Searching for Mac helpers..."

        browser.browseResultsChangedHandler = { [weak self] results, _ in
            DispatchQueue.main.async {
                self?.update(results: results)
            }
        }

        browser.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                switch state {
                case .ready:
                    self?.isBrowsing = true
                case .failed(let error):
                    self?.status = "Discovery failed: \(error.localizedDescription)"
                    self?.isBrowsing = false
                case .cancelled:
                    self?.isBrowsing = false
                default:
                    break
                }
            }
        }

        browser.start(queue: .main)
    }

    func restartBrowsing() {
        browser?.cancel()
        browser = nil
        discoveredMacs = []
        selectedMac = nil
        startBrowsing()
    }

    func select(_ mac: DiscoveredMac) {
        selectedMac = mac
        status = isPaired(mac) ? "Ready to lock \(mac.name)." : "Enter the pairing code shown by \(mac.name)."
    }

    func isPaired(_ mac: DiscoveredMac) -> Bool {
        pairedMacs[mac.serviceName] != nil
    }

    func isReauthenticationRequired(_ mac: DiscoveredMac) -> Bool {
        reauthenticationMacID == mac.serviceName
    }

    func unpair(_ mac: DiscoveredMac) {
        guard let pairedMac = pairedMacs.removeValue(forKey: mac.serviceName) else { return }
        savePairings()
        if reauthenticationMacID == mac.serviceName {
            reauthenticationMacID = nil
        }
        status = "Unpaired from \(mac.name). Enter its pairing code to connect again."

        let nonce = UUID().uuidString
        let request = LockWire.Message(
            type: .unpair,
            deviceID: deviceID,
            deviceName: UIDevice.current.name,
            code: nil,
            secret: nil,
            nonce: nonce,
            signature: LockWire.signature(for: LockWire.unpairPayload(nonce: nonce), secret: pairedMac.secret),
            ok: nil,
            text: nil
        )
        let requestID = UUID()
        let client = OneShotClient(endpoint: mac.endpoint)
        backgroundClients[requestID] = client
        client.send(request) { [weak self] _ in
            self?.backgroundClients.removeValue(forKey: requestID)
        }
    }

    func pairSelectedMac(code: String) async {
        guard let mac = selectedMac else { return }
        let normalizedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalizedCode.count == 6, normalizedCode.allSatisfy(\.isNumber) else {
            status = "Enter the six-digit pairing code shown on the Mac."
            return
        }

        isBusy = true
        status = "Pairing with \(mac.name)..."
        defer { isBusy = false }

        do {
            let request = LockWire.Message(
                type: .pair,
                deviceID: deviceID,
                deviceName: UIDevice.current.name,
                code: normalizedCode,
                secret: nil,
                nonce: nil,
                signature: nil,
                ok: nil,
                text: nil
            )
            let response = try await send(request, to: mac.endpoint)
            guard response.ok == true, let secret = response.secret else {
                status = response.text ?? "Pairing was rejected."
                return
            }

            pairedMacs[mac.serviceName] = LockWire.PairedMac(
                id: mac.serviceName,
                serviceName: mac.serviceName,
                displayName: mac.name,
                secret: secret,
                pairedAt: Date()
            )
            savePairings()
            if reauthenticationMacID == mac.serviceName {
                reauthenticationMacID = nil
            }
            status = "Paired with \(mac.name)."
        } catch {
            status = "Pairing failed: \(error.localizedDescription)"
        }
    }

    func lockSelectedMac() async {
        guard let mac = selectedMac else { return }
        guard let pairedMac = pairedMacs[mac.serviceName] else {
            status = "Pair with \(mac.name) before locking it."
            return
        }

        isBusy = true
        status = "Sending lock command..."
        defer { isBusy = false }

        let nonce = UUID().uuidString
        let payload = LockWire.lockPayload(nonce: nonce)
        let signature = LockWire.signature(for: payload, secret: pairedMac.secret)
        let request = LockWire.Message(
            type: .lock,
            deviceID: deviceID,
            deviceName: UIDevice.current.name,
            code: nil,
            secret: nil,
            nonce: nonce,
            signature: signature,
            ok: nil,
            text: nil
        )

        do {
            let response = try await send(request, to: mac.endpoint)
            if handleAuthenticationFailure(response, for: mac) {
                return
            }
            status = response.text ?? (response.ok == true ? "Lock command sent." : "Lock command rejected.")
        } catch {
            status = "Lock failed: \(error.localizedDescription)"
        }
    }

    func startTrackpad() async {
        guard !isTrackpadConnected, !isTrackpadConnecting else { return }
        guard let mac = selectedMac else {
            trackpadStatus = "Select a Mac first."
            return
        }
        guard let pairedMac = pairedMacs[mac.serviceName] else {
            trackpadStatus = "Pair with \(mac.name) first."
            return
        }

        isTrackpadConnecting = true
        trackpadStatus = "Connecting to \(mac.name)..."
        resetTrackpadEventQueue()

        let client = TrackpadClient(endpoint: mac.endpoint)
        trackpadClient = client

        do {
            try await connectTrackpadClient(client)
            guard trackpadClient === client else { return }

            let nonce = UUID().uuidString
            let request = LockWire.Message(
                type: .trackpadStart,
                deviceID: deviceID,
                deviceName: UIDevice.current.name,
                code: nil,
                secret: nil,
                nonce: nonce,
                signature: LockWire.signature(for: LockWire.trackpadStartPayload(nonce: nonce), secret: pairedMac.secret),
                ok: nil,
                text: nil
            )
            let response = try await sendTrackpadRequest(request, using: client)
            if handleAuthenticationFailure(response, for: mac) {
                throw TrackpadError.authenticationRequired
            }
            guard response.ok == true else {
                throw TrackpadError.rejected(response.text ?? "The Mac rejected trackpad control.")
            }

            isTrackpadConnected = true
            trackpadStatus = "Connected to \(mac.name)."
        } catch {
            if trackpadClient === client {
                trackpadClient = nil
            }
            client.cancel()
            isTrackpadConnected = false
            trackpadStatus = "Trackpad unavailable: \(error.localizedDescription)"
        }

        isTrackpadConnecting = false
    }

    func stopTrackpad() {
        resetTrackpadEventQueue()

        guard let client = trackpadClient else {
            isTrackpadConnecting = false
            isTrackpadConnected = false
            return
        }

        trackpadClient = nil
        isTrackpadConnecting = false
        isTrackpadConnected = false
        trackpadStatus = "Trackpad disconnected."

        guard let mac = selectedMac, let pairedMac = pairedMacs[mac.serviceName] else {
            client.cancel()
            return
        }

        let nonce = UUID().uuidString
        let request = LockWire.Message(
            type: .trackpadStop,
            deviceID: deviceID,
            deviceName: UIDevice.current.name,
            code: nil,
            secret: nil,
            nonce: nonce,
            signature: LockWire.signature(for: LockWire.trackpadStopPayload(nonce: nonce), secret: pairedMac.secret),
            ok: nil,
            text: nil
        )
        client.send(request) { _ in
            client.cancel()
        }
    }

    func sendTrackpadEvent(_ action: LockWire.TrackpadAction, deltaX: Int = 0, deltaY: Int = 0) {
        guard isTrackpadConnected else { return }

        if action == .move || action == .scroll,
           let lastIndex = pendingTrackpadEvents.indices.last,
           pendingTrackpadEvents[lastIndex].action == action {
            pendingTrackpadEvents[lastIndex].deltaX += deltaX
            pendingTrackpadEvents[lastIndex].deltaY += deltaY
        } else {
            pendingTrackpadEvents.append(
                PendingTrackpadEvent(action: action, deltaX: deltaX, deltaY: deltaY)
            )
        }

        sendNextTrackpadEventIfNeeded()
    }

    private func sendNextTrackpadEventIfNeeded() {
        guard !isTrackpadEventInFlight,
              !pendingTrackpadEvents.isEmpty,
              isTrackpadConnected,
              let client = trackpadClient,
              let mac = selectedMac,
              let pairedMac = pairedMacs[mac.serviceName] else {
            return
        }

        var event = pendingTrackpadEvents.removeFirst()
        let deltaX = min(max(event.deltaX, -250), 250)
        let deltaY = min(max(event.deltaY, -250), 250)
        event.deltaX -= deltaX
        event.deltaY -= deltaY
        if event.deltaX != 0 || event.deltaY != 0 {
            pendingTrackpadEvents.insert(event, at: 0)
        }

        let nonce = UUID().uuidString
        let payload = LockWire.trackpadPayload(action: event.action, deltaX: deltaX, deltaY: deltaY, nonce: nonce)
        let request = LockWire.Message(
            type: .trackpadEvent,
            deviceID: deviceID,
            deviceName: UIDevice.current.name,
            code: nil,
            secret: nil,
            nonce: nonce,
            signature: LockWire.signature(for: payload, secret: pairedMac.secret),
            ok: nil,
            text: nil,
            trackpadAction: event.action,
            deltaX: deltaX,
            deltaY: deltaY
        )

        isTrackpadEventInFlight = true
        client.send(request) { [weak self, weak client] result in
            guard let self, self.trackpadClient === client else { return }
            self.isTrackpadEventInFlight = false

            switch result {
            case .success(let response) where response.ok == true:
                self.sendNextTrackpadEventIfNeeded()
            case .success(let response):
                if self.handleAuthenticationFailure(response, for: mac) {
                    self.pendingTrackpadEvents.removeAll()
                    self.trackpadClient = nil
                    client?.cancel()
                } else {
                    self.trackpadStatus = response.text ?? "The Mac rejected a trackpad command."
                    self.sendNextTrackpadEventIfNeeded()
                }
            case .failure(let error):
                self.pendingTrackpadEvents.removeAll()
                self.trackpadStatus = "Trackpad disconnected: \(error.localizedDescription)"
                self.trackpadClient = nil
                self.isTrackpadConnected = false
            }
        }
    }

    private func resetTrackpadEventQueue() {
        pendingTrackpadEvents.removeAll(keepingCapacity: true)
        isTrackpadEventInFlight = false
    }

    private func update(results: Set<NWBrowser.Result>) {
        let macs = results.compactMap { result -> DiscoveredMac? in
            guard case let .service(name, type, domain, interface) = result.endpoint else {
                return nil
            }

            let endpointSummary = "\(type).\(domain)" + (interface.map { " on \($0.debugDescription)" } ?? "")
            return DiscoveredMac(serviceName: name, name: name, endpointSummary: endpointSummary, endpoint: result.endpoint)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        discoveredMacs = macs

        if let selectedMac, !macs.contains(where: { $0.id == selectedMac.id }) {
            self.selectedMac = nil
        }

        if macs.isEmpty {
            status = "No Mac helpers found yet."
        } else if selectedMac == nil {
            status = "Select a Mac helper."
        }
    }

    private func send(_ message: LockWire.Message, to endpoint: NWEndpoint) async throws -> LockWire.Message {
        try await withCheckedThrowingContinuation { continuation in
            let client = OneShotClient(endpoint: endpoint)
            activeClient = client
            client.send(message) { [weak self, weak client] result in
                if self?.activeClient === client {
                    self?.activeClient = nil
                }
                continuation.resume(with: result)
            }
        }
    }

    @discardableResult
    private func handleAuthenticationFailure(_ response: LockWire.Message, for mac: DiscoveredMac) -> Bool {
        guard response.authenticationRequired == true else { return false }
        pairedMacs.removeValue(forKey: mac.serviceName)
        savePairings()
        reauthenticationMacID = mac.serviceName
        isTrackpadConnected = false
        status = "Authentication expired for \(mac.name). Enter the new pairing code shown on the Mac."
        trackpadStatus = "Authentication expired. Pair with the Mac again."
        return true
    }

    private func connectTrackpadClient(_ client: TrackpadClient) async throws {
        try await withCheckedThrowingContinuation { continuation in
            client.connect { result in
                continuation.resume(with: result)
            }
        }
    }

    private func sendTrackpadRequest(_ message: LockWire.Message, using client: TrackpadClient) async throws -> LockWire.Message {
        try await withCheckedThrowingContinuation { continuation in
            client.send(message) { result in
                continuation.resume(with: result)
            }
        }
    }

    private func loadPairings() {
        guard let data = UserDefaults.standard.data(forKey: pairedMacsKey),
              let pairings = try? JSONDecoder().decode([String: LockWire.PairedMac].self, from: data) else {
            return
        }
        pairedMacs = pairings
    }

    private func savePairings() {
        guard let data = try? JSONEncoder().encode(pairedMacs) else { return }
        UserDefaults.standard.set(data, forKey: pairedMacsKey)
    }

    private static func loadOrCreateDeviceID(key: String) -> String {
        if let existing = UserDefaults.standard.string(forKey: key), !existing.isEmpty {
            return existing
        }
        let newID = UUID().uuidString
        UserDefaults.standard.set(newID, forKey: key)
        return newID
    }
}

private enum TrackpadError: LocalizedError {
    case rejected(String)
    case authenticationRequired

    var errorDescription: String? {
        switch self {
        case .rejected(let message): message
        case .authenticationRequired: "Enter the new pairing code shown on the Mac."
        }
    }
}

private final class TrackpadClient {
    private struct PendingRequest {
        let message: LockWire.Message
        let completion: (Result<LockWire.Message, Error>) -> Void
    }

    private let endpoint: NWEndpoint
    private var connection: NWConnection?
    private var connectCompletion: ((Result<Void, Error>) -> Void)?
    private var pendingRequests: [PendingRequest] = []
    private var currentRequest: PendingRequest?
    private var buffer = Data()
    private var connectTimeout: DispatchWorkItem?
    private var responseTimeout: DispatchWorkItem?
    private var isReady = false
    private var isCancelled = false

    init(endpoint: NWEndpoint) {
        self.endpoint = endpoint
    }

    func connect(completion: @escaping (Result<Void, Error>) -> Void) {
        guard connection == nil else {
            completion(isReady ? .success(()) : .failure(URLError(.cannotConnectToHost)))
            return
        }

        connectCompletion = completion
        let tcpOptions = NWProtocolTCP.Options()
        tcpOptions.noDelay = true
        let connection = NWConnection(
            to: endpoint,
            using: NWParameters(tls: nil, tcp: tcpOptions)
        )
        self.connection = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.connectionDidBecomeReady()
            case .failed(let error):
                self?.failAll(with: error)
            case .cancelled:
                self?.failAll(with: URLError(.cancelled))
            default:
                break
            }
        }

        let timeout = DispatchWorkItem { [weak self] in
            self?.failAll(with: URLError(.timedOut))
        }
        connectTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: timeout)
        connection.start(queue: .main)
    }

    func send(_ message: LockWire.Message, completion: @escaping (Result<LockWire.Message, Error>) -> Void) {
        guard isReady, !isCancelled else {
            completion(.failure(URLError(.notConnectedToInternet)))
            return
        }
        pendingRequests.append(PendingRequest(message: message, completion: completion))
        sendNextIfNeeded()
    }

    func cancel() {
        guard !isCancelled else { return }
        isCancelled = true
        connectTimeout?.cancel()
        connectTimeout = nil
        responseTimeout?.cancel()
        responseTimeout = nil
        connection?.cancel()
        connection = nil
        let connectCompletion = connectCompletion
        self.connectCompletion = nil
        connectCompletion?(.failure(URLError(.cancelled)))
        failPendingRequests(with: URLError(.cancelled))
    }

    private func connectionDidBecomeReady() {
        guard !isCancelled else { return }
        isReady = true
        connectTimeout?.cancel()
        connectTimeout = nil
        let completion = connectCompletion
        connectCompletion = nil
        completion?(.success(()))
    }

    private func sendNextIfNeeded() {
        guard currentRequest == nil, !pendingRequests.isEmpty, let connection else { return }
        let request = pendingRequests.removeFirst()
        currentRequest = request

        do {
            let data = try LockWire.encodeLine(request.message)
            connection.send(content: data, completion: .contentProcessed { [weak self] error in
                if let error {
                    self?.failAll(with: error)
                } else {
                    self?.startResponseTimeout()
                    self?.receiveResponse()
                }
            })
        } catch {
            finishCurrent(.failure(error))
        }
    }

    private func receiveResponse() {
        if let newlineIndex = buffer.firstIndex(of: 0x0A) {
            let line = Data(buffer.prefix(through: newlineIndex))
            buffer.removeSubrange(...newlineIndex)
            do {
                finishCurrent(.success(try LockWire.decodeLine(line)))
            } catch {
                finishCurrent(.failure(error))
            }
            return
        }

        connection?.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let error {
                self.failAll(with: error)
                return
            }
            if let data {
                self.buffer.append(data)
            }
            if isComplete && self.buffer.isEmpty {
                self.failAll(with: URLError(.networkConnectionLost))
            } else {
                self.receiveResponse()
            }
        }
    }

    private func startResponseTimeout() {
        responseTimeout?.cancel()
        let timeout = DispatchWorkItem { [weak self] in
            self?.failAll(with: URLError(.timedOut))
        }
        responseTimeout = timeout
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: timeout)
    }

    private func finishCurrent(_ result: Result<LockWire.Message, Error>) {
        responseTimeout?.cancel()
        responseTimeout = nil
        let completion = currentRequest?.completion
        currentRequest = nil
        completion?(result)
        sendNextIfNeeded()
    }

    private func failAll(with error: Error) {
        guard !isCancelled || connectCompletion != nil || currentRequest != nil || !pendingRequests.isEmpty else { return }
        isReady = false
        connectTimeout?.cancel()
        connectTimeout = nil
        responseTimeout?.cancel()
        responseTimeout = nil
        connection?.cancel()
        connection = nil

        let connectCompletion = connectCompletion
        self.connectCompletion = nil
        connectCompletion?(.failure(error))
        failPendingRequests(with: error)
    }

    private func failPendingRequests(with error: Error) {
        let currentCompletion = currentRequest?.completion
        currentRequest = nil
        let pending = pendingRequests
        pendingRequests.removeAll()
        currentCompletion?(.failure(error))
        pending.forEach { $0.completion(.failure(error)) }
    }
}

private final class OneShotClient {
    private let endpoint: NWEndpoint
    private var connection: NWConnection?
    private var completion: ((Result<LockWire.Message, Error>) -> Void)?
    private var buffer = Data()
    private var timeoutWorkItem: DispatchWorkItem?

    init(endpoint: NWEndpoint) {
        self.endpoint = endpoint
    }

    func send(_ message: LockWire.Message, completion: @escaping (Result<LockWire.Message, Error>) -> Void) {
        self.completion = completion

        let connection = NWConnection(to: endpoint, using: .tcp)
        self.connection = connection

        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                self?.sendMessage(message)
            case .failed(let error):
                self?.finish(.failure(error))
            case .cancelled:
                break
            default:
                break
            }
        }

        let timeoutWorkItem = DispatchWorkItem { [weak self] in
            self?.finish(.failure(URLError(.timedOut)))
        }
        self.timeoutWorkItem = timeoutWorkItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 10, execute: timeoutWorkItem)
        connection.start(queue: .main)
    }

    private func sendMessage(_ message: LockWire.Message) {
        do {
            let data = try LockWire.encodeLine(message)
            connection?.send(content: data, completion: .contentProcessed { [weak self] error in
                if let error {
                    self?.finish(.failure(error))
                } else {
                    self?.receive()
                }
            })
        } catch {
            finish(.failure(error))
        }
    }

    private func receive() {
        connection?.receive(minimumIncompleteLength: 1, maximumLength: 4096) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let error {
                self.finish(.failure(error))
                return
            }
            if let data {
                self.buffer.append(data)
                if let newlineIndex = self.buffer.firstIndex(of: 0x0A) {
                    let line = self.buffer.prefix(through: newlineIndex)
                    do {
                        self.finish(.success(try LockWire.decodeLine(Data(line))))
                    } catch {
                        self.finish(.failure(error))
                    }
                    return
                }
            }
            if isComplete {
                self.finish(.failure(URLError(.badServerResponse)))
            } else {
                self.receive()
            }
        }
    }

    private func finish(_ result: Result<LockWire.Message, Error>) {
        guard completion != nil else { return }
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        connection?.cancel()
        connection = nil
        let completion = completion
        self.completion = nil
        completion?(result)
    }
}
