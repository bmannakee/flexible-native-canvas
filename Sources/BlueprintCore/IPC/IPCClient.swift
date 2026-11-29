import Foundation
import Darwin

public enum IPCClientError: Error, LocalizedError {
    case notConnected(String)
    case writeFailed
    case readFailed
    case invalidResponse(String)

    public var errorDescription: String? {
        switch self {
        case .notConnected(let path):
            return "Could not connect to running Blueprint app at \(path). Launch BlueprintApp first or pass --file."
        case .writeFailed: return "Failed to send request over IPC socket."
        case .readFailed: return "Failed to read response from IPC socket."
        case .invalidResponse(let msg): return "Invalid IPC response: \(msg)"
        }
    }
}

public struct IPCClient: Sendable {
    public let socketPath: String

    public init(socketPath: String = BlueprintIPCConstants.defaultSocketPath) {
        self.socketPath = socketPath
    }

    public func isServerReachable() -> Bool {
        guard let resp = try? send(IPCRequest(command: .ping)) else { return false }
        return resp.ok
    }

    public func send(_ request: IPCRequest) throws -> IPCResponse {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw IPCClientError.notConnected(socketPath)
        }
        defer { Darwin.close(fd) }

        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))

        // Set reasonable timeout (10s) so CLI/MCP never hangs forever
        var tv = timeval(tv_sec: 10, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        addr.sun_family = sa_family_t(AF_UNIX)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path)
        let bytes = Array(socketPath.utf8)
        guard bytes.count < maxLen else {
            throw IPCClientError.notConnected(socketPath)
        }
        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: CChar.self, capacity: maxLen) { dst in
                for (i, b) in bytes.enumerated() {
                    dst[i] = CChar(bitPattern: b)
                }
                dst[bytes.count] = 0
            }
        }

        let res = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sa in
                Darwin.connect(fd, sa, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard res == 0 else {
            let errMsg = String(cString: strerror(errno))
            throw IPCClientError.notConnected("\(socketPath) (\(errMsg))")
        }

        var payload = try JSONEncoder().encode(request)
        payload.append(0x0A)

        let wrote = payload.withUnsafeBytes { rawBuf -> Bool in
            guard let base = rawBuf.baseAddress else { return false }
            var total = 0
            while total < payload.count {
                let w = Darwin.write(fd, base.advanced(by: total), payload.count - total)
                if w <= 0 { return false }
                total += w
            }
            return true
        }
        guard wrote else { throw IPCClientError.writeFailed }

        var responseBuf = Data()
        var chunk = [UInt8](repeating: 0, count: 16384)
        while true {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n <= 0 { break }
            responseBuf.append(chunk, count: n)
            if let nl = responseBuf.firstIndex(of: 0x0A) {
                let line = Data(responseBuf[..<nl])
                do {
                    return try JSONDecoder().decode(IPCResponse.self, from: line)
                } catch {
                    throw IPCClientError.invalidResponse(error.localizedDescription)
                }
            }
        }
        throw IPCClientError.readFailed
    }
}
