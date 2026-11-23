import Foundation

/// Precio de API de primera parte en USD por millón de tokens. Escribir en caché cuesta
/// ×1,25 la entrada con TTL de 5 min y ×2 con TTL de 1 h; la lectura depende del modelo.
public struct Tarifa: Sendable, Equatable {
    public let entrada: Double
    public let salida: Double
    public let lecturaCache: Double

    public init(_ entrada: Double, _ salida: Double, lectura: Double? = nil) {
        self.entrada = entrada
        self.salida = salida
        self.lecturaCache = lectura ?? entrada * 0.1
    }

    public var escritura5m: Double { entrada * 1.25 }
    public var escritura1h: Double { entrada * 2 }

    public func precio(_ tipo: TipoToken) -> Double {
        switch tipo {
        case .entrada: return entrada
        case .salida: return salida
        case .escritura5m: return escritura5m
        case .escritura1h: return escritura1h
        case .lectura: return lecturaCache
        }
    }
}

/// Los cinco tipos de token que la API cobra a precio distinto.
public enum TipoToken: String, CaseIterable, Sendable {
    case entrada = "Entrada sin caché"
    case salida = "Salida"
    case escritura5m = "Escritura en caché (5 min)"
    case escritura1h = "Escritura en caché (1 h)"
    case lectura = "Lectura de caché"
}

public enum Tarifas {
    /// Fuente: tabla de modelos de la skill claude-api (caché del 03-11-2026). Se busca por
    /// el prefijo más largo, así `claude-opus-5-5` no cae en `claude-opus-5`.
    static let tabla: [String: Tarifa] = [
        "claude-fable-5-2": Tarifa(8, 40, lectura: 0.20),
        "claude-mythos-5-2": Tarifa(8, 40, lectura: 0.20),
        "claude-fable-5-1": Tarifa(10, 50, lectura: 0.25),
        "claude-mythos-5-1": Tarifa(10, 50, lectura: 0.25),
        "claude-fable-5": Tarifa(10, 50, lectura: 1),
        "claude-mythos-5": Tarifa(10, 50, lectura: 1),
        "claude-opus-5-5": Tarifa(4, 20, lectura: 0.20),
        "claude-opus-5": Tarifa(5, 25),
        "claude-opus-4-8": Tarifa(5, 25),
        "claude-opus-4-7": Tarifa(5, 25),
        "claude-opus-4-6": Tarifa(5, 25),
        "claude-opus-4-5": Tarifa(5, 25),
        "claude-opus-4": Tarifa(15, 75),
        "claude-sonnet-5-5": Tarifa(2, 10, lectura: 0.10),
        "claude-sonnet-5": Tarifa(2, 10, lectura: 0.20),
        "claude-sonnet-4": Tarifa(3, 15),
        "claude-haiku-5-5": Tarifa(0.10, 0.50),
        "claude-haiku-4-5": Tarifa(1, 5),
        "claude-3-5-haiku": Tarifa(0.80, 4),
    ]

    public static func tarifa(_ modelo: String) -> Tarifa? {
        tabla.filter { modelo.hasPrefix($0.key) }.max { $0.key.count < $1.key.count }?.value
    }

    /// Coste en USD de un mensaje; `nil` si el modelo no tiene tarifa conocida.
    public static func costeUSD(_ c: Consumo) -> Double? {
        guard let t = tarifa(c.modelo) else { return nil }
        let base = TipoToken.allCases.reduce(0) { $0 + Double(c.tokens($1)) * t.precio($1) }
        return base / 1_000_000 * factor(c)
    }

    /// La parte del coste de un mensaje que corresponde a un tipo de token.
    public static func costeUSD(_ c: Consumo, _ tipo: TipoToken) -> Double? {
        guard let t = tarifa(c.modelo) else { return nil }
        return Double(c.tokens(tipo)) * t.precio(tipo) / 1_000_000 * factor(c)
    }

    /// El modo rápido cuesta el doble (Opus 5.5: $8 / $40). Haiku 5.5 cuesta cinco veces
    /// más, en todos los tipos de token, si el prompt pasa de 100 000 tokens.
    static func factor(_ c: Consumo) -> Double {
        let prompt = c.entrada + c.escritura5m + c.escritura1h + c.lectura
        let tramo: Double = c.modelo.hasPrefix("claude-haiku-5-5") && prompt > 100_000 ? 5 : 1
        return tramo * (c.rapido ? 2 : 1)
    }

    /// `claude-opus-5-5` → `Opus 5.5`.
    public static func nombre(_ modelo: String) -> String {
        let partes = modelo.split(separator: "[").first.map(String.init) ?? modelo
        let trozos = partes.replacingOccurrences(of: "claude-", with: "").split(separator: "-")
        guard let familia = trozos.first(where: { Int($0) == nil }) else { return modelo }
        let version = trozos.filter { Int($0) != nil && $0.count <= 2 }.joined(separator: ".")
        return version.isEmpty ? familia.capitalized : "\(familia.capitalized) \(version)"
    }
}
