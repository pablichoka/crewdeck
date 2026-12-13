import CrewdeckKit
import SwiftUI

extension CartografoModel {
    /// «Mover a la Papelera…»: abre la hoja si todo lo marcado se puede mover (I-07).
    public func requestTrash() {
        trash.request(items: selectedItems, root: currentPath)
    }

}

/// Hoja de confirmación de la Papelera (3.9) del Cartógrafo.
struct CartografoTrashSheet: View {
    let model: CartografoModel

    var body: some View {
        if let pending = model.trash.pending {
            ConfirmSheet(
                summary: pending.summary, accent: Route.cartografo.accent,
                onConfirm: { Task { await model.confirmTrash() } }, onCancel: { model.trash.dismiss() })
        }
    }
}
