import Foundation

/// Owns the optional Gemini Live session and its shared overlay.
@MainActor
final class LiveRuntimeBox {
    let overlay: any OverlayManagerProtocol
    let gemini: GeminiLiveBrain

    var session: LiveVoiceSessionController { gemini.session }
    var engineName: String { "Gemini Live" }

    init(gemini: GeminiLiveBrain, overlay: any OverlayManagerProtocol) {
        self.gemini = gemini
        self.overlay = overlay
    }

    func start() async throws {
        await gemini.start()
    }

    func stop() async {
        await gemini.stop()
    }

    func hardStopAll(message: String) async {
        await session.hardStop(reason: .userStopButton, message: message)
    }

    func wake() async throws {
        try await gemini.wake()
    }

    func setMode(_ mode: ExecutionMode) async {
        await gemini.setMode(mode)
    }

    func previewCaption(_ text: String) async {
        await overlay.showAssistantCaption(text)
    }
}
