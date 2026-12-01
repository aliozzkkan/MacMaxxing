import Foundation

public enum SystemProcessPowerReader {
    public static func read(totalWatts: Double?, limit: Int = 5) -> [ProcessPowerEstimate] {
        guard let totalWatts,
              let output = runPS() else {
            return []
        }

        let samples = ProcessPowerEstimator.parseProcessSamples(output)
        return ProcessPowerEstimator.estimate(samples: samples, totalWatts: totalWatts, limit: limit)
    }

    private static func runPS() -> String? {
        ProcessCommandRunner.run(
            executablePath: "/bin/ps",
            // `comm` cekirdek tarafinda 16 karaktere kisalabiliyor
            // (StorageManagemen gibi). `command` tam calistirilabilir yolu verir;
            // parser bunu kullaniciya okunur uygulama adina donusturur.
            arguments: ["-arcwwweo", "pid=,command=,%cpu="],
            timeoutSeconds: 2
        )
    }
}
