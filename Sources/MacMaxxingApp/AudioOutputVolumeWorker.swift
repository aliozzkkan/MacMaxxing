import Combine
import Foundation

final class AudioVolumeRequestTicket: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    func cancel() { lock.withLock { cancelled = true } }
    var isAllowed: Bool { lock.withLock { !cancelled } }
}

struct AudioOutputVolumeBackend: Sendable {
    let currentDevice: @Sendable () -> AudioOutputIdentity?
    let read: @Sendable (AudioOutputIdentity) -> Int?
    let write: @Sendable (AudioOutputIdentity, Int, Bool, @Sendable () -> Bool) -> Bool

    static let live = AudioOutputVolumeBackend(currentDevice: { AudioOutputVolumeIO.currentDevice() },
        read: { AudioOutputVolumeIO.read($0) },
        write: { AudioOutputVolumeIO.write($0, percent: $1, onlyLower: $2, isAllowed: $3) })
}

final class AudioOutputVolumeWorker: @unchecked Sendable {
    static let shared = AudioOutputVolumeWorker()
    struct Reading: Equatable, Sendable { let device: AudioOutputIdentity; let percent: Int }
    enum Operation: Sendable {
        case read
        case adjust(AudioOutputIdentity, Int)
        case set(AudioOutputIdentity, Int)
        case cap(AudioOutputIdentity, Int)
    }
    private let queue = DispatchQueue(label: "MacMaxxing.output-volume", qos: .userInitiated)
    private let backend: AudioOutputVolumeBackend
    private struct Request: Sendable {
        let operation: Operation
        let ticket: AudioVolumeRequestTicket
        let completion: @Sendable (Reading?) -> Void
    }
    private let submissionLock = NSLock()
    private var requests: [Request] = []
    private var running = false
    init(backend: AudioOutputVolumeBackend = .live) { self.backend = backend }

    /// Submit synchronously so rapid button presses retain their order before
    /// the first slow read finishes. Only the last result updates the UI.
    func submit(_ operation: Operation, ticket: AudioVolumeRequestTicket = AudioVolumeRequestTicket(),
                completion: @escaping @Sendable (Reading?) -> Void = { _ in }) {
        let request = Request(operation: operation, ticket: ticket, completion: completion)
        var superseded: Request?
        submissionLock.lock()
        if case .set(let device, _) = operation, let last = requests.last,
           case .set(let previousDevice, _) = last.operation, device == previousDevice {
            superseded = requests.removeLast()
            superseded?.ticket.cancel()
        }
        requests.append(request)
        let start = !running
        running = true
        submissionLock.unlock()
        superseded?.completion(nil)
        if start { queue.async { [self] in processRequests() } }
    }

    private func nextRequest() -> Request? {
        submissionLock.withLock {
            guard !requests.isEmpty else { running = false; return nil }
            return requests.removeFirst()
        }
    }

    private func processRequests() {
        while let request = nextRequest() {
            execute(request.operation, ticket: request.ticket, completion: request.completion)
        }
    }

    private func execute(_ operation: Operation, ticket: AudioVolumeRequestTicket,
                         completion: @Sendable (Reading?) -> Void) {
        guard ticket.isAllowed, let current = backend.currentDevice() else { completion(nil); return }
        let expected: AudioOutputIdentity
        switch operation {
        case .read: expected = current
        case .adjust(let device, _), .set(let device, _), .cap(let device, _): expected = device
        }
        guard current == expected else { completion(nil); return }
        let value = backend.read(expected).map { min(100, max(0, $0)) }
        guard ticket.isAllowed, backend.currentDevice() == expected else { completion(nil); return }
        let desired: Int
        let onlyLower: Bool
        switch operation {
        case .read:
            completion(value.map { Reading(device: expected, percent: $0) }); return
        case .adjust(_, let delta):
            desired = min(100, max(0, (value ?? 50) + min(100, max(-100, delta)))); onlyLower = false
        case .set(_, let percent): desired = min(100, max(0, percent)); onlyLower = false
        case .cap(_, let percent):
            guard let value else { completion(nil); return }
            desired = min(100, max(0, percent)); onlyLower = true
            if value < desired { completion(Reading(device: expected, percent: value)); return }
        }
        let written = backend.write(expected, desired, onlyLower, { ticket.isAllowed })
        guard ticket.isAllowed, backend.currentDevice() == expected else { completion(nil); return }
        let actual = backend.read(expected).map { min(100, max(0, $0)) }
        guard ticket.isAllowed, backend.currentDevice() == expected else { completion(nil); return }
        // A rejected/quantized device write must not show a made-up new value.
        let result = actual ?? (written ? desired : value)
        completion(result.map { Reading(device: expected, percent: $0) })
    }

    func read() async -> Reading? {
        let ticket = AudioVolumeRequestTicket()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { reply in submit(.read, ticket: ticket) { reply.resume(returning: $0) } }
        } onCancel: { ticket.cancel() }
    }

    func drain() async {
        await withCheckedContinuation { reply in queue.async { reply.resume() } }
    }
}

@MainActor
final class SystemOutputVolumeModel: ObservableObject {
    @Published private(set) var percent: Int?
    private var device: AudioOutputIdentity?
    private var revision: UInt64 = 0
    private let worker: AudioOutputVolumeWorker
    private let currentDevice: () -> AudioOutputIdentity?

    init(worker: AudioOutputVolumeWorker = .shared,
         currentDevice: @escaping () -> AudioOutputIdentity? = { AudioOutputVolumeIO.currentDevice() }) {
        self.worker = worker; self.currentDevice = currentDevice
    }

    func refresh() async {
        let request = revision
        let reading = await worker.read()
        guard !Task.isCancelled, revision == request, let reading,
              currentDevice() == reading.device else { return }
        device = reading.device; percent = reading.percent
    }

    func change(by delta: Int) {
        guard let target = currentDevice() else { return }
        let optimistic = device == target ? percent.map { min(100, max(0, $0 + min(100, max(-100, delta)))) } : nil
        enqueue(.adjust(target, delta), target: target, optimistic: optimistic)
    }

    func set(_ value: Int) {
        guard let target = currentDevice() else { return }
        let bounded = min(100, max(0, value))
        enqueue(.set(target, bounded), target: target, optimistic: bounded)
    }

    private func enqueue(_ operation: AudioOutputVolumeWorker.Operation, target: AudioOutputIdentity, optimistic: Int?) {
        revision &+= 1
        let request = revision
        device = target; percent = optimistic
        worker.submit(operation) { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, self.revision == request, let result,
                      self.currentDevice() == result.device else { return }
                self.device = result.device; self.percent = result.percent
            }
        }
    }
}
