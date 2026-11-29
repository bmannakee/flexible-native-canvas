import Foundation
import Darwin

/// Ultra-low-latency Unix Domain Socket server that lets CLI tools and MCP coding agents
/// manipulate the live running Blueprint canvas instantaneously.
public final class IPCServer: @unchecked Sendable {
    public typealias RequestHandler = @Sendable (IPCRequest) async -> IPCResponse

    public let socketPath: String
    private var serverFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private let queue = DispatchQueue(label: "com.blueprint.ipc.server", qos: .userInteractive)
    private let handler: RequestHandler

    public init(socketPath: String = BlueprintIPCConstants.defaultSocketPath, handler: @escaping RequestHandler) {
        self.socketPath = socketPath
        self.handler = handler
    }

    public func start() throws {
        stop()

        // Remove stale socket file if present
        unlink(socketPath)

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }

        var addr = sockaddr_un()
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        let bytes = Array(socketPath.utf8)
        guard bytes.count < maxLen else {
            Darwin.close(fd)
            throw NSError(domain: "BlueprintIPC", code: 1, userInfo: [NSLocalizedDescriptionKey: "Socket path too long"])
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dst in
                for (i, b) in bytes.enumerated() {
                    dst[i] = CChar(bitPattern: b)
                }
                dst[bytes.count] = 0
            }
        }

        let bindRes = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.bind(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindRes == 0 else {
            let err = Int(errno)
            Darwin.close(fd)
            throw NSError(domain: NSPOSIXErrorDomain, code: err)
        }

        guard Darwin.listen(fd, 32) == 0 else {
            let err = Int(errno)
            Darwin.close(fd)
            throw NSError(domain: NSPOSIXErrorDomain, code: err)
        }

        // Set non-blocking for accept loop
        let flags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        self.serverFD = fd

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.acceptPendingConnections()
        }
        source.setCancelHandler {
            Darwin.close(fd)
        }
        self.acceptSource = source
        source.resume()
    }

    public func stop() {
        if let src = acceptSource {
            src.cancel()
            acceptSource = nil
        }
        serverFD = -1
        unlink(socketPath)
    }

    deinit {
        stop()
    }

    private func acceptPendingConnections() {
        while serverFD >= 0 {
            var clientAddr = sockaddr_un()
            var len = socklen_t(MemoryLayout<sockaddr_un>.size)
            let clientFD = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                    Darwin.accept(serverFD, sa, &len)
                }
            }
            if clientFD < 0 {
                break
            }
            // On Darwin/macOS, accept() inherits O_NONBLOCK from the listening socket.
            // Switch accepted client socket back to blocking mode for reliable request framing.
            let cFlags = fcntl(clientFD, F_GETFL, 0)
            _ = fcntl(clientFD, F_SETFL, cFlags & ~O_NONBLOCK)
            let handlerRef = self.handler
            DispatchQueue.global(qos: .userInteractive).async {
                Self.handleClient(fd: clientFD, handler: handlerRef)
            }
        }
    }

    private static func handleClient(fd: Int32, handler: @escaping RequestHandler) {
        // Disable SIGPIPE on this client socket
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

        var buffer = Data()
        var chunk = [UInt8](repeating: 0, count: 16384)

        while true {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n <= 0 { break }
            buffer.append(chunk, count: n)

            while let newlineIdx = buffer.firstIndex(of: 0x0A) {
                let lineData = Data(buffer[..<newlineIdx])
                buffer.removeSubrange(...newlineIdx)
                guard !lineData.isEmpty else { continue }

                let response: IPCResponse
                do {
                    let req = try JSONDecoder().decode(IPCRequest.self, from: lineData)
                    let sem = DispatchSemaphore(value: 0)
                    let box = ResponseBox()
                    Task {
                        box.value = await handler(req)
                        sem.signal()
                    }
                    sem.wait()
                    response = box.value ?? IPCResponse(id: req.id, ok: false, error: "Internal handler error")
                } catch {
                    response = IPCResponse(id: "", ok: false, error: "Invalid request JSON: \(error.localizedDescription)")
                }

                if var out = try? JSONEncoder().encode(response) {
                    out.append(0x0A)
                    _ = writeAll(fd: fd, data: out)
                }
            }
        }
        Darwin.close(fd)
    }

    private static func writeAll(fd: Int32, data: Data) -> Bool {
        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return false }
            var total = 0
            while total < data.count {
                let written = Darwin.write(fd, base.advanced(by: total), data.count - total)
                if written <= 0 { return false }
                total += written
            }
            return true
        }
    }

    private final class ResponseBox: @unchecked Sendable {
        var value: IPCResponse?
    }
}
