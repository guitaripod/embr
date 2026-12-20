import Foundation

/// The lookups the Library makes: clips and videos by id, a hundred at a time, for the ones saved on another device.
public extension HelixRequestFactory {
    static let lookupLimit = 100

    func clipsByIDs(_ ids: [String], token: String) -> HTTPRequest {
        get("clips", items: ids.prefix(Self.lookupLimit).map { ("id", $0) }, token: token)
    }

    func videosByIDs(_ ids: [String], token: String) -> HTTPRequest {
        get("videos", items: ids.prefix(Self.lookupLimit).map { ("id", $0) }, token: token)
    }
}
