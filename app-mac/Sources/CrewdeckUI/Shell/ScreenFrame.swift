import SwiftUI

/// Patrón único de pantalla de la ventana principal.
///
/// - **Arriba, fijo:** `header` (título, botones, migas) y los `banners` (avisos). Los banners son compactos
///   (`ErrorBanner` limita su texto), así que no quitan acceso a lo de abajo.
/// - **En medio, flexible:** `content` va en una región que se encoge y desplaza (`ScrollView`). Su alto mínimo
///   es 0: ninguna cantidad de contenido ni de avisos puede hacer la pantalla más alta que la ventana.
/// - **Abajo, fija:** `footer` (barra de acciones, p. ej. la selección del Cartógrafo) siempre dentro de la ventana.
///
/// En las capturas con `ImageRenderer` (`plain`) no hay `ScrollView` (no se dibuja): el contenido va directo.
public struct ScreenFrame<Header: View, Banners: View, Content: View, Footer: View>: View {
    private let plain: Bool
    private let header: Header
    private let banners: Banners
    private let content: Content
    private let footer: Footer

    public init(
        plain: Bool = false,
        @ViewBuilder header: () -> Header,
        @ViewBuilder banners: () -> Banners,
        @ViewBuilder content: () -> Content,
        @ViewBuilder footer: () -> Footer
    ) {
        self.plain = plain
        self.header = header()
        self.banners = banners()
        self.content = content()
        self.footer = footer()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            banners
            region
            footer
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Theme.background)
    }

    @ViewBuilder
    private var region: some View {
        if plain || SnapshotMode.isActive || SnapshotMode.natural {
            VStack(alignment: .leading, spacing: 14) {
                content
                Spacer(minLength: 0)
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) { content }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .frame(minHeight: 0, maxHeight: .infinity)
        }
    }
}
