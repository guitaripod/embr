import EmbrCore

/// Tells a link pasted into Search from words being typed there. A pasted one arrives whole, while "twitch.tv/x" on its way to
/// "twitch.tv/xqc" grows letter by letter and waits for the Search key.
struct PastedLink {
    struct Found {
        let page: SharedLink
        let lines: [SharedLine]

        init?(_ text: String) {
            guard let address = SharedLink.address(in: text), let page = SharedLink(address) else { return nil }
            self.page = page
            lines = SharedLine.lines(in: address)
        }
    }

    private static let atOnce = 8
    private var length = 0

    mutating func arrived(in text: String) -> Found? {
        let grew = text.count - length
        length = text.count
        guard grew >= Self.atOnce, let found = Found(text) else { return nil }
        length = 0
        return found
    }
}
