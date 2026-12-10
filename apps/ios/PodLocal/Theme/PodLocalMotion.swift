import SwiftUI

/// Single canonical state-driven motion system for PodLocal iOS v1.4+.
/// Zero ad-hoc spring/duration literals in Views; 100% Reduce Motion compliant.
enum PodLocalMotion {
    // MARK: - Core Spring & Timing Vocabulary (iOS 17+)

    /// Crisp micro-state changes: icon morphs, active row tint, checkbox/bookmark toggle.
    static let quick: Animation = .snappy(duration: 0.18, extraBounce: 0.0)

    /// Direct-manipulation response: button press scale, scrubber thumb grab/release.
    static let press: Animation = .snappy(duration: 0.18, extraBounce: 0.04)
    static let interactive: Animation = .snappy(duration: 0.20, extraBounce: 0.02)

    /// Sliding selection indicators (matchedGeometryEffect mode pills, segmented highlights).
    static let pillSlide: Animation = .spring(duration: 0.28, bounce: 0.06)

    /// Content swaps & section/filter transitions.
    static let contentSwap: Animation = .easeOut(duration: 0.20)

    /// Expand/collapse disclosures (Shadowing strip, Mindmap branches, In-episode search).
    static let expand: Animation = .spring(duration: 0.28, bounce: 0.04)

    /// Floating elements appearing/disappearing (MiniPlayer dock, Top Toast, Jump to Live).
    static let present: Animation = .spring(duration: 0.32, bounce: 0.08)
    static let toast: Animation = .spring(duration: 0.30, bounce: 0.08)

    /// Hero artwork play/pause breathing settle.
    static let artworkBreath: Animation = .spring(duration: 0.40, bounce: 0.12)

    /// Tactile completion pop (Clip saved, Copied, Study card added).
    static let completion: Animation = .spring(duration: 0.30, bounce: 0.16)

    /// Programmatic transcript/chapter auto-follow scroll.
    static let scrollFollow: Animation = .easeInOut(duration: 0.26)

    /// Validation/connection error micro-shake.
    static let shake: Animation = .snappy(duration: 0.28)

    /// Calm repeating loading pulse (disabled under Reduce Motion).
    static let pulse: Animation = .easeInOut(duration: 0.85).repeatForever(autoreverses: true)

    /// Live acoustic waveform bar animation (disabled under Reduce Motion).
    static func waveform(duration: Double, delay: Double) -> Animation {
        .easeInOut(duration: duration).repeatForever(autoreverses: true).delay(delay)
    }

    /// Reduce-motion safe crossfade fallback.
    static let reducedFade: Animation = .easeOut(duration: 0.14)

    // MARK: - Reduce-Motion Resolver

    static func resolve(_ animation: Animation, reduceMotion: Bool) -> Animation? {
        reduceMotion ? reducedFade : animation
    }

    /// Executes `withAnimation` respecting `accessibilityReduceMotion`.
    static func perform(
        _ animation: Animation = PodLocalMotion.quick,
        reduceMotion: Bool,
        _ body: () -> Void
    ) {
        if reduceMotion {
            withAnimation(reducedFade, body)
        } else {
            withAnimation(animation, body)
        }
    }

    // MARK: - Canonical State Transitions

    static func topToastTransition(reduceMotion: Bool) -> AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(
                insertion: .move(edge: .top).combined(with: .opacity),
                removal: .move(edge: .top).combined(with: .opacity)
            )
    }

    static func bottomDockTransition(reduceMotion: Bool) -> AnyTransition {
        reduceMotion
            ? .opacity
            : .move(edge: .bottom).combined(with: .opacity)
    }

    static func floatingPillTransition(reduceMotion: Bool) -> AnyTransition {
        reduceMotion
            ? .opacity
            : .scale(scale: 0.90).combined(with: .opacity)
    }

    static func inlineRevealTransition(reduceMotion: Bool) -> AnyTransition {
        reduceMotion
            ? .opacity
            : .opacity.combined(with: .move(edge: .top))
    }
}

// MARK: - Tactile Pressable Button Style (Reduce-Motion Safe)

struct PodLocalPressableButtonStyle: ButtonStyle {
    var scale: CGFloat = 0.96
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect((configuration.isPressed && !reduceMotion) ? scale : 1.0)
            .opacity(configuration.isPressed ? 0.84 : 1.0)
            .animation(
                reduceMotion ? PodLocalMotion.reducedFade : PodLocalMotion.press,
                value: configuration.isPressed
            )
    }
}

// MARK: - Subtle Error Shake GeometryEffect (Zero Amplitude Under Reduce Motion)

struct PodLocalShakeEffect: GeometryEffect {
    var amount: CGFloat = 6
    var shakesPerUnit: CGFloat = 3
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        let translation = amount * sin(animatableData * .pi * shakesPerUnit)
        return ProjectionTransform(CGAffineTransform(translationX: translation, y: 0))
    }
}

// MARK: - Calm Acoustic Pulse Modifier (Disabled Under Reduce Motion)

struct PodLocalPulseModifier: ViewModifier {
    let isActive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulsing = false

    func body(content: Content) -> some View {
        content
            .opacity((isActive && !reduceMotion && pulsing) ? 0.58 : 1.0)
            .onAppear {
                pulsing = isActive && !reduceMotion
            }
            .onChange(of: isActive) { _, active in
                pulsing = active && !reduceMotion
            }
            .onChange(of: reduceMotion) { _, reduced in
                pulsing = isActive && !reduced
            }
            .animation(
                (isActive && !reduceMotion)
                    ? PodLocalMotion.pulse
                    : PodLocalMotion.reducedFade,
                value: pulsing
            )
    }
}

extension View {
    /// Applies Reduce-Motion-compliant state animation bound to `value`.
    func podLocalAnimation<V: Equatable>(_ animation: Animation, value: V) -> some View {
        modifier(PodLocalValueAnimationModifier(animation: animation, value: value))
    }

    /// Applies tactile Apple-grade press spring (`0.96` scale, opacity fallback on Reduce Motion).
    func podLocalPressable(scale: CGFloat = 0.96) -> some View {
        buttonStyle(PodLocalPressableButtonStyle(scale: scale))
    }

    /// Applies calm loading opacity pulse (automatically static under Reduce Motion).
    func podLocalPulse(isActive: Bool) -> some View {
        modifier(PodLocalPulseModifier(isActive: isActive))
    }

    /// Applies horizontal micro-shake on validation/connection failure (disabled under Reduce Motion).
    func podLocalErrorShake(trigger: Int) -> some View {
        modifier(PodLocalReduceMotionShakeModifier(trigger: trigger))
    }
}

private struct PodLocalValueAnimationModifier<V: Equatable>: ViewModifier {
    let animation: Animation
    let value: V
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.animation(PodLocalMotion.resolve(animation, reduceMotion: reduceMotion), value: value)
    }
}

private struct PodLocalReduceMotionShakeModifier: ViewModifier {
    let trigger: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .modifier(
                PodLocalShakeEffect(
                    amount: reduceMotion ? 0 : 6,
                    animatableData: CGFloat(trigger)
                )
            )
            .animation(reduceMotion ? nil : PodLocalMotion.shake, value: trigger)
    }
}
