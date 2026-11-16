import Foundation
import Testing
@testable import CuotaCore

// Recorte de una respuesta real de /api/oauth/usage (23-10-2026), con campos que la app ignora.
let respuestaReal = """
{
 "five_hour": {"utilization": 1.0, "resets_at": "2026-10-23T12:10:00.116749+00:00"},
 "seven_day_opus": null,
 "iguana_necktie": null,
 "limits": [
  {"kind": "session", "group": "session", "percent": 1, "severity": "normal",
   "resets_at": "2026-10-23T12:10:00.116749+00:00", "scope": null, "is_active": false},
  {"kind": "weekly_all", "group": "weekly", "percent": 54, "severity": "normal",
   "resets_at": "2026-10-25T22:00:00.116818+00:00", "scope": null, "is_active": true},
  {"kind": "weekly_scoped", "group": "weekly", "percent": 49, "severity": "warning",
   "resets_at": "2026-10-25T22:00:00.117058+00:00",
   "scope": {"model": {"id": null, "display_name": "Fable"}, "surface": null}, "is_active": false}
 ],
 "spend": {
  "used": {"amount_minor": 0, "currency": "EUR", "exponent": 2},
  "limit": {"amount_minor": 17000, "currency": "EUR", "exponent": 2},
  "percent": 0, "severity": "normal", "enabled": false
 }
}
"""

func fecha(_ s: String) -> Date { Fechas.parsear(s)! }

@Suite struct Decodificacion {
    @Test func respuestaRealCompleta() throws {
        let uso = try Uso.decodificar(Data(respuestaReal.utf8))
        #expect(uso.limites.count == 2)
        #expect(uso.sesion == nil)
        #expect(uso.semana?.porcentaje == 54)
        #expect(uso.semana?.activo == true)
        #expect(uso.limites[1].modelo == "Fable")
        #expect(uso.limites[1].severidad == "warning")
        #expect(uso.gasto?.limite?.valor == 170)
        #expect(uso.gasto?.activo == false)
    }

    @Test func fechasConMicrosegundos() {
        let f = Fechas.parsear("2026-10-23T12:10:00.116749+00:00")
        #expect(f == Date(timeIntervalSince1970: 1_792_757_400))
        #expect(Fechas.parsear("2026-10-23T12:10:00Z") == f)
        #expect(Fechas.parsear("ayer") == nil)
    }

    @Test func gastoConFormaNuevaNoRompeLaRespuesta() throws {
        let json = #"{"limits": [], "spend": {"used": "raro"}}"#
        let uso = try Uso.decodificar(Data(json.utf8))
        #expect(uso.gasto == nil)
    }

    @Test func planSinVentanaDeCincoHoras() throws {
        // Respuesta real del 31-10-2026: el plan ya no tiene sesión de 5 h, pero la API
        // sigue mandando un `session` con su ventana abierta.
        let json = """
        {"limits": [
          {"kind": "session", "group": "session", "percent": 0, "severity": "normal",
           "resets_at": "2026-10-31T19:00:00.199351+00:00", "scope": null, "is_active": false},
          {"kind": "weekly_all", "group": "weekly", "percent": 68, "severity": "normal",
           "resets_at": "2026-11-01T21:59:59.779721+00:00", "scope": null, "is_active": true},
          {"kind": "weekly_scoped", "group": "weekly", "percent": 53, "severity": "normal",
           "resets_at": "2026-11-01T21:59:59.779884+00:00",
           "scope": {"model": {"id": null, "display_name": "Fable"}, "surface": null}, "is_active": false}
        ]}
        """
        let uso = try Uso.decodificar(Data(json.utf8))
        #expect(uso.sesion == nil)
        #expect(uso.limites.map(Formato.nombre) == ["Semana", "Semana · Fable"])
        #expect(Formato.titulo(uso) == "68%")
        #expect(Avisos.pendientes(uso, avisados: []).isEmpty)
    }

    @Test func laSesionSoloSePintaSiFrena() {
        func sesion(_ p: Double, _ s: String = "normal", activo: Bool = false) -> Limite {
            Limite(tipo: "session", grupo: "session", porcentaje: p, severidad: s, reinicio: Date(), modelo: nil, activo: activo)
        }
        #expect(!sesion(40).vigente)
        #expect(sesion(40, activo: true).vigente)
        #expect(sesion(90, "warning").vigente)
        let fable = Limite(tipo: "weekly_scoped", grupo: "weekly", porcentaje: 53, severidad: "normal", reinicio: nil, modelo: "Fable")
        #expect(fable.vigente)
    }

    @Test func sinLimitesEsUsoVacio() throws {
        let uso = try Uso.decodificar(Data("{}".utf8))
        #expect(uso.limites.isEmpty)
        #expect(Formato.titulo(uso) == "—")
    }
}

@Suite struct CredencialesTests {
    @Test func entradaDelLlavero() throws {
        let json = #"{"claudeAiOauth": {"accessToken": "tok", "refreshToken": "r", "expiresAt": 1792750469336, "subscriptionType": "max"}}"#
        let c = try Credenciales.decodificar(Data(json.utf8))
        #expect(c.token == "tok")
        #expect(c.plan == "max")
        #expect(c.caducado(en: Date(timeIntervalSince1970: 1_792_750_000)) == false)
        #expect(c.caducado(en: Date(timeIntervalSince1970: 1_792_751_000)) == true)
    }

    @Test func sinTokenEsError() {
        #expect(throws: ErrorCuota.sinCredenciales) {
            try Credenciales.decodificar(Data(#"{"claudeAiOauth": {}}"#.utf8))
        }
        #expect(throws: ErrorCuota.sinCredenciales) {
            try Credenciales.decodificar(Data("no es json".utf8))
        }
    }

    @Test func laPeticionLlevaLasCabeceras() {
        let r = Cliente.peticion(token: "tok")
        #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer tok")
        #expect(r.value(forHTTPHeaderField: "anthropic-beta") == "oauth-2025-04-20")
    }
}

@Suite struct FormatoTests {
    let ahora = fecha("2026-10-23T07:10:00Z")

    var uso: Uso { try! Uso.decodificar(Data(respuestaReal.utf8)) }

    @Test func titulo() {
        #expect(Formato.titulo(uso) == "54%")
    }

    @Test func nombres() {
        let sesion = Limite(tipo: "session", grupo: "session", porcentaje: 1, severidad: "normal", reinicio: nil, modelo: nil)
        #expect((uso.limites + [sesion]).map(Formato.nombre) == ["Semana", "Semana · Fable", "Sesión (5 h)"])
    }

    @Test func ritmoSemanal() throws {
        // Reinicio el 25 a las 22:00 UTC; el 23 a las 07:10 han pasado 4 d 9 h 10 min de 7 d → 62,6 %.
        let semana = try #require(uso.semana)
        let esperado = try #require(Formato.esperado(semana, ahora: ahora))
        #expect(abs(esperado - 62.6) < 0.1)
        #expect(abs(Formato.ritmo(semana, ahora: ahora)! - (54 - esperado)) < 0.001)
    }

    @Test func esperadoAcotado() {
        let l = Limite(tipo: "session", grupo: "session", porcentaje: 10, severidad: "normal",
                       reinicio: ahora.addingTimeInterval(-60), modelo: nil)
        #expect(Formato.esperado(l, ahora: ahora) == 100)
        let sinVentana = Limite(tipo: "otro", grupo: "otro", porcentaje: 10, severidad: "normal", reinicio: ahora, modelo: nil)
        #expect(Formato.ritmo(sinVentana, ahora: ahora) == nil)
    }

    @Test func niveles() {
        func l(_ p: Double, _ s: String = "normal") -> Limite {
            Limite(tipo: "session", grupo: "session", porcentaje: p, severidad: s, reinicio: nil, modelo: nil)
        }
        #expect(Formato.nivel(l(10)) == .normal)
        #expect(Formato.nivel(l(85)) == .aviso)
        #expect(Formato.nivel(l(96)) == .critico)
        #expect(Formato.nivel(l(10, "warning")) == .aviso)
        #expect(Formato.nivel(l(10, "critical")) == .critico)
    }

    @Test func lineaDeSemana() throws {
        let semana = try #require(uso.semana)
        let linea = Formato.linea(semana, ahora: ahora)
        #expect(linea.hasPrefix("Semana: 54 % · reinicio "))
        #expect(linea.hasSuffix("ritmo −9 %"))
    }

    @Test func reinicioRelativo() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Madrid")!
        let base = fecha("2026-10-23T07:10:00Z")
        #expect(Formato.reinicio(fecha("2026-10-23T12:10:00Z"), ahora: base, calendario: cal).hasPrefix("hoy "))
        #expect(Formato.reinicio(fecha("2026-10-24T12:10:00Z"), ahora: base, calendario: cal).hasPrefix("mañana "))
    }

    @Test func gastoEnEuros() throws {
        let g = try #require(uso.gasto)
        let texto = Formato.gasto(g)
        #expect(texto.contains("170,00"))
        #expect(texto.contains("€"))
        #expect(texto.hasSuffix("(desactivados)"))
    }

    @Test func hace() {
        #expect(Formato.hace(ahora.addingTimeInterval(-30), ahora: ahora) == "hace un momento")
        #expect(Formato.hace(ahora.addingTimeInterval(-300), ahora: ahora) == "hace 5 min")
        #expect(Formato.hace(ahora.addingTimeInterval(-7200), ahora: ahora) == "hace 2 h")
    }
}

@Suite struct IntervaloTests {
    @Test func backoffTras429() {
        var i = Intervalo()
        i.fallo(.limitado(reintentarEn: nil))
        #expect(i.actual == 600)
        i.fallo(.limitado(reintentarEn: nil))
        i.fallo(.limitado(reintentarEn: nil))
        i.fallo(.limitado(reintentarEn: nil))
        #expect(i.actual == Intervalo.maximo)
        i.exito()
        #expect(i.actual == Intervalo.base)
    }

    @Test func respetaRetryAfterDentroDeLosTopes() {
        var i = Intervalo()
        i.fallo(.limitado(reintentarEn: 900))
        #expect(i.actual == 900)
        i.fallo(.limitado(reintentarEn: 10))
        #expect(i.actual == Intervalo.base)
    }

    @Test func otrosErroresNoCambianElIntervalo() {
        var i = Intervalo()
        i.fallo(.red("caído"))
        i.fallo(.http(500))
        #expect(i.actual == Intervalo.base)
    }
}
