import Combine
import Foundation
import AppKit
import SwiftUI
import MacMaxxingCore

/// A closed/replaced preview must not receive a late save result or error.
@MainActor
final class ScreenshotAnnotationSession: ObservableObject {
    typealias Operation = @Sendable (ScreenshotAnnotationService.Request) async throws -> ScreenshotAnnotationService.Saved
    @Published private(set) var isSaving = false
    private var task: Task<Void, Never>?
    private var generation = UUID()
    private let operation: Operation

    init(operation: @escaping Operation = { try await ScreenshotAnnotationWorker.shared.save($0) }) {
        self.operation = operation
    }

    @discardableResult
    func save(_ request: ScreenshotAnnotationService.Request,
              onSaved: @escaping @MainActor (ScreenshotAnnotationService.Saved) -> Void,
              onError: @escaping @MainActor (Error) -> Void) -> Bool {
        guard !isSaving else { return false }
        generation = UUID()
        let ticket = generation
        isSaving = true
        let operation = operation
        task = Task { [weak self] in
            guard self?.generation == ticket, !Task.isCancelled else { return }
            defer {
                if let self, self.generation == ticket {
                    self.task = nil
                    self.isSaving = false
                }
            }
            do {
                let saved = try await operation(request)
                guard let self, self.generation == ticket, !Task.isCancelled else { return }
                onSaved(saved)
            } catch {
                guard let self, self.generation == ticket, !Task.isCancelled,
                      !(error is CancellationError) else { return }
                onError(error)
            }
        }
        return true
    }

    func cancel() {
        generation = UUID()
        task?.cancel()
        task = nil
        isSaving = false
    }

    deinit { task?.cancel() }
}

