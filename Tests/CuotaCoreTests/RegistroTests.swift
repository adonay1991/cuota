import Foundation
import Testing
@testable import CuotaCore

// Línea real de un log de Claude Code (23-10-2026), recortada.
let lineaAsistente = """
{"type":"assistant","cwd":"/Users/ado/workspace/atlax/orvian-wt/286581-voice","requestId":"req_1","timestamp":"2026-10-23T07:05:50.763Z","message":{"id":"msg_1","model":"claude-opus-5-5","usage":{"input_tokens":2,"cache_creation_input_tokens":32479,"cache_read_input_tokens":14133,"output_tokens":357,"speed":"standard","cache_creation":{"ephemeral_1h_input_tokens":32479,"ephemeral_5m_input_tokens":0}}}}
"""

@Suite struct TarifasTests {
    @Test func prefijoMasLargo() {
        #expect(Tarifas.tarifa("claude-opus-5-5")?.entrada == 4)
        #expect(Tarifas.tarifa("claude-opus-5")?.entrada == 5)
        #expect(Tarifas.tarifa("claude-opus-4-1-20250805")?.entrada == 15)
        #expect(Tarifas.tarifa("claude-fable-5-1")?.lecturaCache == 0.25)
        #expect(Tarifas.tarifa("claude-fable-5")?.lecturaCache == 1)
        #expect(abs((Tarifas.tarifa("claude-sonnet-4-6")?.lecturaCache ?? 0) - 0.3) < 1e-9)
        #expect(Tarifas.tarifa("gpt-5") == nil)
    }

    @Test func costeDeUnMensaje() throws {
        let c = Consumo(fecha: Date(), modelo: "claude-opus-5-5", proyecto: "x",
                        entrada: 1_000_000, salida: 1_000_000, escritura5m: 1_000_000,
                        escritura1h: 1_000_000, lectura: 1_000_000)
        // 4 + 20 + 5 + 8 + 0,20
        #expect(abs(try #require(Tarifas.costeUSD(c)) - 37.2) < 1e-9)
        let rapido = Consumo(fecha: Date(), modelo: "claude-opus-5-5", proyecto: "x", salida: 1_000_000, rapido: true)
        #expect(Tarifas.costeUSD(rapido) == 40)
    }

    @Test func nombres() {
        #expect(Tarifas.nombre("claude-opus-5-5") == "Opus 5.5")
        #expect(Tarifas.nombre("claude-fable-5-1") == "Fable 5.1")
        #expect(Tarifas.nombre("claude-sonnet-4-6[1m]") == "Sonnet 4.6")
        #expect(Tarifas.nombre("claude-opus-4-1-20250805") == "Opus 4.1")
    }
}

@Suite struct LectorLogTests {
    @Test func lineaDelAsistente() throws {
        let (clave, c) = try #require(LectorLog.consumo(deLinea: Data(lineaAsistente.utf8)))
        #expect(clave == "msg_1:req_1")
        #expect(c.modelo == "claude-opus-5-5")
        #expect(c.proyecto == "orvian")
        #expect(c.escritura1h == 32479 && c.escritura5m == 0)
        #expect(c.lectura == 14133 && c.salida == 357 && c.entrada == 2)
        #expect(c.tokens == 2 + 32479 + 14133 + 357)
        #expect(!c.rapido)
    }

    @Test func descartaLoQueNoEsUso() {
        #expect(LectorLog.consumo(deLinea: Data(#"{"type":"user","message":{"content":"usage"}}"#.utf8)) == nil)
        let sintetico = lineaAsistente.replacingOccurrences(of: "claude-opus-5-5", with: "<synthetic>")
        #expect(LectorLog.consumo(deLinea: Data(sintetico.utf8)) == nil)
        #expect(LectorLog.consumo(deLinea: Data("{roto".utf8)) == nil)
    }

    @Test func creacionSinDesgloseVaA5Minutos() throws {
        let linea = lineaAsistente.replacingOccurrences(
            of: #","cache_creation":{"ephemeral_1h_input_tokens":32479,"ephemeral_5m_input_tokens":0}"#, with: "")
        let (_, c) = try #require(LectorLog.consumo(deLinea: Data(linea.utf8)))
        #expect(c.escritura5m == 32479 && c.escritura1h == 0)
    }

    @Test func proyectos() {
        let inicio = "/Users/ado"
        #expect(LectorLog.proyecto(deCwd: "/Users/ado", inicio: inicio) == "~")
        #expect(LectorLog.proyecto(deCwd: "/Users/ado/workspace/atlax/orvian", inicio: inicio) == "orvian")
        #expect(LectorLog.proyecto(deCwd: "/Users/ado/workspace/atlax/casara-wt/monitor-vala", inicio: inicio) == "casara")
        #expect(LectorLog.proyecto(deCwd: "/private/tmp/claude-501/x/scratchpad", inicio: inicio) == "temporal")
        #expect(LectorLog.proyecto(deCwd: nil, inicio: inicio) == "desconocido")
    }
}

@Suite struct RegistroTests {
    func directorio() throws -> URL {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("cuota-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: d.appendingPathComponent("proyectos/p/s/subagents"), withIntermediateDirectories: true)
        return d
    }

    func linea(_ id: String, _ ts: String = "2026-10-23T07:05:50.763Z") -> String {
        lineaAsistente.replacingOccurrences(of: "msg_1", with: id).replacingOccurrences(of: "2026-10-23T07:05:50.763Z", with: ts) + "\n"
    }

    @Test func incrementalConDeduplicacionYLineaAMedias() async throws {
        let d = try directorio()
        defer { try? FileManager.default.removeItem(at: d) }
        let raiz = d.appendingPathComponent("proyectos")
        let log = raiz.appendingPathComponent("p/sesion.jsonl")
        let sub = raiz.appendingPathComponent("p/s/subagents/agente.jsonl")
        let ahora = Fechas.parsear("2026-10-23T09:00:00Z")!

        // Mismo mensaje en dos líneas (un bloque por línea) y una línea a medio escribir.
        try (linea("a") + linea("a") + #"{"type":"user"}"# + "\n" + String(linea("b").dropLast(40))).write(to: log, atomically: true, encoding: .utf8)
        try linea("c").write(to: sub, atomically: true, encoding: .utf8)

        let estado = d.appendingPathComponent("estado.plist")
        let registro = Registro(raiz: raiz, archivo: estado)
        var consumos = await registro.escanear(ahora: ahora)
        #expect(consumos.count == 2) // a y c; b sigue a medias

        // Claude Code termina de escribir b y añade d.
        let h = try FileHandle(forWritingTo: log)
        try h.seekToEnd()
        try h.write(contentsOf: Data((String(linea("b").suffix(40)) + linea("d")).utf8))
        try h.close()
        consumos = await registro.escanear(ahora: ahora)
        #expect(consumos.count == 4)

        // Un registro nuevo arranca desde el estado guardado sin releer ni duplicar.
        let otro = Registro(raiz: raiz, archivo: estado)
        #expect(await otro.escanear(ahora: ahora).count == 4)
    }

    @Test func laSesionCuentaParaElProyectoDondeArranco() async throws {
        let d = try directorio()
        defer { try? FileManager.default.removeItem(at: d) }
        let raiz = d.appendingPathComponent("proyectos")
        // Arranca en casara y luego hace cd a un worktree de orvian: todo cuenta para casara.
        let inicio = #"{"type":"user","cwd":"/Users/ado/workspace/atlax/casara","message":{"content":"hola"}}"# + "\n"
        try (inicio + linea("a")).write(to: raiz.appendingPathComponent("p/sesion.jsonl"), atomically: true, encoding: .utf8)
        let registro = Registro(raiz: raiz, archivo: d.appendingPathComponent("estado.plist"))
        let consumos = await registro.escanear(ahora: Fechas.parsear("2026-10-23T09:00:00Z")!)
        #expect(consumos.map(\.proyecto) == ["casara"])
    }

    @Test func olvidaLoAnteriorA35Dias() async throws {
        let d = try directorio()
        defer { try? FileManager.default.removeItem(at: d) }
        let raiz = d.appendingPathComponent("proyectos")
        try (linea("viejo", "2026-09-01T10:00:00Z") + linea("nuevo")).write(
            to: raiz.appendingPathComponent("p/sesion.jsonl"), atomically: true, encoding: .utf8)
        let registro = Registro(raiz: raiz, archivo: d.appendingPathComponent("estado.plist"))
        let consumos = await registro.escanear(ahora: Fechas.parsear("2026-10-23T09:00:00Z")!)
        #expect(consumos.map(\.fecha) == [Fechas.parsear("2026-10-23T07:05:50.763Z")!])
    }
}

@Suite struct ResumenTests {
    var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Madrid")!
        return c
    }

    @Test func agrega() {
        let ahora = Fechas.parsear("2026-10-23T10:00:00Z")!
        func c(_ ts: String, _ modelo: String, _ proyecto: String, _ salida: Int) -> Consumo {
            Consumo(fecha: Fechas.parsear(ts)!, modelo: modelo, proyecto: proyecto, salida: salida)
        }
        let consumos = [
            c("2026-10-23T08:00:00Z", "claude-opus-5-5", "orvian", 1_000_000),   // hoy: 20 $
            c("2026-10-22T08:00:00Z", "claude-opus-5-5", "casara", 500_000),     // ayer: 10 $
            c("2026-10-22T09:00:00Z", "modelo-raro", "casara", 7),              // sin tarifa
            c("2026-09-01T08:00:00Z", "claude-opus-5-5", "orvian", 9_000_000),   // fuera de 30 días
        ]
        let r = Resumen.calcular(consumos, ahora: ahora, inicioVentana: Fechas.parsear("2026-10-22T08:30:00Z"), calendario: cal)
        #expect(r.hoy == Coste(usd: 20, tokens: 1_000_000))
        #expect(r.ultimos30 == Coste(usd: 30, tokens: 1_500_007, sinTarifa: 7))
        #expect(r.ventana == Coste(usd: 20, tokens: 1_000_007, sinTarifa: 7))
        #expect(r.porDia.count == 30)
        #expect(r.porDia.last?.usd == 20)
        #expect(r.porDia[28].usd == 10)
        #expect(r.porProyecto.map(\.nombre) == ["orvian", "casara"])
        #expect(r.porModelo.first?.nombre == "Opus 5.5")
    }
}

@Suite struct ProyeccionTests {
    let ahora = Fechas.parsear("2026-10-23T07:10:00Z")!

    func semana(_ p: Double) -> Limite {
        // Reinicio dentro de 3 d: han pasado 4 d de 7.
        Limite(tipo: "weekly_all", grupo: "weekly", porcentaje: p, severidad: "normal",
               reinicio: ahora.addingTimeInterval(3 * 86400), modelo: nil)
    }

    @Test func llegaOSeAgota() throws {
        #expect(Formato.proyeccion(semana(50), ahora: ahora) == .llega)
        // 80 % en 4 d → 20 %/d → el 100 % llega en 1 d, antes del reinicio.
        let p = try #require(Formato.proyeccion(semana(80), ahora: ahora))
        #expect(p == .seAgota(ahora.addingTimeInterval(86400)))
        #expect(Formato.proyeccion(semana(100), ahora: ahora) == .seAgota(ahora))
    }

    @Test func alPrincipioDeLaVentanaNoSeProyecta() {
        let l = Limite(tipo: "session", grupo: "session", porcentaje: 3, severidad: "normal",
                       reinicio: ahora.addingTimeInterval(5 * 3600 - 300), modelo: nil)
        #expect(Formato.proyeccion(l, ahora: ahora) == .pronto)
    }

    @Test func pie() {
        #expect(Formato.pie(semana(50), ahora: ahora) == "7 % de reserva · llega al reinicio")
        #expect(Formato.pie(semana(80), ahora: ahora)?.hasPrefix("23 % por encima del ritmo · se agotaría mañana") == true)
    }

    @Test func duraciones() {
        #expect(Formato.duracion(hasta: ahora.addingTimeInterval(4 * 3600 + 45 * 60), ahora: ahora) == "4 h 45 min")
        #expect(Formato.duracion(hasta: ahora.addingTimeInterval(2 * 86400 + 14 * 3600 + 59), ahora: ahora) == "2 d 14 h")
        #expect(Formato.duracion(hasta: ahora.addingTimeInterval(20), ahora: ahora) == "1 min")
    }

    @Test func dineroYTokens() {
        #expect(Formato.dinero(usd: 22.41, usdPorEuro: 1.1205).contains("20,00"))
        #expect(Formato.dinero(usd: 22.41, usdPorEuro: nil).contains("22,41"))
        #expect(Formato.tokens(134_400_000) == "134 M")
        #expect(Formato.tokens(55_240_000) == "55,2 M")
        #expect(Formato.tokens(820_000) == "820 k")
        #expect(Formato.tokens(512) == "512")
    }
}

@Suite struct ServiciosTests {
    @Test func tipoDelBCE() {
        let xml = "<Cube currency='JPY' rate='175.2'/><Cube currency='USD' rate='1.1205'/>"
        #expect(Divisa.usdPorEuro(deXML: xml) == 1.1205)
        #expect(Divisa.usdPorEuro(deXML: "<nada/>") == nil)
    }

    @Test func estadoDeClaude() throws {
        let json = #"{"status":{"indicator":"minor","description":"Minor"},"incidents":[{"name":"Elevated errors on Opus"}]}"#
        let e = try #require(EstadoClaude.decodificar(Data(json.utf8)))
        #expect(e.nivel == .menor)
        #expect(e.incidencias == ["Elevated errors on Opus"])
        #expect(EstadoClaude.decodificar(Data("{}".utf8)) == nil)
    }

    @Test func avisosUnaVezPorVentanaYUmbral() throws {
        let reinicio = Fechas.parsear("2026-10-25T22:00:00Z")!
        let uso = Uso(limites: [
            Limite(tipo: "session", grupo: "session", porcentaje: 40, severidad: "normal", reinicio: reinicio, modelo: nil),
            Limite(tipo: "weekly_all", grupo: "weekly", porcentaje: 82, severidad: "normal", reinicio: reinicio, modelo: nil),
        ], gasto: nil)
        let avisos = Avisos.pendientes(uso, avisados: [])
        #expect(avisos.map(\.clave) == ["weekly_all.\(Int(reinicio.timeIntervalSince1970)).80"])
        #expect(Avisos.pendientes(uso, avisados: Set(avisos.map(\.clave))).isEmpty)
    }

    @Test func avisaTambienDeLaSemanaDeUnModelo() throws {
        let reinicio = Fechas.parsear("2026-11-01T22:00:00Z")!
        let uso = Uso(limites: [
            Limite(tipo: "weekly_all", grupo: "weekly", porcentaje: 68, severidad: "normal", reinicio: reinicio, modelo: nil),
            Limite(tipo: "weekly_scoped", grupo: "weekly", porcentaje: 96, severidad: "normal", reinicio: reinicio, modelo: "Fable"),
        ], gasto: nil)
        let avisos = Avisos.pendientes(uso, avisados: [])
        #expect(avisos.map(\.clave) == ["weekly_scoped.Fable.\(Int(reinicio.timeIntervalSince1970)).95"])
        #expect(avisos.first?.texto.hasPrefix("Semana · Fable: 96 % usado") == true)
    }

    @Test func cuentaDesdeLaConfig() throws {
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("claude-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: f) }
        try Data(#"{"oauthAccount":{"emailAddress":"a@b.c"}}"#.utf8).write(to: f)
        #expect(Cuenta.leer(config: f, plan: "max") == Cuenta(correo: "a@b.c", plan: "Max"))
    }
}
