import Foundation

public enum ErrorCuota: Error, Equatable, Sendable {
    case sinCredenciales
    case tokenCaducado
    case limitado(reintentarEn: TimeInterval?)
    case http(Int)
    case red(String)
    case formato

    public var descripcion: String {
        switch self {
        case .sinCredenciales: return "No hay credenciales de Claude Code en el llavero. Ejecuta `claude` e inicia sesión."
        case .tokenCaducado: return "Token caducado. Lo renueva Claude Code la próxima vez que lo uses."
        case .limitado: return "La API ha limitado las consultas (429). Se reintentará más tarde."
        case .http(let codigo): return "La API respondió con HTTP \(codigo)."
        case .red(let detalle): return "Error de red: \(detalle)"
        case .formato: return "La respuesta de la API ha cambiado de formato."
        }
    }
}

public enum Cliente {
    public static let url = URL(string: "https://api.anthropic.com/api/oauth/usage")!

    public static func peticion(token: String) -> URLRequest {
        var r = URLRequest(url: url, timeoutInterval: 15)
        r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        r.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        r.setValue("cuota/0.1", forHTTPHeaderField: "User-Agent")
        return r
    }

    /// Devuelve el uso decodificado y los bytes crudos (para la caché en disco).
    public static func pedirUso(_ credenciales: Credenciales, sesion: URLSession = .shared) async throws -> (Uso, Data) {
        if credenciales.caducado() { throw ErrorCuota.tokenCaducado }
        let data: Data
        let respuesta: URLResponse
        do {
            (data, respuesta) = try await sesion.data(for: peticion(token: credenciales.token))
        } catch {
            throw ErrorCuota.red(error.localizedDescription)
        }
        let codigo = (respuesta as? HTTPURLResponse)?.statusCode ?? 0
        switch codigo {
        case 200: break
        case 401: throw ErrorCuota.tokenCaducado
        case 429:
            let retry = (respuesta as? HTTPURLResponse)?.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init)
            throw ErrorCuota.limitado(reintentarEn: retry)
        default: throw ErrorCuota.http(codigo)
        }
        do {
            return (try Uso.decodificar(data), data)
        } catch {
            throw ErrorCuota.formato
        }
    }
}

/// Intervalo entre consultas: 5 min normalmente; tras un 429 se duplica hasta 30 min,
/// o se respeta el `Retry-After` si la API lo manda.
public struct Intervalo: Sendable, Equatable {
    public static let base: TimeInterval = 300
    public static let maximo: TimeInterval = 1800
    public private(set) var actual: TimeInterval = Intervalo.base

    public init() {}

    public mutating func exito() { actual = Self.base }

    public mutating func fallo(_ error: ErrorCuota) {
        if case .limitado(let retry) = error {
            actual = min(max(retry ?? actual * 2, Self.base), Self.maximo)
        }
    }
}
