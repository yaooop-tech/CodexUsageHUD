import AppKit
import Foundation
import OSLog
import Security

enum CodexClientError: LocalizedError {
    case codexExecutableNotFound
    case processNotRunning
    case invalidResponse
    case serverError(String)
    case timeout

    var errorDescription: String? {
        switch self {
        case .codexExecutableNotFound:
            return "Codex executable was not found."
        case .processNotRunning:
            return "Codex app-server is not running."
        case .invalidResponse:
            return "Codex app-server returned an unreadable response."
        case .serverError(let message):
            return message
        case .timeout:
            return "Codex app-server did not respond in time."
        }
    }
}

final class CodexAppServerClient: @unchecked Sendable {
    static let shared = CodexAppServerClient()

    /// Keep this on the current CLI spelling. Older Codex CLIs accepted
    /// `untrusted`, but current releases only accept `on-request` or `never`.
    static let appServerArguments = ["-s", "read-only", "-a", "never", "app-server", "--listen", "stdio://"]

    private let queue = DispatchQueue(label: "CodexUsageHUD.CodexAppServerClient")
    private let logger = Logger(subsystem: AppMetadata.bundleIdentifier, category: "app-server")
    private var process: Process?
    private var inputHandle: FileHandle?
    private var outputBuffer = Data()
    private var nextId = 1
    private var initialized = false
    private var pending: [Int: PendingRequest] = [:]

    private init() {}

    /// Starts and initializes the shared app-server before callers fan out
    /// independent requests. This avoids multiple cold-start requests racing to
    /// send `initialize` on the same stdio connection.
    func prepare() async throws {
        try await ensureInitialized(unless: false)
    }

    func request<T: Decodable>(_ method: String, params: Any? = nil, as type: T.Type = T.self) async throws -> T {
        try await ensureInitialized(unless: method == "initialize")
        let data = try await send(method: method, params: params)
        return try JSONDecoder().decode(T.self, from: data)
    }

    func stop() {
        queue.sync { disconnect(CodexClientError.processNotRunning) }
    }

    private func ensureInitialized(unless skip: Bool) async throws {
        try startIfNeeded()
        guard !skip else {
            return
        }

        let shouldInitialize = queue.sync { !initialized }
        guard shouldInitialize else {
            return
        }

        let params: [String: Any] = [
            "clientInfo": [
                "name": "codex-usage-hud",
                "title": "Codex Usage HUD",
                "version": AppMetadata.version
            ],
            "capabilities": [
                "experimentalApi": true,
                "requestAttestation": false,
                "optOutNotificationMethods": []
            ]
        ]

        let _: Data = try await send(method: "initialize", params: params)
        try sendNotification(method: "initialized")
        queue.sync {
            initialized = true
        }
    }

    private func startIfNeeded() throws {
        try queue.sync {
            if let process, process.isRunning {
                return
            }
            if process != nil { disconnect(CodexClientError.processNotRunning) }

            guard let executable = findCodexExecutable() else {
                logger.error("Codex executable was not found")
                throw CodexClientError.codexExecutableNotFound
            }

            logger.info("Starting Codex app-server")

            let process = Process()
            process.executableURL = executable
            process.arguments = Self.appServerArguments

            let input = Pipe()
            let output = Pipe()
            let error = Pipe()
            process.standardInput = input
            process.standardOutput = output
            process.standardError = error

            output.fileHandleForReading.readabilityHandler = { [weak self, weak process] handle in
                guard let client = self else {
                    return
                }
                let data = handle.availableData
                guard !data.isEmpty else {
                    handle.readabilityHandler = nil
                    return
                }
                client.queue.async { [client, weak process] in
                    guard let process, process === client.process else { return }
                    client.handleOutput(data)
                }
            }

            error.fileHandleForReading.readabilityHandler = { handle in
                if handle.availableData.isEmpty { handle.readabilityHandler = nil }
            }

            process.terminationHandler = { [weak self] ended in
                guard let client = self else {
                    return
                }
                client.queue.async { [client] in
                    guard ended === client.process else { return }
                    client.logger.error("Codex app-server process terminated")
                    client.disconnect(CodexClientError.processNotRunning)
                }
            }

            do {
                try process.run()
            } catch let failure {
                output.fileHandleForReading.readabilityHandler = nil
                error.fileHandleForReading.readabilityHandler = nil
                throw failure
            }
            logger.info("Codex app-server started")
            self.process = process
            self.inputHandle = input.fileHandleForWriting
        }
    }

    private func send(method: String, params: Any?) async throws -> Data {
        try startIfNeeded()

        let id = queue.sync { () -> Int in
            let id = nextId
            nextId += 1
            return id
        }

        let requestData = try Self.encodedMessage(method: method, id: id, params: params)

        let timeout: TimeInterval = method == "initialize" ? 8 : 3
        return try await withCheckedThrowingContinuation { continuation in
            let request = PendingRequest(continuation)

            queue.async {
                guard let inputHandle = self.inputHandle else {
                    request.complete(.failure(CodexClientError.processNotRunning))
                    return
                }

                self.pending[id] = request
                inputHandle.write(requestData)
            }

            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { [weak self, request] in
                guard let client = self else {
                    return
                }
                client.queue.async { [client, request] in
                    guard let storedRequest = client.pending.removeValue(forKey: id), storedRequest === request else {
                        return
                    }
                    request.complete(.failure(CodexClientError.timeout))
                    client.disconnect(CodexClientError.timeout)
                }
            }
        }
    }

    private func sendNotification(method: String, params: Any? = nil) throws {
        try startIfNeeded()
        let notificationData = try Self.encodedMessage(method: method, params: params)
        try queue.sync {
            guard let inputHandle else {
                throw CodexClientError.processNotRunning
            }
            inputHandle.write(notificationData)
        }
    }

    /// Codex app-server uses JSONL messages and omits the JSON-RPC version
    /// header on the wire. A missing id represents a notification.
    static func encodedMessage(method: String, id: Int? = nil, params: Any? = nil) throws -> Data {
        var payload: [String: Any] = ["method": method]
        if let id {
            payload["id"] = id
        }
        if let params {
            payload["params"] = params
        }
        var data = try JSONSerialization.data(withJSONObject: payload, options: [])
        data.append(0x0A)
        return data
    }

    private func disconnect(_ error: Error) {
        (process?.standardOutput as? Pipe)?.fileHandleForReading.readabilityHandler = nil
        (process?.standardError as? Pipe)?.fileHandleForReading.readabilityHandler = nil
        inputHandle?.closeFile()
        inputHandle = nil
        if let process, process.isRunning { process.terminate() }
        process = nil
        initialized = false
        outputBuffer.removeAll(keepingCapacity: true)
        failAll(error)
    }

    private func handleOutput(_ data: Data) {
        outputBuffer.append(data)
        while let newlineRange = outputBuffer.firstRange(of: Data([0x0A])) {
            let lineData = outputBuffer.subdata(in: outputBuffer.startIndex..<newlineRange.lowerBound)
            outputBuffer.removeSubrange(outputBuffer.startIndex...newlineRange.lowerBound)
            handleLine(lineData)
        }
    }

    private func handleLine(_ data: Data) {
        guard !data.isEmpty,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = object["id"] as? Int else {
            return
        }

        let request = pending.removeValue(forKey: id)
        guard let request else {
            return
        }

        if let error = object["error"] as? [String: Any] {
            let message = error["message"] as? String ?? "Codex app-server returned an error."
            request.complete(.failure(CodexClientError.serverError(message)))
            return
        }

        guard let result = object["result"],
              JSONSerialization.isValidJSONObject(result),
              let resultData = try? JSONSerialization.data(withJSONObject: result, options: []) else {
            request.complete(.failure(CodexClientError.invalidResponse))
            return
        }

        request.complete(.success(resultData))
    }

    private func failAll(_ error: Error) {
        let requests = Array(pending.values)
        pending.removeAll()
        for request in requests {
            request.complete(.failure(error))
        }
    }

    private func findCodexExecutable() -> URL? {
        CodexExecutableLocator.locate()
    }

    private final class PendingRequest: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Data, Error>?
        private var completed = false

        init(_ continuation: CheckedContinuation<Data, Error>) {
            self.continuation = continuation
        }

        func complete(_ result: Result<Data, Error>) {
            lock.lock()
            guard !completed else {
                lock.unlock()
                return
            }
            completed = true
            let continuation = continuation
            self.continuation = nil
            lock.unlock()

            continuation?.resume(with: result)
        }
    }
}

enum CodexExecutableLocator {
    static func bundledPaths(for appBundleURL: URL) -> [URL] {
        [
            "Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            "Contents/Resources/codex-cli/bin/codex",
            "Contents/Resources/codex"
        ].map { appBundleURL.appendingPathComponent($0) }
    }

    static func firstExecutable(
        in candidates: [URL],
        fileManager: FileManager = .default,
        validate: (URL) -> Bool = { _ in true }
    ) -> URL? {
        var seen = Set<String>()
        return candidates.first { candidate in
            seen.insert(candidate.path).inserted
                && fileManager.isExecutableFile(atPath: candidate.path)
                && validate(candidate)
        }
    }

    // Launch Services searches outside /Applications. Check the actual bundled
    // executable on server startup, off the UI thread, without network access.
    static func isOpenAIBinary(_ url: URL) -> Bool {
        let identity = #"anchor apple generic and certificate leaf[subject.OU] = "2DC432GLL2""#
        var requirement: SecRequirement?
        var code: SecStaticCode?
        guard SecRequirementCreateWithString(identity as CFString, [], &requirement) == errSecSuccess,
              let requirement,
              SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess,
              let code else { return false }
        return SecStaticCodeCheckValidity(code, .noNetworkAccess, requirement) == errSecSuccess
    }

    static func locate(
        workspace: NSWorkspace = .shared,
        fileManager: FileManager = .default
    ) -> URL? {
        let installedApps = ["com.openai.codex", "com.openai.chat"]
            .compactMap { workspace.urlForApplication(withBundleIdentifier: $0) }
        let fixedApps = ["/Applications/ChatGPT.app", "/Applications/Codex.app"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) }
        let bundled = (installedApps + fixedApps).flatMap(bundledPaths(for:))
        if let cli = firstExecutable(in: bundled, fileManager: fileManager, validate: isOpenAIBinary) {
            return cli
        }
        // Standalone installations can be Homebrew or npm shims.
        let standalone = [
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
            "/usr/bin/codex"
        ].map { URL(fileURLWithPath: $0) }
        return firstExecutable(in: standalone, fileManager: fileManager)
    }
}
