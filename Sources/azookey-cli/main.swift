import Foundation
import AzooKeyCore

private func logError(_ message: String) {
    if let data = "[azookey-cli] \(message)\n".data(using: .utf8) {
        FileHandle.standardError.write(data)
    }
}

@main
struct AzooKeyCLI {
    @MainActor
    static func main() {
        let converter = AzooKeyConverter()
        let handler = AzooKeyRequestHandler(converter: converter)

        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                continue
            }
            do {
                let outputLine = try handler.handleLine(trimmed)
                print(outputLine)
            } catch let error as AzooKeyRequestHandler.HandleError {
                switch error {
                case .inputInvalidUTF8:
                    logError("input line is not valid UTF-8")
                case .outputInvalidUTF8:
                    logError("output line is not valid UTF-8")
                case .decodeFailed(let inner):
                    logError("failed to decode input JSON: \(inner)")
                case .encodeFailed(let inner):
                    logError("failed to encode output JSON: \(inner)")
                }
            } catch {
                logError("unexpected error: \(error)")
            }
        }
    }
}
