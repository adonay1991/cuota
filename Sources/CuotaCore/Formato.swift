import Foundation

public enum Nivel: Int, Sendable, Comparable {
    case normal, aviso, critico
    public static func < (a: Nivel, b: Nivel) -> Bool { a.rawValue < b.rawValue }
}

public enum Formato {
    static let locale = Locale(identifier: "es_ES")

    public static func nombre(_ l: Limite) -> String {
        switch l.tipo {
        case "weekly_all": return "Semana"
        case "weekly_scoped": return "Semana · \(l.modelo ?? "modelo")"
        default: return l.modelo.map { "\(l.tipo) · \($0)" } ?? l.tipo
        }
    }

    /// Lo que se espera haber gastado si el consumo fuera lineal en la ventana.
    public static func esperado(_ l: Limite, ahora: Date = Date()) -> Double? {
        guard let ventana = l.ventana, let reinicio = l.reinicio else { return nil }
        let transcurrido = ventana - reinicio.timeIntervalSince(ahora)
        return min(max(transcurrido / ventana * 100, 0), 100)
    }

    /// Diferencia entre lo gastado y lo esperado: positivo = vas por encima del ritmo.
    public static func ritmo(_ l: Limite, ahora: Date = Date()) -> Double? {
        esperado(l, ahora: ahora).map { l.porcentaje - $0 }
    }

    public static func nivel(_ l: Limite) -> Nivel {
        let porSeveridad: Nivel
        switch l.severidad {
        case "normal": porSeveridad = .normal
        case "critical", "exceeded", "blocked": porSeveridad = .critico
        default: porSeveridad = .aviso
        }
        let porPorcentaje: Nivel = l.porcentaje >= 95 ? .critico : l.porcentaje >= 80 ? .aviso : .normal
        return max(porSeveridad, porPorcentaje)
    }

    public static func porcentaje(_ v: Double) -> String { "\(Int(v.rounded())) %" }

    /// Título de la barra de menús: la semana, lo justo para leerse de un vistazo.
    public static func titulo(_ uso: Uso) -> String {
        uso.semana.map { "\(Int($0.porcentaje.rounded()))%" } ?? "—"
    }

    public static func reinicio(_ fecha: Date, ahora: Date = Date(), calendario: Calendar = .current) -> String {
        let hora = fecha.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(locale))
        if calendario.isDate(fecha, inSameDayAs: ahora) { return "hoy \(hora)" }
        if let manana = calendario.date(byAdding: .day, value: 1, to: ahora), calendario.isDate(fecha, inSameDayAs: manana) {
            return "mañana \(hora)"
        }
        let dia = fecha.formatted(.dateTime.weekday(.abbreviated).day().locale(locale))
        return "\(dia), \(hora)"
    }

    public static func linea(_ l: Limite, ahora: Date = Date()) -> String {
        var partes = ["\(nombre(l)): \(porcentaje(l.porcentaje))"]
        if let r = l.reinicio { partes.append("reinicio \(reinicio(r, ahora: ahora))") }
        if let d = ritmo(l, ahora: ahora) {
            let signo = d >= 0.5 ? "+" : d <= -0.5 ? "−" : "±"
            partes.append("ritmo \(signo)\(Int(abs(d).rounded())) %")
        }
        return partes.joined(separator: " · ")
    }

    public static func importe(_ i: Importe) -> String {
        i.valor.formatted(.currency(code: i.moneda).locale(locale))
    }

    public static func gasto(_ g: Gasto) -> String {
        let usado = importe(g.usado)
        let base = g.limite.map { "Créditos extra: \(usado) de \(importe($0))" } ?? "Créditos extra: \(usado)"
        return g.activo ? base : "\(base) (desactivados)"
    }

    public enum Proyeccion: Sendable, Equatable {
        case llega
        case seAgota(Date)
        case pronto
    }

    /// Extrapola el consumo de lo que va de ventana. En el primer 5 % de la ventana el
    /// ritmo todavía no dice nada y se devuelve `.pronto`.
    public static func proyeccion(_ l: Limite, ahora: Date = Date()) -> Proyeccion? {
        guard let ventana = l.ventana, let reinicio = l.reinicio else { return nil }
        let transcurrido = ventana - reinicio.timeIntervalSince(ahora)
        guard transcurrido >= ventana * 0.05 else { return .pronto }
        if l.porcentaje >= 100 { return .seAgota(ahora) }
        guard l.porcentaje > 0 else { return .llega }
        let agota = ahora.addingTimeInterval((100 - l.porcentaje) / (l.porcentaje / transcurrido))
        return agota < reinicio ? .seAgota(agota) : .llega
    }

    /// Pie de la tarjeta de un límite: reserva o exceso frente al ritmo, y si llega al reinicio.
    public static func pie(_ l: Limite, ahora: Date = Date()) -> String? {
        var partes: [String] = []
        if let d = ritmo(l, ahora: ahora) {
            let v = Int(abs(d).rounded())
            partes.append(v == 0 ? "Justo al ritmo" : d < 0 ? "\(v) % de reserva" : "\(v) % por encima del ritmo")
        }
        switch proyeccion(l, ahora: ahora) {
        case .llega: partes.append("llega al reinicio")
        case .seAgota(let f): partes.append(f <= ahora ? "agotado" : "se agotaría \(reinicio(f, ahora: ahora))")
        case .pronto, nil: break
        }
        return partes.isEmpty ? nil : partes.joined(separator: " · ")
    }

    /// `4 h 45 min`, `2 d 14 h`, `12 min`.
    public static func duracion(hasta fecha: Date, ahora: Date = Date()) -> String {
        let s = max(0, Int(fecha.timeIntervalSince(ahora)))
        let d = s / 86400, h = (s % 86400) / 3600, m = (s % 3600) / 60
        if d > 0 { return h > 0 ? "\(d) d \(h) h" : "\(d) d" }
        if h > 0 { return m > 0 ? "\(h) h \(m) min" : "\(h) h" }
        return "\(max(m, 1)) min"
    }

    /// Importe en euros si hay tipo de cambio, si no en dólares.
    public static func dinero(usd: Double, usdPorEuro: Double?) -> String {
        if let tasa = usdPorEuro, tasa > 0 {
            return (usd / tasa).formatted(.currency(code: "EUR").locale(locale))
        }
        return usd.formatted(.currency(code: "USD").locale(locale))
    }

    /// Recorta un nombre largo para que quepa en una fila del menú.
    public static func recortar(_ s: String, a n: Int = 34) -> String {
        s.count <= n ? s : s.prefix(n - 1).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// `134 M`, `55,2 M`, `820 k`, `512`.
    public static func tokens(_ n: Int) -> String {
        let v = Double(n)
        func corto(_ x: Double, _ sufijo: String) -> String {
            let decimales = x < 100 ? 1 : 0
            return x.formatted(.number.precision(.fractionLength(0...decimales)).locale(locale)) + " " + sufijo
        }
        if v >= 1_000_000_000 { return corto(v / 1_000_000_000, "mil M") }
        if v >= 1_000_000 { return corto(v / 1_000_000, "M") }
        if v >= 1_000 { return corto(v / 1_000, "k") }
        return "\(n)"
    }

    public static func hace(_ fecha: Date, ahora: Date = Date()) -> String {
        let s = Int(ahora.timeIntervalSince(fecha))
        if s < 60 { return "hace un momento" }
        if s < 3600 { return "hace \(s / 60) min" }
        return "hace \(s / 3600) h"
    }
}
