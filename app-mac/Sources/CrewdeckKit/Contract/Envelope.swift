import Foundation

/// Contrato JSON v1 (`contracts/v1.md`, `core/src/contract.rs`). Se decodifica con
/// `Contract.decoder` (claves `snake_case` → `camelCase`); lo que el contrato da como `Option` es
/// opcional aquí y los campos desconocidos se ignoran.
public enum Contract {
    public static let schemaVersion = 1

    public static var decoder: JSONDecoder {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }
}

public enum ScanStatus: String, Codable, Sendable, Equatable { case complete, partial, unavailable }
public enum Mode: String, Codable, Sendable, Equatable { case preview, applied }
public enum ItemStatus: String, Codable, Sendable, Equatable { case pending, done, skipped, failed }
public enum CheckStatus: String, Codable, Sendable, Equatable { case ok, warn, error, skipped }

/// `{ kind, message }`; `message` es texto para personas, en español.
public struct ErrorBody: Codable, Sendable, Equatable {
    public let kind: String
    public let message: String

    public init(kind: String, message: String) {
        self.kind = kind
        self.message = message
    }
}

/// Cabecera del envoltorio: se decodifica antes que `data` (I-04).
public struct EnvelopeHeader: Codable, Sendable, Equatable {
    public let schemaVersion: Int
    public let kind: String
    public let os: String?
    public let backend: String?
    public let error: ErrorBody?
}

/// Envoltorio completo. `os` y `backend` solo los llevan los cinco comandos del backend.
public struct Envelope<T: Decodable & Sendable>: Decodable, Sendable {
    public let schemaVersion: Int
    public let kind: String
    public let os: String?
    public let backend: String?
    public let data: T?
    public let error: ErrorBody?
}

/// Clasificación de ficheros que calcula el CLI (no Mole). `label == nil` → sin etiqueta.
public struct Kind: Codable, Sendable, Equatable {
    public let category: String
    public let label: String?
    public let `extension`: String?

    public init(category: String, label: String?, extension: String?) {
        self.category = category
        self.label = label
        self.extension = `extension`
    }
}
