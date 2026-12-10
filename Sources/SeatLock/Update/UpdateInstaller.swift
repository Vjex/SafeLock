import Foundation
import Security

final class UpdateInstaller: NSObject, URLSessionDownloadDelegate {
    var onProgress: ((Double) -> Void)?

    private var completion: ((Result<URL, Error>) -> Void)?
    private var session: URLSession?
    private var manifest: UpdateManifest?
    private var currentAppURL: URL?
    private let workQueue = DispatchQueue(label: "in.vjex.seatlock.update", qos: .userInitiated)

    func prepareUpdate(manifest: UpdateManifest, currentAppURL: URL, completion: @escaping (Result<URL, Error>) -> Void) {
        self.manifest = manifest
        self.currentAppURL = currentAppURL
        self.completion = completion
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        self.session = session
        session.downloadTask(with: manifest.downloadURL).resume()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        let fraction = Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
        DispatchQueue.main.async { [weak self] in self?.onProgress?(fraction) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let httpResponse = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(httpResponse.statusCode) {
            finish(.failure(UpdateError.badStatus(httpResponse.statusCode)))
            return
        }
        let workDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SafeLockUpdate-\(UUID().uuidString)", isDirectory: true)
        let diskImageURL = workDirectory.appendingPathComponent("update.dmg")
        do {
            try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: location, to: diskImageURL)
        } catch {
            finish(.failure(error))
            return
        }
        guard let currentAppURL else { return }
        workQueue.async { [weak self] in
            do {
                let stagedApp = try Self.stage(diskImageURL: diskImageURL, workDirectory: workDirectory, currentAppURL: currentAppURL)
                self?.finish(.success(stagedApp))
            } catch {
                try? FileManager.default.removeItem(at: workDirectory)
                self?.finish(.failure(error))
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(.failure(error))
        }
        session.finishTasksAndInvalidate()
    }

    private func finish(_ result: Result<URL, Error>) {
        DispatchQueue.main.async { [weak self] in
            guard let self, let completion = self.completion else { return }
            self.completion = nil
            completion(result)
        }
    }

    static func stage(diskImageURL: URL, workDirectory: URL, currentAppURL: URL) throws -> URL {
        let mountPoint = workDirectory.appendingPathComponent("mount", isDirectory: true)
        try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        try run("/usr/bin/hdiutil", ["attach", diskImageURL.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mountPoint.path])
        defer { _ = try? run("/usr/bin/hdiutil", ["detach", mountPoint.path, "-force"]) }

        let contents = try FileManager.default.contentsOfDirectory(at: mountPoint, includingPropertiesForKeys: nil)
        guard let appInImage = contents.first(where: { item in item.pathExtension == "app" }) else {
            throw UpdateError.appNotFound
        }
        try verifySignature(of: appInImage, matches: currentAppURL)
        let newVersion = Bundle(url: appInImage)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        let currentVersion = Bundle(url: currentAppURL)?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
        guard AppVersion(currentVersion) < AppVersion(newVersion) else {
            throw UpdateError.notNewer(newVersion)
        }
        let stagedApp = workDirectory.appendingPathComponent(appInImage.lastPathComponent)
        try run("/usr/bin/ditto", [appInImage.path, stagedApp.path])
        return stagedApp
    }

    static func verifySignature(of candidateURL: URL, matches referenceURL: URL) throws {
        var referenceCode: SecStaticCode?
        var requirement: SecRequirement?
        var candidateCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(referenceURL as CFURL, [], &referenceCode) == errSecSuccess, let referenceCode,
              SecCodeCopyDesignatedRequirement(referenceCode, [], &requirement) == errSecSuccess, let requirement,
              SecStaticCodeCreateWithPath(candidateURL as CFURL, [], &candidateCode) == errSecSuccess, let candidateCode else {
            throw UpdateError.signatureMismatch
        }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCheckValidity(candidateCode, flags, requirement) == errSecSuccess else {
            throw UpdateError.signatureMismatch
        }
    }

    static func installTargetURL(currentAppURL: URL, stagedAppURL: URL) -> URL {
        let parentDirectory = currentAppURL.deletingLastPathComponent()
        let isTemporaryLocation = currentAppURL.path.hasPrefix("/Volumes/") || currentAppURL.path.contains("/AppTranslocation/")
        let installDirectory = isTemporaryLocation || !FileManager.default.isWritableFile(atPath: parentDirectory.path)
            ? URL(fileURLWithPath: "/Applications", isDirectory: true)
            : parentDirectory
        return installDirectory.appendingPathComponent(stagedAppURL.lastPathComponent)
    }

    static func launchSwap(stagedAppURL: URL, currentAppURL: URL, relaunch: Bool, waitForProcess processIdentifier: Int32) throws -> URL {
        let targetURL = installTargetURL(currentAppURL: currentAppURL, stagedAppURL: stagedAppURL)
        let workDirectory = stagedAppURL.deletingLastPathComponent()
        let scriptURL = workDirectory.appendingPathComponent("install.sh")
        try swapScript.write(to: scriptURL, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [
            scriptURL.path, String(processIdentifier), stagedAppURL.path, targetURL.path,
            currentAppURL.path, workDirectory.path, relaunch ? "1" : "0",
        ]
        try process.run()
        return targetURL
    }

    @discardableResult
    private static func run(_ executable: String, _ arguments: [String]) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let outputPipe = Pipe()
        process.standardOutput = outputPipe
        process.standardError = outputPipe
        try process.run()
        let output = String(data: outputPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw UpdateError.installFailed("\((executable as NSString).lastPathComponent): \(output.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        return output
    }

    private static let swapScript = """
    #!/bin/sh
    OLD_PID="$1"
    STAGED_APP="$2"
    TARGET_APP="$3"
    CURRENT_APP="$4"
    WORK_DIRECTORY="$5"
    RELAUNCH="$6"
    relaunch_existing() {
      if [ "$RELAUNCH" = "1" ]; then /usr/bin/open "$CURRENT_APP"; fi
      exit 1
    }
    while kill -0 "$OLD_PID" 2>/dev/null; do sleep 0.2; done
    rm -rf "$TARGET_APP.new" "$TARGET_APP.old"
    /usr/bin/ditto "$STAGED_APP" "$TARGET_APP.new" || relaunch_existing
    if [ -e "$TARGET_APP" ]; then
      mv "$TARGET_APP" "$TARGET_APP.old" || { rm -rf "$TARGET_APP.new"; relaunch_existing; }
    fi
    if ! mv "$TARGET_APP.new" "$TARGET_APP"; then
      [ -e "$TARGET_APP.old" ] && mv "$TARGET_APP.old" "$TARGET_APP"
      relaunch_existing
    fi
    rm -rf "$TARGET_APP.old"
    if [ "$CURRENT_APP" != "$TARGET_APP" ] && [ -e "$CURRENT_APP" ]; then rm -rf "$CURRENT_APP"; fi
    /usr/bin/xattr -dr com.apple.quarantine "$TARGET_APP" 2>/dev/null
    case "$WORK_DIRECTORY" in
      */SafeLockUpdate-*) rm -rf "$WORK_DIRECTORY" ;;
    esac
    if [ "$RELAUNCH" = "1" ]; then /usr/bin/open "$TARGET_APP"; fi
    exit 0
    """
}
