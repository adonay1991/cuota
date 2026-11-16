import Foundation

/// Respuesta de `GET https://api.anthropic.com/api/oauth/usage`. Endpoint no documentado:
/// solo se decodifica lo que la app pinta y todo lo demás se ignora.
public struct Uso: Decodable, Sendable, Equatable {
    public let limites: [Limite]
    public let gasto: Gasto?

    enum CodingKeys: String, CodingKey {
        case limites = "limits"
        case gasto = "spend"
    }

    public init(limites: [Limite], gasto: Gasto?) {
        self.limites = limites
        self.gasto = gasto
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        limites = (try c.decodeIfPresent([Limite].self, forKey: .limites) ?? []).filter(\.vigente)
        // El bloque de gasto cambia de forma con frecuencia: si no encaja, se omite.
        gasto = try? c.decodeIfPresent(Gasto.self, forKey: .gasto)
    }

    public static func decodificar(_ data: Data) throws -> Uso {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { d in
            let texto = try d.singleValueContainer().decode(String.self)
            guard let fecha = Fechas.parsear(texto) else {
                throw DecodingError.dataCorrupted(.init(codingPath: d.codingPath, debugDescription: "fecha ilegible: \(texto)"))
            }
            return fecha
        }
        return try decoder.decode(Uso.self, from: data)
    }

    public var sesion: Limite? { limites.first { $0.tipo == "session" } }
    public var semana: Limite? { limites.first { $0.tipo == "weekly_all" } }
}

public struct Limite: Decodable, Sendable, Equatable {
    public let tipo: String
    public let grupo: String
    public let porcentaje: Double
    public let severidad: String
    public let reinicio: Date?
    public let modelo: String?
    /// `is_active`: la API lo pone a `true` en el límite que está frenando ahora.
    public let activo: Bool

    enum CodingKeys: String, CodingKey {
        case tipo = "kind", grupo = "group", porcentaje = "percent", severidad = "severity"
        case reinicio = "resets_at", scope, activo = "is_active"
    }

    enum ScopeKeys: String, CodingKey { case model }
    enum ModelKeys: String, CodingKey { case displayName = "display_name", id }

    public init(tipo: String, grupo: String, porcentaje: Double, severidad: String, reinicio: Date?, modelo: String?,
                activo: Bool = false) {
        self.tipo = tipo
        self.grupo = grupo
        self.porcentaje = porcentaje
        self.severidad = severidad
        self.reinicio = reinicio
        self.modelo = modelo
        self.activo = activo
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        tipo = try c.decode(String.self, forKey: .tipo)
        grupo = try c.decodeIfPresent(String.self, forKey: .grupo) ?? ""
        porcentaje = try c.decodeIfPresent(Double.self, forKey: .porcentaje) ?? 0
        severidad = try c.decodeIfPresent(String.self, forKey: .severidad) ?? "normal"
        reinicio = try c.decodeIfPresent(Date.self, forKey: .reinicio)
        activo = (try? c.decodeIfPresent(Bool.self, forKey: .activo)) ?? false
        if let scope = try? c.nestedContainer(keyedBy: ScopeKeys.self, forKey: .scope),
           let model = try? scope.nestedContainer(keyedBy: ModelKeys.self, forKey: .model) {
            modelo = (try? model.decodeIfPresent(String.self, forKey: .displayName))
                ?? (try? model.decodeIfPresent(String.self, forKey: .id))
        } else {
            modelo = nil
        }
    }

    /// El plan actual no tiene ventana de 5 h, pero la API sigue mandando un `session` con
    /// su reinicio y su porcentaje, y nada en la respuesta lo distingue de un plan que sí la
    /// tiene. La sesión solo se pinta y avisa si la API dice que está frenando.
    public var vigente: Bool {
        guard tipo == "session" else { return true }
        return activo || severidad != "normal"
    }

    /// Duración de la ventana del límite, para calcular el ritmo. `nil` si no se conoce.
    public var ventana: TimeInterval? {
        switch tipo {
        case "session": return 5 * 3600
        case "weekly_all", "weekly_scoped": return 7 * 86400
        default: return grupo == "weekly" ? 7 * 86400 : nil
        }
    }
}

public struct Gasto: Decodable, Sendable, Equatable {
    public let usado: Importe
    public let limite: Importe?
    public let activo: Bool

    enum CodingKeys: String, CodingKey { case usado = "used", limite = "limit", activo = "enabled" }

    public init(usado: Importe, limite: Importe?, activo: Bool) {
        self.usado = usado
        self.limite = limite
        self.activo = activo
    }
}

public struct Importe: Decodable, Sendable, Equatable {
    public let menor: Int
    public let moneda: String
    public let exponente: Int

    enum CodingKeys: String, CodingKey { case menor = "amount_minor", moneda = "currency", exponente = "exponent" }

    public init(menor: Int, moneda: String, exponente: Int) {
        self.menor = menor
        self.moneda = moneda
        self.exponente = exponente
    }

    public var valor: Decimal { Decimal(menor) / pow(Decimal(10), exponente) }
}

public enum Fechas {
    /// La API manda microsegundos (`2026-10-23T12:10:00.116749+00:00`), que
    /// `ISO8601DateFormatter` no acepta: se recorta la fracción antes de parsear.
    public static func parsear(_ texto: String) -> Date? {
        let sinFraccion = texto.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: sinFraccion)
    }
}
