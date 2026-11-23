import AppKit
import CuotaCore
import SwiftUI

@MainActor
final class Controlador: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let menu = NSMenu()
    private let registro = Registro()
    private let ajustes = UserDefaults.standard

    private var uso: Uso?
    private var actualizado: Date?
    private var error: ErrorCuota?
    private var cuenta: Cuenta?
    private var resumen: Resumen?
    private var estado: EstadoClaude?
    private var intervalo = Intervalo()
    private var temporizador: Timer?
    private var enCurso = false

    private let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("cuota/ultimo.json")
    private let fuente = NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)

    private var usdPorEuro: Double? {
        let v = ajustes.double(forKey: "usdPorEuro")
        return v > 0 ? v : nil
    }

    private var avisosActivos: Bool {
        get { ajustes.object(forKey: "avisos") as? Bool ?? true }
        set { ajustes.set(newValue, forKey: "avisos") }
    }

    func arrancar() {
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        item.button?.image = NSImage(systemSymbolName: "gauge.with.dots.needle.33percent", accessibilityDescription: "Uso de Claude")
        item.button?.imagePosition = .imageLeading
        cargarCache()
        pintar()
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(despertar), name: NSWorkspace.didWakeNotification, object: nil)
        actualizar()
    }

    // MARK: - Consulta

    @objc private func despertar() {
        // Al despertar, la red tarda unos segundos en volver.
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in self?.actualizar() }
    }

    @objc private func actualizar() {
        guard !enCurso else { return }
        enCurso = true
        let fechaDivisa = ajustes.object(forKey: "usdPorEuroFecha") as? Date
        let pedirDivisa = fechaDivisa.map { Date().timeIntervalSince($0) > 12 * 3600 } ?? true
        let registro = self.registro
        Task {
            // Las cuatro fuentes son independientes: van en paralelo.
            async let respuesta = Self.pedirUso()
            async let consumos = registro.escanear()
            async let estadoClaude = EstadoClaude.pedir()
            async let divisa: Double? = pedirDivisa ? Divisa.pedir() : nil
            let (r, c, e, d) = await (respuesta, consumos, estadoClaude, divisa)

            switch r.resultado {
            case .success(let (nuevo, data)):
                uso = nuevo
                actualizado = Date()
                error = nil
                intervalo.exito()
                guardarCache(data)
                avisar(nuevo)
            case .failure(let fallo):
                error = fallo
                intervalo.fallo(fallo)
            }
            if r.plan != nil || cuenta == nil { cuenta = Cuenta.leer(plan: r.plan ?? cuenta?.plan) }
            if let e { estado = e }
            if let d {
                ajustes.set(d, forKey: "usdPorEuro")
                ajustes.set(Date(), forKey: "usdPorEuroFecha")
            }
            let inicioVentana = uso?.semana?.reinicio.map { $0.addingTimeInterval(-7 * 86400) }
            let titulos = await registro.titulos()
            resumen = await Task.detached { Resumen.calcular(c, titulos: titulos, inicioVentana: inicioVentana) }.value

            enCurso = false
            pintar()
            programar()
        }
    }

    private nonisolated static func pedirUso() async -> (resultado: Result<(Uso, Data), ErrorCuota>, plan: String?) {
        do {
            let credenciales = try await Task.detached { try Credenciales.leerDelLlavero() }.value
            do {
                return (.success(try await Cliente.pedirUso(credenciales)), credenciales.plan)
            } catch let e as ErrorCuota {
                return (.failure(e), credenciales.plan)
            }
        } catch let e as ErrorCuota {
            return (.failure(e), nil)
        } catch {
            return (.failure(.red(error.localizedDescription)), nil)
        }
    }

    private func programar() {
        temporizador?.invalidate()
        let t = Timer(timeInterval: intervalo.actual, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.actualizar() }
        }
        t.tolerance = 30
        RunLoop.main.add(t, forMode: .common)
        temporizador = t
    }

    func menuWillOpen(_ menu: NSMenu) {
        pintar() // refresca los «hace X min» y los tiempos de reinicio
        if case .limitado = error { return }
        if actualizado.map({ Date().timeIntervalSince($0) > 60 }) ?? true { actualizar() }
    }

    // MARK: - Avisos

    private func avisar(_ uso: Uso) {
        guard avisosActivos else { return }
        var avisados = Set(ajustes.stringArray(forKey: "avisados") ?? [])
        for aviso in Avisos.pendientes(uso, avisados: avisados) {
            notificar(aviso.texto)
            avisados.insert(aviso.clave)
        }
        ajustes.set(Array(avisados.sorted().suffix(40)), forKey: "avisados")
    }

    /// osascript en vez de UserNotifications: no exige firmar la app ni pedir permiso propio.
    private func notificar(_ texto: String) {
        let escapado = texto.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        p.arguments = ["-e", "display notification \"\(escapado)\" with title \"Cuota\" sound name \"Glass\""]
        try? p.run()
    }

    // MARK: - Caché en disco (para tener datos nada más arrancar)

    private func cargarCache() {
        guard let data = try? Data(contentsOf: cache), let u = try? Uso.decodificar(data) else { return }
        uso = u
        actualizado = (try? FileManager.default.attributesOfItem(atPath: cache.path))?[.modificationDate] as? Date
    }

    private func guardarCache(_ data: Data) {
        try? FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: cache, options: .atomic)
    }

    // MARK: - Pintado

    private func pintar() {
        let ahora = Date()
        let nivel = uso?.semana.map(Formato.nivel) ?? .normal
        let titulo = (uso.map(Formato.titulo) ?? "—") + (error == nil ? "" : " ⚠︎")
        var atributos: [NSAttributedString.Key: Any] = [.font: fuente]
        switch nivel {
        case .normal: break
        case .aviso: atributos[.foregroundColor] = NSColor.systemOrange
        case .critico: atributos[.foregroundColor] = NSColor.systemRed
        }
        item.button?.attributedTitle = NSAttributedString(string: " " + titulo, attributes: atributos)
        item.button?.toolTip = error?.descripcion ?? "Uso de Claude esta semana"

        menu.removeAllItems()
        menu.addItem(vista(Cabecera(cuenta: cuenta, actualizado: actualizado, ahora: ahora)))
        if let error { menu.addItem(vista(Nota(texto: error.descripcion, color: .orange))) }
        menu.addItem(.separator())

        if let uso {
            for l in uso.limites { menu.addItem(vista(TarjetaLimite(limite: l, ahora: ahora))) }
            if let g = uso.gasto { menu.addItem(vista(Nota(texto: Formato.gasto(g)))) }
            menu.addItem(.separator())
        }

        if let resumen, resumen.ultimos30.tokens > 0 {
            menu.addItem(vista(BloqueCoste(resumen: resumen, usdPorEuro: usdPorEuro, ahora: ahora)))
            menu.addItem(submenu("Coste por proyecto (30 días)", resumen.porProyecto))
            menu.addItem(submenu("Coste por modelo (30 días)", resumen.porModelo))
            menu.addItem(submenu("Coste por tipo de token (30 días)", resumen.porTipo))
            menu.addItem(submenu("Coste por agente (30 días)", resumen.porAgente))
            menu.addItem(submenu("Coste por skill (30 días)", resumen.porSkill))
            menu.addItem(submenu("Sesiones más caras (30 días)", resumen.porSesion))
            menu.addItem(.separator())
        }

        menu.addItem(filaEstado())
        menu.addItem(.separator())
        menu.addItem(accion("Actualizar ahora", #selector(actualizar), tecla: "r"))
        menu.addItem(accion("Abrir el uso en claude.ai", #selector(abrirUso), tecla: ""))
        let avisos = accion("Avisar al 80 % y al 95 %", #selector(alternarAvisos), tecla: "")
        avisos.state = avisosActivos ? .on : .off
        menu.addItem(avisos)
        menu.addItem(.separator())
        menu.addItem(accion("Salir de Cuota", #selector(salir), tecla: "q"))
    }

    private func vista<V: View>(_ contenido: V) -> NSMenuItem {
        let hosting = NSHostingView(rootView: contenido
            .frame(width: anchoMenu, alignment: .leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 5))
        hosting.frame = NSRect(origin: .zero, size: hosting.fittingSize)
        let i = NSMenuItem()
        i.view = hosting
        return i
    }

    private func submenu(_ titulo: String, _ partidas: [Partida]) -> NSMenuItem {
        let i = NSMenuItem(title: titulo, action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.autoenablesItems = false
        let total = partidas.reduce(0) { $0 + $1.coste.usd }
        for p in partidas.prefix(12) {
            let parte = total > 0 ? Int((p.coste.usd / total * 100).rounded()) : 0
            let texto = "\(Formato.recortar(p.nombre))\t\(Formato.dinero(usd: p.coste.usd, usdPorEuro: usdPorEuro)) · \(parte) % · \(Formato.tokens(p.coste.tokens))"
            let fila = NSMenuItem(title: texto, action: nil, keyEquivalent: "")
            let estilo = NSMutableParagraphStyle()
            estilo.tabStops = [NSTextTab(textAlignment: .right, location: 445)]
            fila.attributedTitle = NSAttributedString(string: texto, attributes: [.font: fuente, .paragraphStyle: estilo])
            if Formato.recortar(p.nombre) != p.nombre { fila.toolTip = p.nombre }
            sub.addItem(fila)
        }
        i.submenu = sub
        return i
    }

    private func filaEstado() -> NSMenuItem {
        let texto = estado?.texto ?? "Estado de Claude desconocido"
        let i = NSMenuItem(title: texto, action: nil, keyEquivalent: "")
        let colorPunto: NSColor
        switch estado?.nivel {
        case .operativo: colorPunto = .systemGreen
        case .menor, .mantenimiento: colorPunto = .systemYellow
        case .mayor: colorPunto = .systemOrange
        case .critico: colorPunto = .systemRed
        case nil: colorPunto = .tertiaryLabelColor
        }
        i.image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 8, weight: .regular).applying(.init(paletteColors: [colorPunto])))
        let sub = NSMenu()
        for incidencia in estado?.incidencias ?? [] {
            let fila = NSMenuItem(title: incidencia, action: nil, keyEquivalent: "")
            fila.isEnabled = false
            sub.addItem(fila)
        }
        if sub.items.count > 0 { sub.addItem(.separator()) }
        sub.addItem(accion("Abrir status.claude.com", #selector(abrirEstado), tecla: ""))
        i.submenu = sub
        return i
    }

    private func accion(_ titulo: String, _ selector: Selector, tecla: String) -> NSMenuItem {
        let i = NSMenuItem(title: titulo, action: selector, keyEquivalent: tecla)
        i.target = self
        return i
    }

    @objc private func abrirUso() { NSWorkspace.shared.open(URL(string: "https://claude.ai/settings/usage")!) }
    @objc private func abrirEstado() { NSWorkspace.shared.open(EstadoClaude.pagina) }
    @objc private func alternarAvisos() { avisosActivos.toggle(); pintar() }
    @objc private func salir() { NSApp.terminate(nil) }
}

/// `Cuota --resumen`: imprime el coste local y sale, sin barra de menús (para depurar).
func imprimirResumen() async {
    let inicio = Date()
    let registro = Registro()
    let consumos = await registro.escanear()
    let lectura = Date().timeIntervalSince(inicio)
    let tasa = await Divisa.pedir()
    let r = Resumen.calcular(consumos, titulos: await registro.titulos())
    func linea(_ t: String, _ c: Coste) -> String {
        "\(t): \(Formato.dinero(usd: c.usd, usdPorEuro: tasa)) · \(Formato.tokens(c.tokens)) tokens"
    }
    print("\(consumos.count) mensajes leídos en \(String(format: "%.2f", lectura)) s")
    print(linea("Hoy", r.hoy))
    print(linea("30 días", r.ultimos30))
    let bloques = [("Proyecto", r.porProyecto), ("Modelo", r.porModelo), ("Tipo de token", r.porTipo),
                   ("Agente", r.porAgente), ("Skill", r.porSkill), ("Sesión", r.porSesion)]
    for (titulo, partidas) in bloques {
        print("\(titulo):")
        for p in partidas.prefix(12) { print(linea("  \(Formato.recortar(p.nombre))", p.coste)) }
    }
}

if CommandLine.arguments.contains("--resumen") {
    let hecho = DispatchSemaphore(value: 0)
    Task.detached { await imprimirResumen(); hecho.signal() }
    hecho.wait()
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let controlador = Controlador()
    controlador.arrancar()
    withExtendedLifetime(controlador) { app.run() }
}
