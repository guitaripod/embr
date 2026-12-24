import Foundation

/// An encyclopedia article from Grokipedia, read from the JSON its own pages load (`/api/full-text-search` to find it,
/// `/api/page-preview` for the whole text in Markdown) and cut into a lead and sections of plain paragraphs and bullets.
public nonisolated struct GrokipediaArticle: Sendable, Equatable {
    public nonisolated enum Block: Sendable, Equatable, Hashable {
        case paragraph(String)
        case bullet(String)
    }

    public nonisolated struct Section: Sendable, Equatable, Hashable {
        public let title: String
        public let level: Int
        public let blocks: [Block]

        public init(title: String, level: Int, blocks: [Block]) {
            self.title = title
            self.level = level
            self.blocks = blocks
        }
    }

    public let slug: String
    public let title: String
    public let lead: [Block]
    public let sections: [Section]

    public init(slug: String, title: String, lead: [Block], sections: [Section]) {
        self.slug = slug
        self.title = title
        self.lead = lead
        self.sections = sections
    }

    public var pageURL: URL? { URL(string: "https://grokipedia.com/page/\(slug)") }

    /// The top-level sections, for a table of contents.
    public var chapters: [Section] { sections.filter { $0.level <= 2 } }

    /// The lead's paragraphs, which say what the subject is.
    public var leadParagraphs: [String] {
        lead.compactMap { if case .paragraph(let text) = $0 { text } else { nil } }
    }

    public var wordCount: Int {
        (lead + sections.flatMap(\.blocks)).reduce(0) { count, block in
            switch block {
            case .paragraph(let text), .bullet(let text): count + text.split(whereSeparator: \.isWhitespace).count
            }
        }
    }
}

public nonisolated enum Grokipedia {
    /// What an article is looked up for, which decides how a search result is checked before it is shown.
    public nonisolated enum Subject: Sendable, Equatable {
        case game(name: String)
        case streamer(login: String, displayName: String)
    }

    static let base = "https://grokipedia.com/api"

    public static func searchURL(_ subject: Subject) -> URL? {
        var components = URLComponents(string: "\(base)/full-text-search")
        components?.queryItems = [URLQueryItem(name: "query", value: query(for: subject)), URLQueryItem(name: "limit", value: "8")]
        return components?.url
    }

    public static func pageURL(slug: String) -> URL? {
        var components = URLComponents(string: "\(base)/page-preview")
        components?.queryItems = [URLQueryItem(name: "slug", value: slug)]
        return components?.url
    }

    static func query(for subject: Subject) -> String {
        switch subject {
        case .game(let name): name
        case .streamer(_, let displayName): displayName
        }
    }

    /// The slugs worth opening, best first: titles that are the subject's name itself, or its name with a
    /// "(video game)" or "(streamer)" note.
    public static func candidates(fromSearch data: Data, for subject: Subject) -> [String] {
        guard let answer = try? JSONDecoder().decode(SearchAnswer.self, from: data) else { return [] }
        let wanted: Set<String>
        switch subject {
        case .game(let name):
            wanted = [normalized(name)]
        case .streamer(let login, let displayName):
            wanted = [normalized(login), normalized(displayName)]
        }
        let notes: [String] = switch subject {
        case .game: ["videogame", "game"]
        case .streamer: ["streamer", "youtuber", "internetpersonality", "twitchstreamer", "gamer"]
        }
        return answer.results.compactMap { result -> (String, Int)? in
            let title = normalized(result.title)
            if wanted.contains(title) { return (result.slug, 0) }
            for (rank, note) in notes.enumerated() where wanted.contains(where: { title == $0 + note }) {
                return (result.slug, rank + 1)
            }
            return nil
        }
        .sorted { $0.1 < $1.1 }
        .map(\.0)
        .uniqued()
    }

    /// Reads a page and keeps it only when it is about the subject: a game's article must call it a game near the top,
    /// a streamer's must mention Twitch and their handle.
    public static func article(fromPage data: Data, for subject: Subject) -> GrokipediaArticle? {
        guard let answer = try? JSONDecoder().decode(PageAnswer.self, from: data), answer.found, let page = answer.page,
              page.metadata?.isWithheld != true else { return nil }
        let opening = String(page.content.prefix(3000)).lowercased()
        switch subject {
        case .game:
            guard opening.contains("game") else { return nil }
        case .streamer(let login, let displayName):
            guard opening.contains("twitch") || opening.contains("stream"),
                  opening.contains(login.lowercased()) || opening.contains(displayName.lowercased()) else { return nil }
        }
        return parse(markdown: page.content, slug: page.slug, title: page.title)
    }

    /// Cuts Grokipedia's Markdown into a lead and sections: citations, pictures, link targets and the notes its editors
    /// leave in the source go, tables become bullets of their cells, and emphasis marks are dropped.
    public static func parse(markdown: String, slug: String, title: String) -> GrokipediaArticle? {
        var lead: [GrokipediaArticle.Block] = []
        var sections: [GrokipediaArticle.Section] = []
        var current: (title: String, level: Int, blocks: [GrokipediaArticle.Block])?
        var paragraph: [String] = []
        var tableHeader: [String]?

        func append(_ block: GrokipediaArticle.Block) {
            if current != nil { current?.blocks.append(block) } else { lead.append(block) }
        }
        func flushParagraph() {
            let text = paragraph.joined(separator: " ").trimmingCharacters(in: .whitespaces)
            paragraph = []
            if !text.isEmpty { append(.paragraph(text)) }
        }
        func flushSection() {
            if let section = current {
                sections.append(.init(title: section.title, level: section.level, blocks: section.blocks))
            }
            current = nil
        }

        for rawLine in replace(#"<!--[\s\S]*?-->"#, in: markdown, with: "").components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty {
                flushParagraph()
                tableHeader = nil
                continue
            }
            if line.hasPrefix("#") {
                flushParagraph()
                let level = line.prefix { $0 == "#" }.count
                let heading = inline(String(line.dropFirst(level)))
                if level == 1 { continue }
                flushSection()
                current = (heading, level, [])
                continue
            }
            if line.hasPrefix("|") {
                flushParagraph()
                let cells = line.split(separator: "|", omittingEmptySubsequences: false)
                    .dropFirst().dropLast()
                    .map { inline(String($0)) }
                if cells.allSatisfy({ $0.allSatisfy { "-: ".contains($0) } }) { continue }
                if tableHeader == nil {
                    tableHeader = cells
                    continue
                }
                let filled = cells.filter { !$0.isEmpty }
                guard let first = filled.first else { continue }
                let rest = filled.dropFirst().joined(separator: ", ")
                append(.bullet(rest.isEmpty ? first : "\(first): \(rest)"))
                continue
            }
            if line.hasPrefix("![") { continue }
            if let bullet = bulletText(line) {
                flushParagraph()
                let text = inline(bullet)
                if !text.isEmpty { append(.bullet(text)) }
                continue
            }
            if line.hasPrefix(">") {
                paragraph.append(inline(String(line.drop { $0 == ">" || $0 == " " })))
                continue
            }
            paragraph.append(inline(line))
        }
        flushParagraph()
        flushSection()
        let cleanTitle = inline(title)
        guard !lead.isEmpty || !sections.isEmpty else { return nil }
        let kept = sections.indices.filter { index in
            !sections[index].blocks.isEmpty || sections.indices.contains(index + 1) && sections[index + 1].level > sections[index].level
        }
        return GrokipediaArticle(slug: slug, title: cleanTitle.isEmpty ? slug : cleanTitle, lead: lead, sections: kept.map { sections[$0] })
    }

    private static func bulletText(_ line: String) -> String? {
        for marker in ["- ", "* ", "+ "] where line.hasPrefix(marker) { return String(line.dropFirst(2)) }
        if let dot = line.firstIndex(of: "."), line[line.startIndex..<dot].allSatisfy(\.isNumber), !line[line.startIndex..<dot].isEmpty,
           line[line.index(after: dot)...].hasPrefix(" ") {
            return String(line[line.index(dot, offsetBy: 2)...])
        }
        return nil
    }

    /// Markdown as plain text, as a Twitch About panel's text is written.
    public static func plainText(_ markdown: String) -> String {
        markdown.components(separatedBy: .newlines).map(inline).joined(separator: "\n")
            .replacingOccurrences(of: "\n\n\n", with: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// One line of Markdown as plain text.
    static func inline(_ text: String) -> String {
        var result = text
        result = replace(#"!\[[^\]]*\]\([^)]*\)"#, in: result, with: "")
        result = replace(#"\[\]\([^)]*\)"#, in: result, with: "")
        result = replace(#"\[([^\]]+)\]\([^)]*\)"#, in: result, with: "$1")
        result = replace(#"\*\*([^*]+)\*\*"#, in: result, with: "$1")
        result = replace(#"(?<![\w*])[*_]([^*_\n]+)[*_](?![\w*])"#, in: result, with: "$1")
        result = replace(#"''+"#, in: result, with: "")
        result = replace(#"\s{2,}"#, in: result, with: " ")
        result = result.replacingOccurrences(of: "\\", with: "")
        return result.trimmingCharacters(in: .whitespaces)
    }

    private static func replace(_ pattern: String, in text: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
    }

    /// Lowercased letters and digits only, so "ELDEN RING™", "Elden Ring" and "_Elden Ring_" compare equal.
    static func normalized(_ text: String) -> String {
        String(String.UnicodeScalarView(inline(text).lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }

    nonisolated struct SearchAnswer: Decodable {
        nonisolated struct Result: Decodable { let slug: String; let title: String }
        let results: [Result]
    }

    nonisolated struct PageAnswer: Decodable {
        nonisolated struct Metadata: Decodable { let isWithheld: Bool? }
        nonisolated struct Page: Decodable {
            let slug: String
            let title: String
            let content: String
            let metadata: Metadata?
        }
        let found: Bool
        let page: Page?
    }
}
