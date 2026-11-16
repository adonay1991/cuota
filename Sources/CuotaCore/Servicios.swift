import Foundation

/// Tipo de cambio de referencia del BCE (diario, sin clave): cuántos USD vale 1 EUR.
public enum Divisa {
    public static let url = URL(string: "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml")!

    public static func usdPorEuro(deXML xml: String) -> Double? {
        guard let r = xml.range(of: #"currency='USD' rate='([0-9.]+)'"#, options: .regularExpression) else { return nil }
        let trozo = xml[r]
        guard let v = trozo.split(separator: "'").dropFirst(3).first else { return nil }
        return Double(v)
    }

    public static func pedir(sesion: URLSession = .shared) async -> Double? {
        guard let (data, _) = try? await sesion.data(from: url) else { return nil }
        return usdPorEuro(deXML: String(decoding: data, as: UTF8.self))
    }
}

/// Estado público de Claude (status.claude.com, Statuspage).
public struct EstadoClaude: Sendable, Equatable {
    public enum Nivel: Sendable, Equatable { case operativo, menor, mayor, critico, mantenimiento }

    public let nivel: Nivel
    public let incidencias: [String]

    public init(nivel: Nivel, incidencias: [String]) {
        self.nivel = nivel
        self.incidencias = incidencias
    }

    public static let url = URL(string: "https://status.claude.com/api/v2/summary.json")!
    public static let pagina = URL(string: "https://status.claude.com")!

    public var texto: String {
        switch nivel {
        case .operativo: return "Claude funciona con normalidad"
        case .menor: return "Incidencia menor en Claude"
        case .mayor: return "Incidencia importante en Claude"
        case .critico: return "Caída grave de Claude"
        case .mantenimiento: return "Claude en mantenimiento"
        }
    }

    public static func decodificar(_ data: Data) -> EstadoClaude? {
        guard let d = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let status = d["status"] as? [String: Any],
              let indicador = status["indicator"] as? String
        else { return nil }
        let nivel: Nivel
        switch indicador {
        case "none": nivel = .operativo
        case "minor": nivel = .menor
        case "major": nivel = .mayor
        case "critical": nivel = .critico
        case "maintenance": nivel = .mantenimiento
        default: nivel = .menor
        }
        let incidencias = (d["incidents"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
        return EstadoClaude(nivel: nivel, incidencias: incidencias)
    }

    public static func pedir(sesion: URLSession = .shared) async -> EstadoClaude? {
        guard let (data, _) = try? await sesion.data(from: url) else { return nil }
        return decodificar(data)
    }
}

/// Cuenta de Claude Code (correo y plan), de `~/.claude.json` y de las credenciales.
public struct Cuenta: Sendable, Equatable {
    public let correo: String?
    public let plan: String?

    public init(correo: String?, plan: String?) {
        self.correo = correo
        self.plan = plan
    }

    public static func leer(config: URL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude.json"),
                            plan: String?) -> Cuenta {
        let correo = (try? Data(contentsOf: config))
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            .flatMap { $0["oauthAccount"] as? [String: Any] }
            .flatMap { $0["emailAddress"] as? String }
        return Cuenta(correo: correo, plan: plan.map { $0.prefix(1).uppercased() + $0.dropFirst() })
    }
}

/// Avisos al cruzar el 80 % y el 95 % de la sesión, la semana o la semana de un modelo,
/// una vez por ventana.
public enum Avisos {
    public static let umbrales: [Double] = [80, 95]

    public struct Aviso: Sendable, Equatable {
        public let clave: String
        public let texto: String
    }

    public static func pendientes(_ uso: Uso, avisados: Set<String>) -> [Aviso] {
        let porModelo = uso.limites.filter { $0.tipo == "weekly_scoped" }
        return ([uso.sesion, uso.semana].compactMap { $0 } + porModelo).compactMap { l -> Aviso? in
            guard let umbral = umbrales.last(where: { l.porcentaje >= $0 }) else { return nil }
            let ventana = l.reinicio.map { String(Int($0.timeIntervalSince1970)) } ?? "?"
            let tipo = l.modelo.map { "\(l.tipo).\($0)" } ?? l.tipo
            let clave = "\(tipo).\(ventana).\(Int(umbral))"
            guard !avisados.contains(clave) else { return nil }
            var texto = "\(Formato.nombre(l)): \(Formato.porcentaje(l.porcentaje)) usado"
            if let r = l.reinicio { texto += " · reinicio \(Formato.reinicio(r))" }
            return Aviso(clave: clave, texto: texto)
        }
    }
}
