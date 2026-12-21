import EmbrCore

/// The live streams a list shows, looked up by id. The list's items are the ids alone, so a stream whose audience, title
/// or category changed is the same row redrawn in place: with the whole stream as the item every new viewer count was a
/// row deleted and another inserted, and a refresh rebuilt the list in front of the viewer.
nonisolated struct StreamBook {
    private var streams: [String: LiveStream] = [:]

    subscript(id: String) -> LiveStream? { streams[id] }

    /// Takes in what the list is about to show.
    /// - Returns: the streams' ids in order, each once, and those the list already had whose details changed.
    mutating func take(_ listed: [LiveStream]) -> (order: [String], changed: Set<String>) {
        var next: [String: LiveStream] = [:]
        var order: [String] = []
        var changed: Set<String> = []
        for stream in listed where next[stream.id] == nil {
            next[stream.id] = stream
            order.append(stream.id)
            if let known = streams[stream.id], known != stream { changed.insert(stream.id) }
        }
        streams = next
        return (order, changed)
    }
}
