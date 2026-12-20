import Testing
@testable import EmbrCore

struct ChatSilenceTests {
    @Test(arguments: [
        "msg_banned: You are permanently banned from talking in zackrawrr.",
        "msg_timedout: You are timed out for 593 more seconds.",
        "user_banned: banned",
        "MSG_BANNED_PHONE_NUMBER_ALIAS: nope",
        "msg_channel_blocked: blocked",
    ])
    func silencedReasons(reason: String) {
        #expect(ChatSilence.isSilenced(dropReason: reason))
    }

    @Test(arguments: [
        "msg_followersonly: This room is in followers-only mode.",
        "msg_subsonly: Subscribers only.",
        "msg_duplicate: Your message is identical to the previous one.",
        "msg_slowmode: This room is in slow mode.",
        "automod_held: Your message is being checked by mods and has not been sent.",
        "msg_rejected: The ban word is in your message.",
    ])
    func otherDropsStay(reason: String) {
        #expect(!ChatSilence.isSilenced(dropReason: reason))
    }

    @Test func noReasonIsNotSilence() {
        #expect(!ChatSilence.isSilenced(dropReason: nil))
    }
}
