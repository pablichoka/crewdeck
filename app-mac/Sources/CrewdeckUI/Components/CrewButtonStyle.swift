import SwiftUI

/// Botón «pegatina»: crema con contorno negro (el acento al pulsar); el destructivo es rojo con texto en tinta (3.1).
/// Dibujado en SwiftUI puro para que también salga en las capturas (`ImageRenderer`).
public struct CrewButtonStyle: ButtonStyle {
    let accent: Color
    let destructive: Bool

    public init(accent: Color = Theme.green, destructive: Bool = false) {
        self.accent = accent
        self.destructive = destructive
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Typography.ui(13, semibold: true))
            .foregroundStyle(destructive ? Theme.ink : Theme.text)
            .padding(.horizontal, 12)
            .frame(height: 32)
            .sticker(destructive ? Theme.dangerFill : (configuration.isPressed ? accent : Theme.cream), radius: 10)
    }
}

/// Barra indeterminada en el acento (SwiftUI puro; `ProgressView` es de AppKit y no sale en las capturas).
/// El tramo entra por la izquierda, cruza la pista y sale del todo por la derecha; la pista queda vacía un
/// instante y el tramo vuelve a entrar por la izquierda (nunca rebota ni se superpone consigo mismo).
public struct IndeterminateBar: View {
    let accent: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Duración de una pasada completa, en segundos.
    public static let period: TimeInterval = 1.8
    /// Largo del tramo respecto a la pista.
    public static let segmentFraction: CGFloat = 0.3
    /// Parte del ciclo que el tramo pasa fuera de la pista (pista vacía antes de reentrar).
    public static let restFraction: Double = 0.1

    /// Fase fija (solo capturas y pruebas); `nil` en la app: la fase sigue al reloj.
    let frozenPhase: Double?

    public init(accent: Color, frozenPhase: Double? = nil) {
        self.accent = accent
        self.frozenPhase = frozenPhase
    }

    /// Fase 0…1 del ciclo en el instante `time` (segundos).
    public static func phase(at time: TimeInterval) -> Double {
        let p = time.truncatingRemainder(dividingBy: period) / period
        return p < 0 ? p + 1 : p
    }

    /// Posición del tramo sobre una pista de ancho `track` para una fase 0…1: `start` es el borde izquierdo
    /// del tramo (negativo mientras aún está fuera por la izquierda) y `end` el derecho. En fase 0 el tramo
    /// está justo fuera por la izquierda; al terminar el recorrido (1 − `restFraction`) está justo fuera por
    /// la derecha y ahí se queda hasta el final del ciclo.
    public static func segment(phase: Double, track: CGFloat) -> (start: CGFloat, end: CGFloat) {
        let length = track * segmentFraction
        let travel = min(max(phase / (1 - restFraction), 0), 1)
        let start = -length + CGFloat(travel) * (track + length)
        return (start, start + length)
    }

    /// Opacidad del parpadeo suave con «Reducir movimiento» (0,35…1, seno lento).
    public static func reducedMotionOpacity(at time: TimeInterval) -> Double {
        0.675 + 0.325 * sin(2 * .pi * time / 2.4)
    }

    public var body: some View {
        TimelineView(.animation) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.surface2)
                    if reduceMotion {
                        let length = proxy.size.width * Self.segmentFraction
                        Capsule().fill(accent)
                            .environment(\.colorScheme, .dark)  // relleno saturado también sobre crema
                            .frame(width: length)
                            .offset(x: (proxy.size.width - length) / 2)
                            .opacity(Self.reducedMotionOpacity(at: time))
                    } else {
                        let seg = Self.segment(phase: frozenPhase ?? Self.phase(at: time), track: proxy.size.width)
                        Capsule().fill(accent)
                            .environment(\.colorScheme, .dark)
                            .frame(width: seg.end - seg.start)
                            .offset(x: seg.start)
                    }
                }
            }
        }
        .frame(height: 6)
        .clipShape(Capsule())
        .accessibilityLabel("En curso")
    }
}
