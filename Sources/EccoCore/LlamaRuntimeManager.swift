import Darwin
import Foundation

public enum RuntimeError: LocalizedError {
    case binaryNotFound
    case launchFailed(String)
    case healthTimeout(String)

    public var errorDescription: String? {
        switch self {
        case .binaryNotFound:
            return "Ecco's built-in AI engine could not be found in the app bundle."
        case .launchFailed(let msg):
            return "Could not start the local AI engine: \(msg)"
        case .healthTimeout(let detail):
            return "The local AI engine took too long to become ready.\(detail.isEmpty ? "" : "\n\(detail)")"
        }
    }
}

public final class LlamaRuntimeManager {
    private let lock = NSLock()
    private var process: Process?
    private var activePort: UInt16?
    private var activeModelPath: String?
    private var stderrTail: String = ""

    public init() {}

    deinit {
        stop()
    }

    public var currentPort: UInt16? {
        lock.lock()
        defer { lock.unlock() }
        return activePort
    }

    public var currentModelPath: String? {
        lock.lock()
        defer { lock.unlock() }
        return activeModelPath
    }

    public static func locateRuntimeBinary() -> URL? {
        let fm = FileManager.default
        if let env = ProcessInfo.processInfo.environment["ECCO_LLAMA_SERVER"],
           !env.isEmpty,
           fm.isExecutableFile(atPath: env) {
            return URL(fileURLWithPath: env)
        }

        var candidates: [URL] = []
        if let resURL = Bundle.main.resourceURL {
            candidates.append(resURL.appendingPathComponent("runtime/llama-server"))
        }
        if let exeURL = Bundle.main.executableURL {
            let macOSDir = exeURL.deletingLastPathComponent()
            candidates.append(macOSDir.appendingPathComponent("../Resources/runtime/llama-server").standardizedFileURL)
        }
        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
        candidates.append(cwd.appendingPathComponent("runtime-cache/bin/llama-server"))
        candidates.append(cwd.appendingPathComponent("dist/Ecco.app/Contents/Resources/runtime/llama-server"))

        for url in candidates where fm.isExecutableFile(atPath: url.path) {
            return url
        }
        return nil
    }

    public func ensureRunning(modelURL: URL) async throws -> UInt16 {
        if let existingPort = runningPortIfMatches(modelPath: modelURL.path) {
            if await checkHealth(port: existingPort) {
                return existingPort
            }
        }

        stop()

        guard let serverURL = Self.locateRuntimeBinary() else {
            throw RuntimeError.binaryNotFound
        }
        let port = try Self.findFreeLocalPort()

        let proc = Process()
        proc.executableURL = serverURL
        proc.currentDirectoryURL = serverURL.deletingLastPathComponent()
        proc.arguments = [
            "-m", modelURL.path,
            "--host", "127.0.0.1",
            "--port", String(port),
            "-c", "4096",
            "-ngl", "99",
            "--threads", "4"
        ]

        var env = ProcessInfo.processInfo.environment
        let runtimeDir = serverURL.deletingLastPathComponent().path
        if let existing = env["DYLD_LIBRARY_PATH"], !existing.isEmpty {
            env["DYLD_LIBRARY_PATH"] = "\(runtimeDir):\(existing)"
        } else {
            env["DYLD_LIBRARY_PATH"] = runtimeDir
        }
        proc.environment = env

        let pipe = Pipe()
        proc.standardOutput = Pipe()
        proc.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8) else { return }
            self?.appendStderr(chunk)
        }

        do {
            try proc.run()
        } catch {
            throw RuntimeError.launchFailed(error.localizedDescription)
        }

        setActiveRuntime(process: proc, port: port, modelPath: modelURL.path)

        let deadline = Date().addingTimeInterval(45)
        while Date() < deadline {
            if !proc.isRunning {
                let tail = readStderrTail()
                stop()
                throw RuntimeError.launchFailed(tail.isEmpty ? "Process exited with code \(proc.terminationStatus)." : tail)
            }
            if await checkHealth(port: port) {
                return port
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }

        let tail = readStderrTail()
        stop()
        throw RuntimeError.healthTimeout(tail)
    }

    public func stop() {
        lock.lock()
        let proc = self.process
        self.process = nil
        self.activePort = nil
        self.activeModelPath = nil
        lock.unlock()

        guard let proc else { return }
        if proc.isRunning {
            proc.terminate()
            let deadline = Date().addingTimeInterval(2.0)
            while proc.isRunning && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.05)
            }
            if proc.isRunning {
                kill(proc.processIdentifier, SIGKILL)
            }
        }
    }

    private func setActiveRuntime(process: Process, port: UInt16, modelPath: String) {
        lock.lock()
        self.process = process
        self.activePort = port
        self.activeModelPath = modelPath
        self.stderrTail = ""
        lock.unlock()
    }

    private func runningPortIfMatches(modelPath: String) -> UInt16? {
        lock.lock()
        defer { lock.unlock() }
        guard let proc = process, proc.isRunning, activeModelPath == modelPath else {
            return nil
        }
        return activePort
    }

    private func appendStderr(_ chunk: String) {
        lock.lock()
        defer { lock.unlock() }
        stderrTail.append(chunk)
        if stderrTail.count > 1600 {
            stderrTail = String(stderrTail.suffix(1200))
        }
    }

    private func readStderrTail() -> String {
        lock.lock()
        defer { lock.unlock() }
        return stderrTail.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func checkHealth(port: UInt16) async -> Bool {
        guard let url = URL(string: "http://127.0.0.1:\(port)/health") else { return false }
        var req = URLRequest(url: url)
        req.timeoutInterval = 1.5
        do {
            let (_, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse {
                return http.statusCode == 200
            }
        } catch {
            return false
        }
        return false
    }

    private static func findFreeLocalPort() throws -> UInt16 {
        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw RuntimeError.launchFailed("Could not allocate local socket.")
        }
        defer { Darwin.close(fd) }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindRes = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindRes == 0 else {
            throw RuntimeError.launchFailed("Could not bind local port.")
        }

        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameRes = withUnsafeMutablePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(fd, $0, &len)
            }
        }
        guard nameRes == 0 else {
            throw RuntimeError.launchFailed("Could not read bound port.")
        }
        return UInt16(bigEndian: addr.sin_port)
    }
}
