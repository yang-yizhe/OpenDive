import CoreGraphics
import Foundation

/// Visual overlay + floating capsule surface. All mutations are delivered on
/// the main actor by the concrete implementation.
public protocol OverlayManagerProtocol: Sendable {
    func start() async
    func stop() async

    /// Draws a persistent teaching bubble. Used by `draw_hint` and Dry-run.
    func showHint(at frame: CGRect, label: String, persistent: Bool) async

    func showRipple(at frame: CGRect) async
    func clearTransient() async

    /// Appends AI- or user-authored ink strokes onto the fullscreen overlay.
    func addInkStrokes(_ strokes: [OverlayInkStroke]) async

    /// Clears ink strokes (all strokes, or user-authored strokes only).
    func clearInk(userOnly: Bool) async

    /// Toggles interactive fullscreen user annotation mode (`⌥D`).
    func setAnnotationMode(_ enabled: Bool) async

    /// Returns whether interactive user annotation mode is currently active.
    func isAnnotationModeEnabled() async -> Bool

    /// Returns the currently visible user-authored ink strokes in global
    /// Quartz coordinates so they can be composited into the next screenshot.
    func userInkSnapshot() async -> [OverlayInkStroke]

    func showConfirmation(_ request: ConfirmationRequest) async
    func hideConfirmation() async

    /// Shows the assistant's final, user-facing answer as a translucent
    /// subtitle bubble. This must never steal focus or intercept pointer input.
    func showAssistantCaption(_ text: String) async

    /// Shows an answer while TTS may still be playing. The caller follows up
    /// with `holdAssistantCaption` once playback finishes, so the 3.5–5s hold
    /// starts after speech rather than while it is still being spoken.
    func showAssistantCaptionPersistent(_ text: String) async

    /// Restarts the answer's hold timer after TTS has finished.
    func holdAssistantCaption(for text: String) async

    /// Attaches a strongly typed stop reason + step statistics to the current
    /// answer bubble (or shows a compact summary bubble if none is visible).
    func showStopSummary(_ summary: StopSummary) async

    func updateHUD(_ hud: HUDState) async
    func updateAudioLevel(_ level: Float) async
}

public extension OverlayManagerProtocol {
    func showAssistantCaptionPersistent(_ text: String) async {
        await showAssistantCaption(text)
    }

    func holdAssistantCaption(for text: String) async {}
    func updateAudioLevel(_ level: Float) async {}
    func addInkStrokes(_ strokes: [OverlayInkStroke]) async {}
    func clearInk(userOnly: Bool) async {}
    func setAnnotationMode(_ enabled: Bool) async {}
    func isAnnotationModeEnabled() async -> Bool { false }
    func userInkSnapshot() async -> [OverlayInkStroke] { [] }
}
