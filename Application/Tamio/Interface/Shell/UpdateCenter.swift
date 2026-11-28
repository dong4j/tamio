//
//  UpdateCenter.swift
//  Tamio (macOS)
//
//  Native GitHub Releases auto-updater + gentle sidebar notice:
//  - Works on every macOS build (ad-hoc and Developer ID signed, Release and Debug),
//    fetching the latest release from `zxfccmm4/tamio` on GitHub.
//  - Verifies SHA-256 asset digests when provided by GitHub, mounts the DMG,
//    stages `Tamio.app`, strips quarantine attributes, atomically swaps the
//    running app bundle (or installs into `/Applications/Tamio.app` when
//    launched from a read-only volume or DerivedData), and relaunches.
//

import AppKit
import CryptoKit
import SwiftUI
import TamioDesign

@MainActor
final class UpdateCenter: ObservableObject {
    static let shared = UpdateCenter()

    static let repository = "zxfccmm4/tamio"

    struct ReleaseInfo: Equatable, Sendable {
        let version: String
        let tagName: String
        let title: String
        let notes: String
        let htmlURL: URL
        let downloadURL: URL
        let assetName: String
        let assetSize: Int64
        let sha256: String?
        let publishedAt: Date?
    }

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(ReleaseInfo)
        case downloading(ReleaseInfo, progress: Double, received: Int64, total: Int64)
        case installing(ReleaseInfo, step: String)
        case readyToRelaunch(ReleaseInfo, stagedAppURL: URL)
        case failed(String)
    }

    private static let autoCheckKey = "sb.moe.tamio.updates.autoCheck"
    private static let autoDownloadKey = "sb.moe.tamio.updates.autoDownload"
    private static let lastCheckKey = "sb.moe.tamio.updates.lastCheck"
    private static let skippedVersionKey = "sb.moe.tamio.updates.skippedVersion"
    private static let etagKey = "sb.moe.tamio.updates.etag"

    /// The version a background check found, shown in the sidebar until dealt with.
    @Published private(set) var available: String?
    @Published private(set) var state: State = .idle
    @Published var isPresentingSheet = false

    @Published var automaticallyChecksForUpdates: Bool {
        didSet { UserDefaults.standard.set(automaticallyChecksForUpdates, forKey: Self.autoCheckKey) }
    }

    @Published var automaticallyDownloadsUpdates: Bool {
        didSet { UserDefaults.standard.set(automaticallyDownloadsUpdates, forKey: Self.autoDownloadKey) }
    }

    @Published private(set) var lastUpdateCheck: Date?

    var skippedVersion: String? {
        get { UserDefaults.standard.string(forKey: Self.skippedVersionKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.skippedVersionKey) }
    }

    /// Works across all macOS builds (Release and Debug, Developer ID and ad-hoc).
    let isSupported = true

    static var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.0.0"
    }

    static var releasesPageURL: URL {
        URL(string: "https://github.com/\(repository)/releases")!
    }

    static var releaseNotesURL: URL {
        URL(string: "https://github.com/\(repository)/releases/tag/v\(currentVersion)")!
    }

    private var scheduledLoopTask: Task<Void, Never>?
    private var activeTask: Task<Void, Never>?
    private var activeDownloader: UpdateDownloadSession?
    private var started = false

    private init() {
        self.automaticallyChecksForUpdates = UserDefaults.standard.object(forKey: Self.autoCheckKey) as? Bool ?? true
        self.automaticallyDownloadsUpdates = UserDefaults.standard.object(forKey: Self.autoDownloadKey) as? Bool ?? false
        self.lastUpdateCheck = UserDefaults.standard.object(forKey: Self.lastCheckKey) as? Date
    }

    func start() {
        guard !started else { return }
        started = true

        #if DEBUG
            if let preview = UserDefaults.standard.string(forKey: "TamioPreviewUpdate"), !preview.isEmpty {
                available = preview
            }
        #endif

        // Keep Sparkle disabled unless explicitly testing a Sparkle feed, so its
        // unconfigured ed25519 signature check never blocks ad-hoc GitHub builds.
        if Self.debugFeed != nil {
            Mac.startUpdater()
        }

        scheduledLoopTask?.cancel()
        scheduledLoopTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            while !Task.isCancelled {
                guard let self else { return }
                if self.automaticallyChecksForUpdates {
                    let stale = self.lastUpdateCheck.map { Date().timeIntervalSince($0) >= 6 * 3600 } ?? true
                    if stale {
                        await self.performCheck(userInitiated: false)
                    }
                }
                try? await Task.sleep(for: .seconds(24 * 3600))
            }
        }
    }

    static var debugFeed: String? {
        #if DEBUG
            return ProcessInfo.processInfo.environment["TAMIO_UPDATE_FEED"]
        #else
            return nil
        #endif
    }

    func checkNow() {
        if case .readyToRelaunch = state {
            isPresentingSheet = true
            return
        }
        if case .downloading = state {
            isPresentingSheet = true
            return
        }
        if case .installing = state {
            isPresentingSheet = true
            return
        }
        if case .available = state {
            isPresentingSheet = true
            return
        }
        isPresentingSheet = true
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            await self?.performCheck(userInitiated: true)
        }
    }

    func downloadAndInstall(_ release: ReleaseInfo) {
        activeTask?.cancel()
        activeTask = Task { [weak self] in
            await self?.performDownloadAndStage(release)
        }
    }

    func cancelActiveOperation() {
        activeDownloader?.cancel()
        activeDownloader = nil
        activeTask?.cancel()
        activeTask = nil
        if case let .downloading(release, _, _, _) = state {
            state = .available(release)
        } else if case let .installing(release, _) = state {
            state = .available(release)
        } else if case .checking = state {
            state = .idle
        }
    }

    func skipVersion(_ version: String) {
        skippedVersion = version
        if available == version {
            available = nil
        }
        state = .idle
        isPresentingSheet = false
    }

    func installDestinationURL() -> URL {
        let currentURL = Bundle.main.bundleURL.standardizedFileURL
        let path = currentURL.path
        let isDevOrReadOnly = path.hasPrefix("/Volumes/")
            || path.contains("/DerivedData/")
            || path.contains("/Xcode/")
        if !isDevOrReadOnly, path.hasSuffix(".app"),
           FileManager.default.isWritableFile(atPath: currentURL.deletingLastPathComponent().path)
        {
            return currentURL
        }
        return URL(fileURLWithPath: "/Applications/Tamio.app")
    }

    func installAndRelaunch(_ release: ReleaseInfo, stagedAppURL: URL) {
        let targetURL = installDestinationURL()
        state = .installing(release, step: String(localized: "Preparing restart…"))

        do {
            try Self.launchSwapAndRelaunchScript(stagedAppURL: stagedAppURL, targetAppURL: targetURL)
            AppDelegate.shared?.prepareForUpdaterRestart()
            Mac.terminate()
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    // MARK: - Semver Comparison

    nonisolated static func normalizedVersion(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.lowercased().hasPrefix("v") {
            cleaned.removeFirst()
        }
        if let dash = cleaned.firstIndex(of: "-") {
            cleaned = String(cleaned[..<dash])
        }
        return cleaned
    }

    nonisolated static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let leftParts = normalizedVersion(lhs).split(separator: ".").map { Int($0) ?? 0 }
        let rightParts = normalizedVersion(rhs).split(separator: ".").map { Int($0) ?? 0 }
        let count = max(leftParts.count, rightParts.count)
        for i in 0 ..< count {
            let l = i < leftParts.count ? leftParts[i] : 0
            let r = i < rightParts.count ? rightParts[i] : 0
            if l < r { return .orderedAscending }
            if l > r { return .orderedDescending }
        }
        return .orderedSame
    }

    // MARK: - Check Implementation

    private func performCheck(userInitiated: Bool) async {
        if userInitiated {
            state = .checking
        }

        let apiURL: URL = {
            #if DEBUG
                if let custom = ProcessInfo.processInfo.environment["TAMIO_UPDATE_API_URL"],
                   let url = URL(string: custom)
                {
                    return url
                }
            #endif
            return URL(string: "https://api.github.com/repos/\(Self.repository)/releases/latest")!
        }()

        var request = URLRequest(url: apiURL)
        request.timeoutInterval = 20
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Tamio/\(Self.currentVersion)", forHTTPHeaderField: "User-Agent")
        if !userInitiated, let etag = UserDefaults.standard.string(forKey: Self.etagKey), !etag.isEmpty {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                if userInitiated { state = .failed(String(localized: "Invalid response from GitHub.")) }
                return
            }

            let now = Date()
            lastUpdateCheck = now
            UserDefaults.standard.set(now, forKey: Self.lastCheckKey)

            if http.statusCode == 304 {
                if userInitiated { state = .upToDate }
                return
            }

            guard (200 ..< 300).contains(http.statusCode) else {
                if userInitiated {
                    let message = Self.parseGitHubError(data: data) ?? "HTTP \(http.statusCode)"
                    state = .failed(String(localized: "Could not check for updates: \(message)"))
                }
                return
            }

            if let etag = http.value(forHTTPHeaderField: "ETag") {
                UserDefaults.standard.set(etag, forKey: Self.etagKey)
            }

            guard let release = Self.parseGitHubRelease(data: data) else {
                if userInitiated {
                    state = .failed(String(localized: "No macOS disk image was found in the latest GitHub release."))
                }
                return
            }

            let isNewer = Self.compareVersions(release.version, Self.currentVersion) == .orderedDescending
            guard isNewer else {
                available = nil
                if userInitiated {
                    state = .upToDate
                } else {
                    state = .idle
                }
                return
            }

            if !userInitiated, skippedVersion == release.version {
                return
            }

            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                available = release.version
            }
            state = .available(release)

            if !userInitiated && automaticallyDownloadsUpdates {
                await performDownloadAndStage(release)
            }
        } catch is CancellationError {
            if userInitiated { state = .idle }
        } catch {
            if userInitiated {
                state = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: - Download, Verify & Stage

    private func performDownloadAndStage(_ release: ReleaseInfo) async {
        let updatesDir = Self.updatesCacheDirectory()
        let dmgURL = updatesDir.appendingPathComponent(release.assetName)
        let stagedAppURL = updatesDir.appendingPathComponent("staged/Tamio.app")

        state = .downloading(release, progress: 0, received: 0, total: release.assetSize)

        do {
            try FileManager.default.createDirectory(at: updatesDir, withIntermediateDirectories: true)
            let downloader = UpdateDownloadSession()
            activeDownloader = downloader
            let downloadedTempURL = try await downloader.download(from: release.downloadURL) { [weak self] received, total in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    let expected = total > 0 ? total : release.assetSize
                    let progress = expected > 0 ? min(1.0, Double(received) / Double(expected)) : 0
                    self.state = .downloading(release, progress: progress, received: received, total: expected)
                }
            }
            activeDownloader = nil

            try? FileManager.default.removeItem(at: dmgURL)
            try FileManager.default.moveItem(at: downloadedTempURL, to: dmgURL)

            if let expectedSHA = release.sha256 {
                state = .installing(release, step: String(localized: "Verifying checksum…"))
                let actualSHA = try await Task.detached(priority: .userInitiated) {
                    try Self.sha256Hex(of: dmgURL)
                }.value
                guard actualSHA.caseInsensitiveCompare(expectedSHA) == .orderedSame else {
                    try? FileManager.default.removeItem(at: dmgURL)
                    state = .failed(String(localized: "Downloaded update failed SHA-256 verification."))
                    return
                }
            }

            state = .installing(release, step: String(localized: "Extracting Tamio.app from disk image…"))
            try await Task.detached(priority: .userInitiated) {
                try Self.extractAppFromDMG(dmgURL: dmgURL, stagedAppURL: stagedAppURL)
            }.value

            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                available = release.version
            }
            state = .readyToRelaunch(release, stagedAppURL: stagedAppURL)
        } catch is CancellationError {
            state = .available(release)
        } catch {
            activeDownloader = nil
            state = .failed(error.localizedDescription)
        }
    }

    // MARK: - GitHub JSON & Disk Helpers

    private nonisolated static func parseGitHubError(data: Data) -> String? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return obj["message"] as? String
    }

    private nonisolated static func parseGitHubRelease(data: Data) -> ReleaseInfo? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tagName = json["tag_name"] as? String,
              let htmlStr = json["html_url"] as? String,
              let htmlURL = URL(string: htmlStr),
              let assets = json["assets"] as? [[String: Any]]
        else { return nil }

        let dmgAssets = assets.filter { asset in
            guard let name = asset["name"] as? String else { return false }
            return name.lowercased().hasSuffix(".dmg")
        }
        let chosen = dmgAssets.first { ($0["name"] as? String ?? "").localizedCaseInsensitiveContains("macos") } ?? dmgAssets.first
        guard let chosen,
              let assetName = chosen["name"] as? String,
              let dlStr = chosen["browser_download_url"] as? String,
              let dlURL = URL(string: dlStr)
        else { return nil }

        let size = (chosen["size"] as? NSNumber)?.int64Value ?? 0
        let rawDigest = chosen["digest"] as? String
        let sha256: String? = {
            guard let rawDigest, rawDigest.lowercased().hasPrefix("sha256:") else { return nil }
            return String(rawDigest.dropFirst(7))
        }()

        let publishedAt: Date? = {
            guard let str = json["published_at"] as? String else { return nil }
            return ISO8601DateFormatter().date(from: str)
        }()

        let title = (json["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Tamio \(tagName)"
        let notes = (json["body"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        return ReleaseInfo(
            version: normalizedVersion(tagName),
            tagName: tagName,
            title: title,
            notes: notes,
            htmlURL: htmlURL,
            downloadURL: dlURL,
            assetName: assetName,
            assetSize: size,
            sha256: sha256,
            publishedAt: publishedAt
        )
    }

    private nonisolated static func updatesCacheDirectory() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let bundleID = Bundle.main.bundleIdentifier ?? "sb.moe.tamio"
        return caches.appendingPathComponent(bundleID, isDirectory: true).appendingPathComponent("Updates", isDirectory: true)
    }

    private nonisolated static func sha256Hex(of fileURL: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: fileURL)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1_048_576)
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private nonisolated static func extractAppFromDMG(dmgURL: URL, stagedAppURL: URL) throws {
        let attachResult = try runProcess(
            "/usr/bin/hdiutil",
            arguments: ["attach", dmgURL.path, "-nobrowse", "-readonly", "-plist"]
        )
        guard attachResult.status == 0,
              let plist = try? PropertyListSerialization.propertyList(from: attachResult.stdout, format: nil) as? [String: Any],
              let entities = plist["system-entities"] as? [[String: Any]],
              let mountPath = entities.compactMap({ $0["mount-point"] as? String }).first
        else {
            throw NSError(domain: "UpdateCenter", code: 1, userInfo: [
                NSLocalizedDescriptionKey: String(localized: "Could not mount the downloaded disk image."),
            ])
        }

        defer {
            _ = try? runProcess("/usr/bin/hdiutil", arguments: ["detach", mountPath, "-force"])
        }

        let mountURL = URL(fileURLWithPath: mountPath, isDirectory: true)
        let sourceAppURL = mountURL.appendingPathComponent("Tamio.app", isDirectory: true)
        guard FileManager.default.fileExists(atPath: sourceAppURL.path) else {
            throw NSError(domain: "UpdateCenter", code: 2, userInfo: [
                NSLocalizedDescriptionKey: String(localized: "Tamio.app was not found inside the downloaded disk image."),
            ])
        }

        let infoPlistURL = sourceAppURL.appendingPathComponent("Contents/Info.plist")
        if let infoData = try? Data(contentsOf: infoPlistURL),
           let info = try? PropertyListSerialization.propertyList(from: infoData, format: nil) as? [String: Any],
           let bundleID = info["CFBundleIdentifier"] as? String
        {
            guard bundleID == "sb.moe.tamio" || bundleID == "sb.moe.tamio.debug" else {
                throw NSError(domain: "UpdateCenter", code: 3, userInfo: [
                    NSLocalizedDescriptionKey: String(localized: "Unexpected bundle identifier in update: \(bundleID)"),
                ])
            }
        }

        let stagingRoot = stagedAppURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: stagingRoot, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: stagedAppURL)

        let copyResult = try runProcess("/usr/bin/ditto", arguments: [sourceAppURL.path, stagedAppURL.path])
        guard copyResult.status == 0 else {
            throw NSError(domain: "UpdateCenter", code: 4, userInfo: [
                NSLocalizedDescriptionKey: String(localized: "Failed to stage Tamio.app for installation."),
            ])
        }

        // Remove quarantine on staged bundle so ad-hoc signed GitHub builds launch cleanly.
        _ = try? runProcess("/usr/bin/xattr", arguments: ["-dr", "com.apple.quarantine", stagedAppURL.path])
    }

    private nonisolated static func launchSwapAndRelaunchScript(stagedAppURL: URL, targetAppURL: URL) throws {
        let updatesDir = updatesCacheDirectory()
        let scriptURL = updatesDir.appendingPathComponent("apply-update.sh")
        let pid = ProcessInfo.processInfo.processIdentifier

        let script = """
        #!/bin/sh
        set -eu
        OLD_PID="$1"
        STAGED="$2"
        TARGET="$3"
        STAGING_ROOT="$4"

        i=0
        while kill -0 "$OLD_PID" 2>/dev/null; do
          i=$((i + 1))
          if [ "$i" -ge 75 ]; then
            break
          fi
          sleep 0.2
        done

        BACKUP="${TARGET}.previous"
        rm -rf "$BACKUP"
        if [ -e "$TARGET" ]; then
          mv "$TARGET" "$BACKUP"
        fi
        if mv "$STAGED" "$TARGET"; then
          rm -rf "$BACKUP"
        else
          if [ -e "$BACKUP" ] && [ ! -e "$TARGET" ]; then
            mv "$BACKUP" "$TARGET"
          fi
          exit 1
        fi

        /usr/bin/xattr -dr com.apple.quarantine "$TARGET" 2>/dev/null || true
        /usr/bin/open -n "$TARGET"
        rm -rf "$STAGING_ROOT"
        """

        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = [scriptURL.path, String(pid), stagedAppURL.path, targetAppURL.path, updatesDir.path]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        try task.run()
    }

    private nonisolated static func runProcess(_ path: String, arguments: [String]) throws -> (status: Int32, stdout: Data) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = arguments
        let outPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        let data = outPipe.fileHandleForReading.readDataToEndOfFile()
        proc.waitUntilExit()
        return (proc.terminationStatus, data)
    }
}

// MARK: - Streaming Download Session

private final class UpdateDownloadSession: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<URL, Error>?
    private var onProgress: (@Sendable (Int64, Int64) -> Void)?
    private var session: URLSession?
    private var task: URLSessionDownloadTask?

    func download(from url: URL, onProgress: @escaping @Sendable (Int64, Int64) -> Void) async throws -> URL {
        try await withCheckedThrowingContinuation { cont in
            lock.lock()
            self.continuation = cont
            self.onProgress = onProgress
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = 600
            let sess = URLSession(configuration: config, delegate: self, delegateQueue: nil)
            self.session = sess
            let dlTask = sess.downloadTask(with: url)
            self.task = dlTask
            lock.unlock()
            dlTask.resume()
        }
    }

    func cancel() {
        lock.lock()
        let dlTask = task
        let cont = continuation
        continuation = nil
        let sess = session
        session = nil
        lock.unlock()
        dlTask?.cancel()
        sess?.invalidateAndCancel()
        cont?.resume(throwing: CancellationError())
    }

    func urlSession(
        _: URLSession,
        downloadTask _: URLSessionDownloadTask,
        didWriteData _: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        lock.lock()
        let handler = onProgress
        lock.unlock()
        handler?(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_: URLSession, downloadTask _: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let tempCopy = FileManager.default.temporaryDirectory.appendingPathComponent("tamio-dl-\(UUID().uuidString).dmg")
        do {
            try FileManager.default.copyItem(at: location, to: tempCopy)
            finish(with: .success(tempCopy))
        } catch {
            finish(with: .failure(error))
        }
    }

    func urlSession(_: URLSession, task _: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            finish(with: .failure(error))
        }
    }

    private func finish(with result: Result<URL, Error>) {
        lock.lock()
        let cont = continuation
        continuation = nil
        let sess = session
        session = nil
        task = nil
        lock.unlock()
        sess?.finishTasksAndInvalidate()
        cont?.resume(with: result)
    }
}

// MARK: - Sidebar Notice & Native Update Sheet

/// "New version available" above Settings.
struct UpdateNotice: View {
    @ObservedObject private var center = UpdateCenter.shared

    var body: some View {
        if let version = center.available {
            Button {
                center.checkNow()
            } label: {
                HStack(spacing: RX.Space.s2) {
                    Image(rx: "arrow.down.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.rxAccent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("New version available")
                            .font(.rxBodyStrong)
                            .foregroundStyle(.rxInk)
                            .fixedSize()
                        Text("Tamio \(version)")
                            .font(.rxHelp)
                            .foregroundStyle(.rxInkSecondary)
                            .fixedSize()
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, RX.Space.s3)
                .padding(.vertical, RX.Space.s2)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.rxAccentFill)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(String(localized: "Show what is new and update"))
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}

struct MacUpdateSheet: View {
    @ObservedObject private var center = UpdateCenter.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetScaffold("Software Update") {
            content
                .frame(width: 520)
        } footer: {
            footerButtons
        }
    }

    @ViewBuilder
    private var content: some View {
        switch center.state {
        case .idle, .checking:
            VStack(spacing: RX.Space.s4) {
                ProgressView()
                    .controlSize(.large)
                Text("Checking GitHub Releases for updates…")
                    .font(.rxBodyStrong)
                    .foregroundStyle(.rxInk)
                Text("Current version: Tamio \(UpdateCenter.currentVersion)")
                    .font(.rxHelp)
                    .foregroundStyle(.rxInkSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, RX.Space.s6)

        case .upToDate:
            VStack(spacing: RX.Space.s3) {
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.rxSuccess)
                Text("You’re up to date")
                    .font(.rxSectionTitle)
                    .foregroundStyle(.rxInk)
                Text("Tamio \(UpdateCenter.currentVersion) is the latest available release.")
                    .font(.rxBody)
                    .foregroundStyle(.rxInkSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, RX.Space.s6)

        case let .available(release):
            releaseDetails(release) {
                EmptyView()
            }

        case let .downloading(release, progress, received, total):
            releaseDetails(release) {
                VStack(alignment: .leading, spacing: RX.Space.s2) {
                    ProgressView(value: progress)
                    HStack {
                        Text("Downloading \(release.assetName)…")
                            .font(.rxHelp)
                            .foregroundStyle(.rxInkSecondary)
                        Spacer()
                        Text("\(RXFormat.bytes(Double(received))) / \(RXFormat.bytes(Double(total)))")
                            .font(.rxHelp.monospacedDigit())
                            .foregroundStyle(.rxInkSecondary)
                    }
                }
                .padding(.top, RX.Space.s2)
            }

        case let .installing(release, step):
            releaseDetails(release) {
                HStack(spacing: RX.Space.s2) {
                    ProgressView()
                        .controlSize(.small)
                    Text(step)
                        .font(.rxHelp)
                        .foregroundStyle(.rxInkSecondary)
                }
                .padding(.top, RX.Space.s2)
            }

        case let .readyToRelaunch(release, _):
            releaseDetails(release) {
                HStack(spacing: RX.Space.s2) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.rxSuccess)
                    Text("Ready to install into \(center.installDestinationURL().path) and relaunch.")
                        .font(.rxHelp)
                        .foregroundStyle(.rxInkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, RX.Space.s2)
            }

        case let .failed(message):
            VStack(spacing: RX.Space.s3) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 36))
                    .foregroundStyle(.rxWarning)
                Text("Update failed")
                    .font(.rxSectionTitle)
                    .foregroundStyle(.rxInk)
                Text(message)
                    .font(.rxBody)
                    .foregroundStyle(.rxInkSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, RX.Space.s6)
        }
    }

    private func releaseDetails<Status: View>(
        _ release: UpdateCenter.ReleaseInfo,
        @ViewBuilder status: () -> Status
    ) -> some View {
        VStack(alignment: .leading, spacing: RX.Space.s3) {
            HStack(alignment: .center, spacing: RX.Space.s3) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 48, height: 48)
                VStack(alignment: .leading, spacing: 3) {
                    Text(release.title)
                        .font(.rxSectionTitle)
                        .foregroundStyle(.rxInk)
                    HStack(spacing: RX.Space.s2) {
                        Text("v\(UpdateCenter.currentVersion) → v\(release.version)")
                            .font(.rxBody.monospacedDigit())
                            .foregroundStyle(.rxAccent)
                        if release.assetSize > 0 {
                            Text("· \(RXFormat.bytes(Double(release.assetSize)))")
                                .font(.rxHelp.monospacedDigit())
                                .foregroundStyle(.rxInkSecondary)
                        }
                        if let date = release.publishedAt {
                            Text("· \(RXFormat.relative(date))")
                                .font(.rxHelp)
                                .foregroundStyle(.rxInkSecondary)
                        }
                    }
                }
                Spacer()
            }

            if !release.notes.isEmpty {
                ScrollView {
                    Text(release.notes)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.rxInkSecondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(RX.Space.s3)
                }
                .frame(height: 220)
                .background(
                    RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                        .fill(Color.rxSurfaceSunken)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: RX.Radius.lg, style: .continuous)
                        .strokeBorder(Color.rxHairline, lineWidth: 1)
                )
            }

            status()
        }
    }

    @ViewBuilder
    private var footerButtons: some View {
        switch center.state {
        case .checking:
            Button("Cancel") {
                center.cancelActiveOperation()
                dismiss()
            }
            .buttonStyle(.rx)
            Spacer()

        case .idle, .upToDate:
            Link(destination: UpdateCenter.releasesPageURL) {
                Text("View Releases on GitHub")
            }
            .buttonStyle(.rx)
            Spacer()
            Button("Done") { dismiss() }
                .buttonStyle(.rxPrimary)
                .keyboardShortcut(.defaultAction)

        case let .available(release):
            Button("Skip This Version") {
                center.skipVersion(release.version)
            }
            .buttonStyle(.rx)
            Link(destination: release.htmlURL) {
                Text("Open on GitHub")
            }
            .buttonStyle(.rx)
            Spacer()
            Button("Later") { dismiss() }
                .buttonStyle(.rx)
            Button("Download & Install") {
                center.downloadAndInstall(release)
            }
            .buttonStyle(.rxPrimary)
            .keyboardShortcut(.defaultAction)

        case .downloading, .installing:
            Button("Cancel") {
                center.cancelActiveOperation()
            }
            .buttonStyle(.rx)
            Spacer()

        case let .readyToRelaunch(release, stagedAppURL):
            Button("Later") { dismiss() }
                .buttonStyle(.rx)
            Spacer()
            Button("Install & Relaunch") {
                center.installAndRelaunch(release, stagedAppURL: stagedAppURL)
            }
            .buttonStyle(.rxPrimary)
            .keyboardShortcut(.defaultAction)

        case .failed:
            Link(destination: UpdateCenter.releasesPageURL) {
                Text("Open Releases Page")
            }
            .buttonStyle(.rx)
            Spacer()
            Button("Close") { dismiss() }
                .buttonStyle(.rx)
            Button("Retry") {
                center.checkNow()
            }
            .buttonStyle(.rxPrimary)
        }
    }
}
