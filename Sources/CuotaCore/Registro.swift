import Foundation

/// Un mensaje del asistente con su uso de tokens, sacado de los logs de Claude Code.
public struct Consumo: Codable, Sendable, Equatable {
    public let fecha: Date
    public let modelo: String
    public let proyecto: String
    public let entrada: Int
    public let salida: Int
    public let escritura5m: Int
    public let escritura1h: Int
    public let lectura: Int
    public let rapido: Bool

    public init(fecha: Date, modelo: String, proyecto: String, entrada: Int = 0, salida: Int = 0,
                escritura5m: Int = 0, escritura1h: Int = 0, lectura: Int = 0, rapido: Bool = false) {
        self.fecha = fecha
        self.modelo = modelo
        self.proyecto = proyecto
        self.entrada = entrada
        self.salida = salida
        self.escritura5m = escritura5m
        self.escritura1h = escritura1h
        self.lectura = lectura
        self.rapido = rapido
    }

    public var tokens: Int { entrada + salida + escritura5m + escritura1h + lectura }
}

public enum LectorLog {
    static let marcaUsage = Data(#""usage""#.utf8)

    static let marcaCwd = Data(#""cwd""#.utf8)

    /// Directorio de trabajo de una línea, si lo trae.
    public static func cwd(deLinea linea: Data) -> String? {
        guard linea.range(of: marcaCwd) != nil,
              let d = (try? JSONSerialization.jsonObject(with: linea)) as? [String: Any]
        else { return nil }
        return d["cwd"] as? String
    }

    /// Interpreta una línea JSONL. Devuelve la clave de deduplicación (`message.id` +
    /// `requestId`: Claude Code escribe una línea por bloque de contenido, todas con el
    /// mismo uso) y el consumo, o `nil` si la línea no es un mensaje del asistente con uso.
    /// `proyecto` fija el proyecto de la sesión; sin él se deduce del `cwd` de la línea.
    public static func consumo(deLinea linea: Data, proyecto fijo: String? = nil) -> (clave: String, consumo: Consumo)? {
        // Filtro barato antes de parsear: la mayoría de líneas son resultados de herramientas.
        guard linea.range(of: marcaUsage) != nil,
              let d = (try? JSONSerialization.jsonObject(with: linea)) as? [String: Any],
              d["type"] as? String == "assistant",
              let m = d["message"] as? [String: Any],
              let u = m["usage"] as? [String: Any],
              let modelo = m["model"] as? String, modelo != "<synthetic>",
              let ts = d["timestamp"] as? String, let fecha = Fechas.parsear(ts)
        else { return nil }
        let id = (m["id"] as? String) ?? (d["uuid"] as? String) ?? ts
        let clave = "\(id):\(d["requestId"] as? String ?? "")"

        func n(_ v: Any?) -> Int { (v as? NSNumber)?.intValue ?? 0 }
        let creacion = n(u["cache_creation_input_tokens"])
        var e5m = creacion, e1h = 0
        if let desglose = u["cache_creation"] as? [String: Any] {
            e5m = n(desglose["ephemeral_5m_input_tokens"])
            e1h = n(desglose["ephemeral_1h_input_tokens"])
            // Si el desglose no cuadra con el total, lo que falte se cobra como 5 min.
            if e5m + e1h < creacion { e5m += creacion - e5m - e1h }
        }
        let c = Consumo(
            fecha: fecha, modelo: modelo, proyecto: fijo ?? proyecto(deCwd: d["cwd"] as? String),
            entrada: n(u["input_tokens"]), salida: n(u["output_tokens"]),
            escritura5m: e5m, escritura1h: e1h, lectura: n(u["cache_read_input_tokens"]),
            rapido: (u["speed"] as? String) == "fast")
        return (clave, c)
    }

    /// Nombre corto del proyecto. Los worktrees (`orvian-wt/286581-…`) cuentan para su repo.
    public static func proyecto(deCwd cwd: String?, inicio: String = NSHomeDirectory()) -> String {
        guard let cwd, !cwd.isEmpty else { return "desconocido" }
        if cwd == inicio { return "~" }
        if cwd.contains("/T/") || cwd.hasPrefix("/private/tmp") || cwd.hasPrefix("/tmp") { return "temporal" }
        let trozos = cwd.split(separator: "/").map(String.init)
        if let wt = trozos.firstIndex(where: { $0.hasSuffix("-wt") }) {
            return String(trozos[wt].dropLast(3))
        }
        return trozos.last ?? cwd
    }
}

/// Lee los logs de Claude Code de forma incremental: recuerda hasta qué byte leyó cada
/// fichero y solo procesa lo nuevo. El estado se guarda en disco entre arranques.
///
/// Cada sesión cuenta para el proyecto donde arrancó (el primer `cwd` del fichero): el
/// `cwd` de cada mensaje cambia en cuanto la sesión hace `cd` a `src/` o a `~/.claude`.
public actor Registro {
    struct Fichero: Codable {
        var leido: UInt64 = 0
        var proyecto: String?
    }

    struct Estado: Codable {
        var ficheros: [String: Fichero] = [:]
        var consumos: [String: Consumo] = [:]
    }

    public static let retencion: TimeInterval = 35 * 86400

    let raiz: URL
    let archivo: URL
    var estado = Estado()
    var cargado = false

    public init(
        raiz: URL = URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent(".claude/projects"),
        archivo: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("cuota/registro-v2.plist")
    ) {
        self.raiz = raiz
        self.archivo = archivo
    }

    /// Escanea lo nuevo y devuelve todos los consumos de los últimos 35 días.
    public func escanear(ahora: Date = Date()) -> [Consumo] {
        if !cargado {
            if let data = try? Data(contentsOf: archivo),
               let e = try? PropertyListDecoder().decode(Estado.self, from: data) { estado = e }
            cargado = true
        }
        let limite = ahora.addingTimeInterval(-Self.retencion)
        var vistos = Set<String>()
        var cambios = false

        let claves: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        let enumerador = FileManager.default.enumerator(at: raiz, includingPropertiesForKeys: claves)
        while let url = enumerador?.nextObject() as? URL {
            guard url.pathExtension == "jsonl",
                  let v = try? url.resourceValues(forKeys: Set(claves)), v.isRegularFile == true,
                  let mtime = v.contentModificationDate, mtime >= limite,
                  let tamano = v.fileSize.map(UInt64.init)
            else { continue }
            let ruta = url.path
            vistos.insert(ruta)
            var fichero = estado.ficheros[ruta] ?? Fichero()
            if tamano < fichero.leido { fichero = Fichero() } // truncado o reescrito
            guard tamano > fichero.leido else { continue }
            leer(url, &fichero)
            estado.ficheros[ruta] = fichero
            cambios = true
        }

        let antes = estado.consumos.count
        estado.consumos = estado.consumos.filter { $0.value.fecha >= limite }
        let ficheros = estado.ficheros.count
        estado.ficheros = estado.ficheros.filter { vistos.contains($0.key) }
        if cambios || antes != estado.consumos.count || ficheros != estado.ficheros.count { guardar() }
        return Array(estado.consumos.values)
    }

    /// Procesa las líneas completas a partir de lo ya leído. Una línea sin salto final se
    /// deja para la próxima vez: Claude Code puede estar escribiéndola.
    private func leer(_ url: URL, _ fichero: inout Fichero) {
        guard let h = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? h.close() }
        guard (try? h.seek(toOffset: fichero.leido)) != nil, let data = try? h.readToEnd(),
              let ultimo = data.lastIndex(of: 0x0A)
        else { return }
        var inicio = data.startIndex
        while inicio <= ultimo {
            let fin = data[inicio...ultimo].firstIndex(of: 0x0A) ?? ultimo
            if fin > inicio {
                let linea = data.subdata(in: inicio..<fin)
                if fichero.proyecto == nil, let cwd = LectorLog.cwd(deLinea: linea) {
                    fichero.proyecto = LectorLog.proyecto(deCwd: cwd)
                }
                if let (clave, c) = LectorLog.consumo(deLinea: linea, proyecto: fichero.proyecto) {
                    estado.consumos[clave] = c
                }
            }
            inicio = fin + 1
        }
        fichero.leido += UInt64(ultimo - data.startIndex + 1)
    }

    private func guardar() {
        try? FileManager.default.createDirectory(at: archivo.deletingLastPathComponent(), withIntermediateDirectories: true)
        let codificador = PropertyListEncoder()
        codificador.outputFormat = .binary
        if let data = try? codificador.encode(estado) { try? data.write(to: archivo, options: .atomic) }
    }
}

public struct Coste: Sendable, Equatable {
    public var usd: Double = 0
    public var tokens: Int = 0
    /// Tokens de modelos sin tarifa conocida: cuentan en tokens, no en coste.
    public var sinTarifa: Int = 0

    public init(usd: Double = 0, tokens: Int = 0, sinTarifa: Int = 0) {
        self.usd = usd
        self.tokens = tokens
        self.sinTarifa = sinTarifa
    }

    mutating func sumar(_ c: Consumo) {
        tokens += c.tokens
        if let usd = Tarifas.costeUSD(c) { self.usd += usd } else { sinTarifa += c.tokens }
    }
}

public struct Partida: Sendable, Equatable {
    public let nombre: String
    public let coste: Coste
}

public struct Dia: Sendable, Equatable {
    public let fecha: Date
    public let usd: Double
}

public struct Resumen: Sendable, Equatable {
    public let hoy: Coste
    public let ventana: Coste?
    public let ultimos30: Coste
    /// 30 días, del más antiguo a hoy, incluidos los días sin consumo.
    public let porDia: [Dia]
    public let porProyecto: [Partida]
    public let porModelo: [Partida]

    public static func calcular(_ consumos: [Consumo], ahora: Date = Date(), inicioVentana: Date? = nil,
                                calendario: Calendar = .current) -> Resumen {
        let hoy0 = calendario.startOfDay(for: ahora)
        let desde30 = calendario.date(byAdding: .day, value: -29, to: hoy0)!
        var hoy = Coste(), ventana = Coste(), total = Coste()
        var dias: [Date: Double] = [:]
        var proyectos: [String: Coste] = [:], modelos: [String: Coste] = [:]
        for c in consumos where c.fecha >= desde30 && c.fecha <= ahora {
            total.sumar(c)
            if c.fecha >= hoy0 { hoy.sumar(c) }
            if let inicioVentana, c.fecha >= inicioVentana { ventana.sumar(c) }
            dias[calendario.startOfDay(for: c.fecha), default: 0] += Tarifas.costeUSD(c) ?? 0
            proyectos[c.proyecto, default: Coste()].sumar(c)
            modelos[Tarifas.nombre(c.modelo), default: Coste()].sumar(c)
        }
        let porDia = (0..<30).map { i -> Dia in
            let f = calendario.date(byAdding: .day, value: i, to: desde30)!
            return Dia(fecha: f, usd: dias[f] ?? 0)
        }
        func ordenar(_ d: [String: Coste]) -> [Partida] {
            d.map { Partida(nombre: $0.key, coste: $0.value) }
                .sorted { ($0.coste.usd, $0.coste.tokens) > ($1.coste.usd, $1.coste.tokens) }
        }
        return Resumen(hoy: hoy, ventana: inicioVentana == nil ? nil : ventana, ultimos30: total,
                       porDia: porDia, porProyecto: ordenar(proyectos), porModelo: ordenar(modelos))
    }
}
