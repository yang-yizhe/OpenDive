import Darwin
import Foundation

struct MockHTTPRequest: Sendable {
    let method: String
    let path: String
    let headers: [String: String]
    let body: String

    var jsonBody: [String: Any] {
        guard let data = body.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return [:]
        }
        return object
    }
}

struct MockHTTPResponse: Sendable {
    var statusCode: Int = 200
    var contentType: String = "application/json"
    var chunks: [String] = []
    var chunkDelayMilliseconds: Int = 0

    static func json(_ body: String, statusCode: Int = 200) -> MockHTTPResponse {
        MockHTTPResponse(statusCode: statusCode, contentType: "application/json", chunks: [body])
    }

    static func sse(_ chunks: [String], delayMilliseconds: Int = 15) -> MockHTTPResponse {
        MockHTTPResponse(
            statusCode: 200,
            contentType: "text/event-stream",
            chunks: chunks,
            chunkDelayMilliseconds: delayMilliseconds
        )
    }
}

/// Minimal loopback HTTP server used by the self-test. Supports one request per
/// connection, optional SSE chunk delays and a custom handler.
final class MockHTTPServer: @unchecked Sendable {
    private let lock = NSLock()
    private var listenFD: Int32 = -1
    private var clientFDs: Set<Int32> = []
    private var stopped = false
    private let handler: @Sendable (MockHTTPRequest) -> MockHTTPResponse
    let port: UInt16

    init(handler: @escaping @Sendable (MockHTTPRequest) -> MockHTTPResponse) throws {
        self.handler = handler
        signal(SIGPIPE, SIG_IGN)

        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw NSError(domain: "MockHTTPServer", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "socket() failed"])
        }

        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = 0
        address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))

        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                Darwin.bind(fd, sockaddrPointer, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else {
            let code = errno
            close(fd)
            throw NSError(domain: "MockHTTPServer", code: Int(code), userInfo: [NSLocalizedDescriptionKey: "bind() failed"])
        }
        guard listen(fd, 16) == 0 else {
            let code = errno
            close(fd)
            throw NSError(domain: "MockHTTPServer", code: Int(code), userInfo: [NSLocalizedDescriptionKey: "listen() failed"])
        }

        var bound = sockaddr_in()
        var boundLength = socklen_t(MemoryLayout<sockaddr_in>.size)
        let nameResult = withUnsafeMutablePointer(to: &bound) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                getsockname(fd, sockaddrPointer, &boundLength)
            }
        }
        guard nameResult == 0 else {
            close(fd)
            throw NSError(domain: "MockHTTPServer", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "getsockname() failed"])
        }

        listenFD = fd
        port = UInt16(bigEndian: bound.sin_port)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.acceptLoop()
        }
    }

    deinit {
        stop()
    }

    var baseURL: String {
        "http://127.0.0.1:\(port)"
    }

    func stop() {
        lock.lock()
        if stopped {
            lock.unlock()
            return
        }
        stopped = true
        let listening = listenFD
        listenFD = -1
        let clients = Array(clientFDs)
        clientFDs.removeAll()
        lock.unlock()

        if listening >= 0 {
            close(listening)
        }
        for client in clients {
            close(client)
        }
    }

    private func acceptLoop() {
        while true {
            var address = sockaddr_in()
            var addressLength = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFD = withUnsafeMutablePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockaddrPointer in
                    Darwin.accept(listenFD, sockaddrPointer, &addressLength)
                }
            }
            guard clientFD >= 0 else {
                lock.lock()
                let isStopped = stopped
                lock.unlock()
                if isStopped { return }
                continue
            }
            lock.lock()
            if stopped {
                lock.unlock()
                close(clientFD)
                return
            }
            clientFDs.insert(clientFD)
            lock.unlock()
            handleConnection(clientFD)
        }
    }

    private func handleConnection(_ fd: Int32) {
        defer {
            lock.lock()
            clientFDs.remove(fd)
            lock.unlock()
            close(fd)
        }

        guard let request = readRequest(fd) else { return }
        let response = handler(request)
        let isSSE = response.contentType.contains("text/event-stream")
        var header = "HTTP/1.1 \(response.statusCode) \(Self.reason(for: response.statusCode))\r\n"
        header += "Content-Type: \(response.contentType)\r\n"
        header += "Cache-Control: no-cache\r\n"
        header += "Connection: close\r\n"
        if !isSSE {
            let body = response.chunks.joined()
            header += "Content-Length: \(body.utf8.count)\r\n"
        }
        header += "\r\n"

        guard sendAll(fd, Data(header.utf8)) else { return }
        for chunk in response.chunks {
            if response.chunkDelayMilliseconds > 0 {
                usleep(UInt32(response.chunkDelayMilliseconds) * 1000)
            }
            guard sendAll(fd, Data(chunk.utf8)) else { return }
        }
    }

    private func readRequest(_ fd: Int32) -> MockHTTPRequest? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        let separator = Data([13, 10, 13, 10])

        while data.range(of: separator) == nil {
            let count = recv(fd, &buffer, buffer.count, 0)
            guard count > 0 else { return nil }
            data.append(contentsOf: buffer[0..<count])
            if data.count > 2_000_000 { return nil }
        }
        guard let headerRange = data.range(of: separator) else { return nil }
        let headerData = data.subdata(in: 0..<headerRange.lowerBound)
        guard let headerText = String(data: headerData, encoding: .utf8) else { return nil }
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        let method = String(parts[0])
        let path = String(parts[1])

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            headers[name] = value
        }

        let contentLength = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = headerRange.upperBound
        while data.count < bodyStart + contentLength {
            let count = recv(fd, &buffer, buffer.count, 0)
            guard count > 0 else { break }
            data.append(contentsOf: buffer[0..<count])
        }
        let body: String
        if data.count >= bodyStart && contentLength > 0 {
            let bodyData = data.subdata(in: bodyStart..<min(data.count, bodyStart + contentLength))
            body = String(decoding: bodyData, as: UTF8.self)
        } else {
            body = ""
        }
        return MockHTTPRequest(method: method, path: path, headers: headers, body: body)
    }

    private func sendAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.bindMemory(to: UInt8.self).baseAddress else { return true }
            var sent = 0
            while sent < data.count {
                let result = send(fd, base + sent, data.count - sent, 0)
                if result <= 0 {
                    return false
                }
                sent += result
            }
            return true
        }
    }

    private static func reason(for statusCode: Int) -> String {
        switch statusCode {
        case 200: return "OK"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 500: return "Internal Server Error"
        default: return "Response"
        }
    }
}
