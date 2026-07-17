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

    private var browser: NWBrowser?
    private var activeClient: OneShotClient?
    private var pairedMacs: [String: LockWire.PairedMac] = [:]
    private let pairedMacsKey = "pairedMacs"
    private let deviceIDKey = "phoneDeviceID"
    private let deviceID: String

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

    func pairSelectedMac(code: String) async {
        guard let mac = selectedMac else { return }
        let normalizedCode = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard normalizedCode.count >= 6 else {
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
            status = response.text ?? (response.ok == true ? "Lock command sent." : "Lock command rejected.")
        } catch {
            status = "Lock failed: \(error.localizedDescription)"
        }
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
