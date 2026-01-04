import Foundation

@MainActor
public struct AzooKeyRequestHandler {
    public enum HandleError: Error {
        case inputInvalidUTF8
        case outputInvalidUTF8
        case decodeFailed(Error)
        case encodeFailed(Error)
    }

    private let converter: AzooKeyConverter
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder

    public init(
        converter: AzooKeyConverter,
        decoder: JSONDecoder = JSONDecoder(),
        encoder: JSONEncoder = JSONEncoder()
    ) {
        self.converter = converter
        self.decoder = decoder
        self.encoder = encoder
    }

    public func handle(_ data: Data) throws -> Data {
        let input: InputLine
        do {
            input = try decoder.decode(InputLine.self, from: data)
        } catch {
            throw HandleError.decodeFailed(error)
        }

        let output = converter.convert(input)
        do {
            return try encoder.encode(output)
        } catch {
            throw HandleError.encodeFailed(error)
        }
    }

    public func handleLine(_ line: String) throws -> String {
        guard let data = line.data(using: .utf8) else {
            throw HandleError.inputInvalidUTF8
        }
        let outputData = try handle(data)
        guard let outputLine = String(data: outputData, encoding: .utf8) else {
            throw HandleError.outputInvalidUTF8
        }
        return outputLine
    }
}
