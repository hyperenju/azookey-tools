import Foundation
import AzooKeyCore

#if os(Linux)
import Glibc
#else
import Darwin
#endif

private func logError(_ message: String) {
    if let data = "[azookeyd] \(message)\n".data(using: .utf8) {
        FileHandle.standardError.write(data)
    }
}

private func socketPath() -> String {
    let env = ProcessInfo.processInfo.environment["AZOOKEYD_SOCKET"]?.trimmingCharacters(in: .whitespacesAndNewlines)
    if let env, !env.isEmpty {
        return env
    }
    return "/tmp/azookeyd.sock"
}

private let maxBodySize = 1_048_576

private func readExact(fd: Int32, count: Int) -> Data? {
    var buffer = [UInt8](repeating: 0, count: count)
    var offset = 0
    while offset < count {
        let readCount = buffer.withUnsafeMutableBytes { raw in
            read(fd, raw.baseAddress!.advanced(by: offset), count - offset)
        }
        if readCount <= 0 {
            return nil
        }
        offset += readCount
    }
    return Data(buffer)
}

private func writeAll(fd: Int32, data: Data) -> Bool {
    var offset = 0
    let total = data.count
    return data.withUnsafeBytes { raw in
        while offset < total {
            let written = write(fd, raw.baseAddress!.advanced(by: offset), total - offset)
            if written <= 0 {
                return false
            }
            offset += written
        }
        return true
    }
}

@MainActor
private func handleClient(fd: Int32, handler: AzooKeyRequestHandler, encoder: JSONEncoder) {
    guard let lengthData = readExact(fd: fd, count: 4) else {
        return
    }
    var lengthLE: UInt32 = 0
    withUnsafeMutableBytes(of: &lengthLE) { raw in
        _ = lengthData.copyBytes(to: raw)
    }
    let bodyLength = Int(UInt32(littleEndian: lengthLE))
    if bodyLength <= 0 || bodyLength > maxBodySize {
        logError("invalid body length: \(bodyLength)")
        return
    }
    guard let bodyData = readExact(fd: fd, count: bodyLength) else {
        logError("failed to read request body")
        return
    }

    let outData: Data
    do {
        outData = try handler.handle(bodyData)
    } catch let error as AzooKeyRequestHandler.HandleError {
        logError("failed to handle request: \(error)")
        guard let fallback = try? encoder.encode(OutputLine.empty()) else {
            logError("failed to encode fallback response JSON")
            return
        }
        outData = fallback
    } catch {
        logError("unexpected error: \(error)")
        guard let fallback = try? encoder.encode(OutputLine.empty()) else {
            logError("failed to encode fallback response JSON")
            return
        }
        outData = fallback
    }
    var outLengthLE = UInt32(outData.count).littleEndian
    let lengthBytes = withUnsafeBytes(of: &outLengthLE) { Data($0) }
    if !writeAll(fd: fd, data: lengthBytes) {
        logError("failed to write response length")
        return
    }
    if !writeAll(fd: fd, data: outData) {
        logError("failed to write response body")
        return
    }
}

@main
struct AzooKeyDaemon {
    @MainActor
    static func main() {
        // Use AzooKeyCore to share conversion logic and keep dictionaries and Zenzai loaded.
        let converter = AzooKeyConverter()
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        let handler = AzooKeyRequestHandler(converter: converter, decoder: decoder, encoder: encoder)

        let path = socketPath()

        while true {
            #if os(Linux)
            let sockType = Int32(SOCK_STREAM.rawValue)
            #else
            let sockType = Int32(SOCK_STREAM)
            #endif
            let serverFd = socket(AF_UNIX, sockType, 0)
            if serverFd < 0 {
                logError("failed to create socket")
                sleep(1)
                continue
            }
            defer { close(serverFd) }

            if unlink(path) != 0 && errno != ENOENT {
                logError("failed to unlink existing socket at \(path)")
            }

            var addr = sockaddr_un()
            addr.sun_family = sa_family_t(AF_UNIX)
            let maxPathLength = MemoryLayout.size(ofValue: addr.sun_path)
            let pathBytes = Array(path.utf8)
            if pathBytes.count >= maxPathLength {
                logError("socket path too long: \(path)")
                sleep(1)
                continue
            }
            withUnsafeMutablePointer(to: &addr.sun_path) { sunPathPtr in
                sunPathPtr.withMemoryRebound(to: UInt8.self, capacity: maxPathLength) { buffer in
                    pathBytes.withUnsafeBytes { bytes in
                        if let base = bytes.baseAddress {
                            memcpy(buffer, base, bytes.count)
                        }
                    }
                }
            }

            let bindResult = withUnsafePointer(to: &addr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    bind(serverFd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            if bindResult != 0 {
                logError("failed to bind socket at \(path)")
                sleep(1)
                continue
            }

            if listen(serverFd, SOMAXCONN) != 0 {
                logError("failed to listen on socket")
                sleep(1)
                continue
            }

            while true {
                let clientFd = accept(serverFd, nil, nil)
                if clientFd < 0 {
                    logError("accept failed")
                    continue
                }
                handleClient(fd: clientFd, handler: handler, encoder: encoder)
                close(clientFd)
            }
        }
    }
}
