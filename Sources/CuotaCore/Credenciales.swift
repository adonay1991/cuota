import Foundation

/// Token OAuth de Claude Code. Solo se usa para leer el uso: la app nunca lo renueva,
/// porque renovar rota el refresh token e invalidaría la sesión de Claude Code.
public struct Credenciales: Sendable {
    public let token: String
    public let caduca: Date?
    public let plan: String?

    public init(token: String, caduca: Date?, plan: String?) {
        self.token = token
        self.caduca = caduca
        self.plan = plan
    }

    public func caducado(en ahora: Date = Date()) -> Bool {
        guard let caduca else { return false }
        return caduca <= ahora
    }

    /// Formato de la entrada `Claude Code-credentials`: `{"claudeAiOauth": {...}}`.
    public static func decodificar(_ data: Data) throws -> Credenciales {
        guard
            let raiz = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            let oauth = raiz["claudeAiOauth"] as? [String: Any],
            let token = oauth["accessToken"] as? String, !token.isEmpty
        else { throw ErrorCuota.sinCredenciales }
        let caduca = (oauth["expiresAt"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
        return Credenciales(token: token, caduca: caduca, plan: oauth["subscriptionType"] as? String)
    }

    /// Lee la entrada con `/usr/bin/security` y no con Security.framework. La ACL que
    /// escribe Claude Code solo autoriza a esa herramienta, y la conserva cada vez que
    /// rota el token: así no hay avisos del llavero ni accesos revocados.
    public static func leerDelLlavero(servicio: String = "Claude Code-credentials") throws -> Credenciales {
        let proceso = Process()
        proceso.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        proceso.arguments = ["find-generic-password", "-s", servicio, "-w"]
        let salida = Pipe()
        proceso.standardOutput = salida
        proceso.standardError = FileHandle.nullDevice
        try proceso.run()
        let data = salida.fileHandleForReading.readDataToEndOfFile()
        proceso.waitUntilExit()
        guard proceso.terminationStatus == 0 else { throw ErrorCuota.sinCredenciales }
        return try decodificar(data)
    }
}
