/// Lo que `clean` y `optimize` pueden hacer como administrador (contracts/v1.md §5.8).
public enum AdminTask {
    /// `detail` de lo que no se hizo porque se cerró el diálogo.
    public static let cancelled = "admin_cancelled"

    static let ids: Set<String> = [
        "system", "network_optimization", "network_stack_optimize", "disk_permissions_repair",
        "spotlight_index_optimize", "periodic_maintenance",
    ]

    /// Se hará si el usuario da permiso: pendiente, pide administrador y Crewdeck sabe hacerlo.
    public static func isOffered(_ item: ActionItem) -> Bool {
        item.needsPrivileges && item.status == .pending && ids.contains(item.id)
    }
}
