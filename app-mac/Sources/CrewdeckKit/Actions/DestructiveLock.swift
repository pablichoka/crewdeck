import Foundation

/// Candado global de acciones destructivas (I-06): solo una a la vez en toda la app.
/// Quien llega segundo no espera: se rechaza y la pantalla dice quién tiene el candado.
@MainActor
public final class DestructiveLock {
    public static let shared = DestructiveLock()

    /// Quién modifica el Mac ahora («Barrendero», «Mecánico», «Cartógrafo»); `nil` si nadie.
    public private(set) var holder: String?

    public var isBusy: Bool { holder != nil }

    public init() {}

    /// `true` si el candado era libre y ahora es de `owner`.
    public func acquire(_ owner: String) -> Bool {
        guard holder == nil else { return false }
        holder = owner
        return true
    }

    public func release(_ owner: String) {
        if holder == owner { holder = nil }
    }

    /// Texto del aviso cuando otra acción tiene el candado.
    public func busyMessage() -> String {
        "Ahora mismo \(holder ?? "otro ayudante") está modificando tu Mac. Espera a que termine y vuelve a intentarlo."
    }
}

/// Cierre protegido: cerrar la app durante una acción destructiva pide confirmación (I-06).
/// La decisión es pura; `CrewdeckApp` pone el `NSAlert` en `confirm`.
@MainActor
public enum QuitGuard {
    public static func message(for holder: String) -> String {
        "\(holder) está modificando tu Mac. Si cierras Crewdeck ahora, la operación puede quedar a medias."
    }

    /// `true` si se puede cerrar: nadie tiene el candado, o el usuario confirma.
    public static func shouldQuit(lock: DestructiveLock, confirm: (String) -> Bool) -> Bool {
        guard let holder = lock.holder else { return true }
        return confirm(message(for: holder))
    }
}
