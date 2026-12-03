import Foundation

/// Textos en español de los `id` de `clean` y `optimize` que Mole da en inglés (I-10).
/// Solo presentación; un `id` desconocido se muestra con su `label` tal cual.
public enum Labels {
    public static func name(id: String, label: String) -> String {
        table[id] ?? label
    }

    public static func name(for item: ActionItem) -> String {
        name(id: item.id, label: item.label)
    }

    static let table: [String: String] = [
        // clean (macOS)
        "system": "Sistema",
        "user_essentials": "Archivos esenciales del usuario",
        "app_caches": "Cachés de aplicaciones",
        "browsers": "Navegadores",
        "cloud_office": "Nube y ofimática",
        "developer_tools": "Herramientas de desarrollo",
        "apps_utilities": "Aplicaciones y utilidades",
        "virtualization": "Virtualización",
        "application_support": "Datos de aplicaciones",
        // optimize (macOS)
        "cache_refresh": "Actualizar cachés del Finder",
        "saved_state_cleanup": "Limpiar estados guardados de apps",
        "fix_broken_configs": "Reparar configuraciones rotas",
        "network_optimization": "Renovar cachés de red",
        "sqlite_vacuum": "Optimizar bases de datos",
        "prevent_network_dsstore": "Evitar .DS_Store en red",
        "legacy_overrides_audit": "Revisar ajustes heredados",
        "network_stack_optimize": "Renovar la pila de red",
        "disk_permissions_repair": "Reparar permisos",
        "spotlight_index_optimize": "Optimizar Spotlight",
        "spotlight_orphan_rules_cleanup": "Limpiar reglas huérfanas de Spotlight",
        "periodic_maintenance": "Mantenimiento periódico",
        "shared_file_list_repair": "Reparar listas de ficheros compartidos",
        "disk_verify": "Comprobar el estado del disco",
        "login_items_audit": "Revisar elementos de inicio",
        "quarantine_cleanup": "Limpiar la base de cuarentena",
        "launch_agents_cleanup": "Limpiar agentes de arranque",
        "notification_cleanup": "Limpiar notificaciones",
        "coreduet_cleanup": "Limpiar datos de uso",
    ]
}
