import Foundation

/// Unpacks a downloaded zip before its signature can be checked, so within limits of size and time.
enum Unpack {
    enum Failure: LocalizedError {
        case tooLarge, tooSlow, damaged

        var errorDescription: String? {
            switch self {
            case .tooLarge: "The download is too large."
            case .tooSlow: "Unpacking the download took too long."
            case .damaged: "The download could not be unpacked."
            }
        }
    }

    /// `maxSize` is how many bytes the files may take together. After a failure the folder may hold a part of them.
    static func zip(_ file: URL, to folder: URL, maxSize: Int, timeout: Duration = .seconds(60)) async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let unzip = Process()
        unzip.executableURL = URL(filePath: "/usr/bin/ditto")
        unzip.arguments = ["-x", "-k", file.path, folder.path]
        try unzip.run()
        defer {
            // Nothing should be written any more once the caller removes the folder. So this waits for the end, but at most five seconds.
            if unzip.isRunning {
                kill(unzip.processIdentifier, SIGKILL)
                // Not `waitUntilExit`: after an `await` this may be another thread, and there it can wait for ever.
                for _ in 0..<500 where unzip.isRunning { usleep(10_000) }
            }
        }
        let end = ContinuousClock.now + timeout
        while unzip.isRunning {
            guard size(of: folder) <= maxSize else { throw Failure.tooLarge }
            guard .now < end else { throw Failure.tooSlow }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard unzip.terminationStatus == 0 else { throw Failure.damaged }
        guard size(of: folder) <= maxSize else { throw Failure.tooLarge }
    }

    /// The app right inside the folder. A link with its name does not count: it could lead anywhere.
    static func app(named name: String, in folder: URL) -> URL? {
        let app = folder.appending(path: name)
        let type = try? FileManager.default.attributesOfItem(atPath: app.path)[.type] as? FileAttributeType
        return type == .typeDirectory ? app : nil
    }

    private static func size(of folder: URL) -> Int {
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey])
        // A file that is still being written may be gone a moment later; the next look counts it.
        return files?.reduce(0) { $0 + ((try? ($1 as? URL)?.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) } ?? 0
    }
}
