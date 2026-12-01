import Darwin
import Foundation

/// Aynı kullanıcı oturumunda birden fazla MacMaxxing sürecinin çalışmasını engeller.
/// Kilit süreç kapandığında işletim sistemi tarafından otomatik olarak bırakılır.
final class SingleInstanceGuard {
    private let lockURL: URL
    private var fileDescriptor: Int32 = -1

    init(identifier: String = "com.local.MacMaxxing") {
        lockURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(identifier).instance.lock", isDirectory: false)
    }

    func acquire() -> Bool {
        if fileDescriptor >= 0 {
            return true
        }

        let descriptor = Darwin.open(
            lockURL.path,
            O_CREAT | O_RDWR,
            S_IRUSR | S_IWUSR
        )
        guard descriptor >= 0 else {
            // Kilit dosyası oluşturulamıyorsa uygulamayı erişilemez hale getirmeyelim.
            return true
        }

        guard Darwin.lockf(descriptor, F_TLOCK, 0) == 0 else {
            Darwin.close(descriptor)
            return false
        }

        fileDescriptor = descriptor
        return true
    }

    deinit {
        guard fileDescriptor >= 0 else { return }
        _ = Darwin.lockf(fileDescriptor, F_ULOCK, 0)
        Darwin.close(fileDescriptor)
    }
}
