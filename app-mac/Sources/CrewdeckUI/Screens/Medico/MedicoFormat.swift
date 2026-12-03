import CrewdeckKit
import Foundation
import SwiftUI

/// Formato de cifras del Médico (coma decimal, como el resto de la app).
enum MedicoFormat {
    static func decimal(_ value: Double, digits: Int = 1) -> String {
        String(format: "%.\(digits)f", value).replacingOccurrences(of: ".", with: ",")
    }

    static func percent(_ value: Double) -> String { decimal(value) + " %" }

    static func uptime(_ seconds: Int) -> String {
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3600
        let minutes = (seconds % 3600) / 60
        if days > 0 { return "\(days) d \(hours) h" }
        if hours > 0 { return "\(hours) h \(minutes) min" }
        return "\(minutes) min"
    }

    /// `memory.pressure`: `normal` en ok, `warn` en aviso y cualquier otro valor en peligro (3.7).
    static func pressure(_ raw: String) -> (label: String, color: Color) {
        switch raw {
        case "normal": return ("Normal", Theme.ok)
        case "warn": return ("Aviso", Theme.warning)
        case "critical": return ("Crítica", Theme.danger)
        default: return (raw, Theme.danger)
        }
    }

    /// Color del anillo de salud.
    static func healthColor(_ score: Int) -> Color {
        score >= 75 ? Theme.ok : (score >= 50 ? Theme.warning : Theme.danger)
    }

    /// Color de una barra de uso: verde del Médico hasta el 75 %, aviso hasta el 90 % y peligro por encima.
    static func usageColor(_ fraction: Double) -> Color {
        fraction >= 0.9 ? Theme.danger : (fraction >= 0.75 ? Theme.warning : Theme.green)
    }

    static func bytes(_ value: Int?) -> String? { value.map(Bytes.format) }

    /// Textos fijos que Mole manda en inglés (estado de batería, salud, avisos de GPU y Bluetooth).
    /// Lo que no está en la tabla (nombres de dispositivos, procesos) se deja tal cual.
    private static let glossary: [String: String] = [
        "excellent": "Excelente", "good": "Buena", "fair": "Regular", "poor": "Mala", "critical": "Crítica",
        "normal": "Normal", "service recommended": "Servicio recomendado", "check battery": "Revisar batería",
        "memory pressure": "presión de memoria", "memory": "memoria", "disk": "disco", "cpu": "CPU",
        "charged": "cargada", "charging": "cargando", "discharging": "descargando",
        "finishing charge": "terminando de cargar", "ac power": "conectada a la red",
        "no gpu metrics available": "Sin métricas de GPU",
        "install nvidia-smi or use platform-specific metrics": "Instala nvidia-smi o usa métricas de la plataforma",
        "no bluetooth info": "Sin información de Bluetooth",
    ]

    /// Traduce un texto de Mole al español; la parte antes y después de «: » se traduce por separado.
    static func spanish(_ raw: String) -> String {
        let parts = raw.components(separatedBy: ": ")
        guard parts.count > 1 else { return glossary[raw.lowercased()] ?? raw }
        return parts.map { glossary[$0.lowercased()] ?? $0 }.joined(separator: ": ")
    }
}

/// Filas de «Equipo»: solo los campos que el contrato da; un `null` no se pinta.
extension Status {
    var equipmentRows: [(name: String, value: String)] {
        let rows: [(String, String?)] = [
            ("Nombre", host),
            ("Sistema", hardware.osVersion ?? platform),
            ("Modelo", hardware.model),
            ("Procesador", hardware.cpuModel),
            ("Memoria", hardware.totalRam),
            ("Disco", hardware.diskSize),
            ("Pantalla", hardware.refreshRate),
            ("Encendido", MedicoFormat.uptime(uptimeSeconds)),
            ("Procesos", procs.map(String.init)),
            ("Temperatura", temperatureC.map { MedicoFormat.decimal($0) + " °C" }),
            ("Último reinicio", restartReason),
            ("Lectura", collectedAt),
        ]
        return rows.compactMap { row in row.1.map { (row.0, $0) } }
    }
}
