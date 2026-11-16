import Charts
import CuotaCore
import SwiftUI

let anchoMenu: CGFloat = 320
let colorClaude = Color(red: 0.85, green: 0.47, blue: 0.34)

func color(_ nivel: Nivel) -> Color {
    switch nivel {
    case .normal: return colorClaude
    case .aviso: return .orange
    case .critico: return .red
    }
}

struct Cabecera: View {
    let cuenta: Cuenta?
    let actualizado: Date?
    let ahora: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text("Claude").font(.headline)
                Spacer()
                if let correo = cuenta?.correo {
                    Text(correo).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            HStack {
                Text(actualizado.map { "Actualizado \(Formato.hace($0, ahora: ahora))" } ?? "Sin datos todavía")
                Spacer()
                if let plan = cuenta?.plan { Text(plan) }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct TarjetaLimite: View {
    let limite: Limite
    let ahora: Date

    var body: some View {
        let nivel = Formato.nivel(limite)
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(Formato.nombre(limite)).font(.system(size: 13, weight: .semibold))
                Spacer()
                Text("\(Formato.porcentaje(limite.porcentaje)) usado")
                    .font(.system(size: 13, weight: .semibold).monospacedDigit())
                    .foregroundStyle(nivel == .normal ? Color.primary : color(nivel))
            }
            Barra(porcentaje: limite.porcentaje, esperado: Formato.esperado(limite, ahora: ahora), color: color(nivel))
            HStack(alignment: .firstTextBaseline) {
                Text(Formato.pie(limite, ahora: ahora) ?? " ")
                Spacer()
                if let r = limite.reinicio {
                    Text("se reinicia en \(Formato.duracion(hasta: r, ahora: ahora))")
                        .help("Reinicio \(Formato.reinicio(r, ahora: ahora))")
                }
            }
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
    }
}

/// Barra de uso con una marca vertical donde estaría el consumo a ritmo constante.
struct Barra: View {
    let porcentaje: Double
    let esperado: Double?
    let color: Color

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.12))
                Capsule().fill(color).frame(width: max(g.size.width * min(porcentaje, 100) / 100, porcentaje > 0 ? 4 : 0))
                if let esperado {
                    Rectangle().fill(Color.primary.opacity(0.7))
                        .frame(width: 2, height: g.size.height + 4)
                        .offset(x: min(g.size.width * esperado / 100, g.size.width - 2))
                }
            }
        }
        .frame(height: 6)
        .padding(.vertical, 2)
        .help(esperado.map { "La marca indica el uso a ritmo constante: \(Formato.porcentaje($0))" } ?? "")
    }
}

struct BloqueCoste: View {
    let resumen: Resumen
    let usdPorEuro: Double?
    let ahora: Date

    func dinero(_ usd: Double) -> String { Formato.dinero(usd: usd, usdPorEuro: usdPorEuro) }
    func valor(_ usd: Double) -> Double { usdPorEuro.map { usd / $0 } ?? usd }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("COSTE A PRECIO DE API").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            HStack(alignment: .top) {
                cifra("Hoy", resumen.hoy)
                Spacer()
                if let v = resumen.ventana { cifra("Esta semana", v) }
                Spacer()
                cifra("30 días", resumen.ultimos30)
            }
            Chart(resumen.porDia, id: \.fecha) { d in
                BarMark(x: .value("Día", d.fecha, unit: .day), y: .value("Coste", valor(d.usd)))
                    .foregroundStyle(Calendar.current.isDate(d.fecha, inSameDayAs: ahora) ? colorClaude : colorClaude.opacity(0.55))
                    .cornerRadius(1.5)
            }
            .chartYAxis {
                AxisMarks(position: .trailing, values: .automatic(desiredCount: 2)) { v in
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.08))
                    AxisValueLabel { if let x = v.as(Double.self) { Text(Formato.dinero(usd: x * (usdPorEuro ?? 1), usdPorEuro: usdPorEuro)) } }
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated), centered: true)
                }
            }
            .frame(height: 70)
            if let principal = resumen.porModelo.first, resumen.ultimos30.usd > 0 {
                let parte = Int((principal.coste.usd / resumen.ultimos30.usd * 100).rounded())
                Text("Modelo principal: \(principal.nombre) · \(parte) % del coste")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if resumen.ultimos30.sinTarifa > 0 {
                Text("\(Formato.tokens(resumen.ultimos30.sinTarifa)) tokens de modelos sin tarifa conocida no cuentan en el coste.")
                    .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Text("Estimado con los logs locales de Claude Code y las tarifas de la API; el plan no se cobra así.")
                .font(.caption2).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
        }
    }

    func cifra(_ titulo: String, _ c: Coste) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(titulo).font(.caption).foregroundStyle(.secondary)
            Text(dinero(c.usd)).font(.system(size: 15, weight: .semibold).monospacedDigit())
            Text("\(Formato.tokens(c.tokens)) tokens").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }
    }
}

struct Nota: View {
    let texto: String
    var color: Color = .secondary

    var body: some View {
        Text(texto).font(.caption).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
    }
}
