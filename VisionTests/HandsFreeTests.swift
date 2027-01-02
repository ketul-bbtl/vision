import Testing
@testable import VisionApp

/// What Siri says when a conversation cannot begin.
@Suite struct HandsFreeTests {
    private func problem(signedIn: Bool = true, claude: Bool = true, listen: Bool = true, recognise: Bool = true) -> String? {
        HandsFree.problem(isSignedIn: signedIn, isClaudeReady: claude, mayListen: listen, mayRecognise: recognise)
    }

    @Test func beginsOnlyWhenAllIsReady() {
        #expect(problem() == nil)
        #expect(problem(listen: false)?.contains("microphone") == true)
        #expect(problem(recognise: false) != nil)
    }

    @Test func asksForTheFirstStepFirst() {
        #expect(problem(signedIn: false, claude: false, listen: false, recognise: false)?.contains("sign in") == true)
        #expect(problem(claude: false, listen: false, recognise: false)?.contains("Claude") == true)
    }

    /// Otherwise the app takes the sound back from iOS in the middle of a call.
    @Test func leavesTheSoundOfACallToTheSystem() {
        #expect(AudioRoute.isInCall == false)
        AudioRoute.beginCall()
        #expect(AudioRoute.isInCall)
        AudioRoute.endCall()
        #expect(AudioRoute.isInCall == false)
    }
}
