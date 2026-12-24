import EmbrCore
import Testing
import UIKit

@testable import Embr

/// What a page with a search field says when it has nothing to list.
@MainActor
@Suite struct SearchMessageTests {
    @Test func aMessageHasTheRoomBetweenTheBarsAndTheKeyboard() throws {
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.frame = CGRect(x: 0, y: 0, width: 375, height: 667)
        let page = UIView(frame: window.bounds)
        let head = UIView(frame: CGRect(x: 0, y: 0, width: 375, height: 120))
        page.addSubview(head)
        window.addSubview(page)
        window.isHidden = false
        let whole = page.messageRoom(), underHead = page.messageRoom(under: head.bottomAnchor)
        page.layoutIfNeeded()
        #expect(whole.layoutFrame == page.safeAreaLayoutGuide.layoutFrame)
        #expect(underHead.layoutFrame.minY == 120)
        #expect(underHead.layoutFrame.maxY == whole.layoutFrame.maxY)
        for room in [whole, underHead] {
            let below = page.constraints.first { $0.firstItem === room && $0.firstAttribute == .bottom }?.secondItem
            #expect(below is UIKeyboardLayoutGuide)
        }
    }

    @Test func aChatSearchThatFindsNobodyOrFailsSaysSo() async throws {
        let nobody = try await message(after: "zzz", answering: HTTPResponse(status: 200, headers: [:], body: Data(#"{"data":[],"pagination":{}}"#.utf8)))
        #expect(nobody?.contains("zzz") == true)
        let failed = try await message(after: "zzz", answering: HTTPResponse(status: 500, headers: [:], body: Data()))
        #expect(failed != nil && failed != nobody)
        #expect(try await message(after: " ", answering: HTTPResponse(status: 500, headers: [:], body: Data())) == nil)
    }

    /// What Add a Chat shows in place of its list half a second and more after `query` was typed.
    private func message(after query: String, answering response: HTTPResponse) async throws -> String? {
        let api = TwitchAPIClient(transport: OneAnswer(response: response), auth: AnyToken(), clientID: "test")
        let picker = ChatPickerViewController(api: api) { _ in }
        picker.loadViewIfNeeded()
        let search = try #require(picker.navigationItem.searchController)
        search.searchBar.text = query
        picker.updateSearchResults(for: search)
        let note = try #require(picker.view.subviews.compactMap { $0 as? EmptyStateView }.first)
        for _ in 0..<40 where note.isHidden { try await Task.sleep(for: .milliseconds(50)) }
        return note.isHidden ? nil : note.accessibilityLabel
    }
}

private struct OneAnswer: HTTPTransport {
    let response: HTTPResponse

    func send(_ request: HTTPRequest) async throws -> HTTPResponse { response }
}

private struct AnyToken: AuthControlling {
    func currentUser() async -> AuthenticatedUser? { nil }
    func logout() async {}
    func validAccessToken() async throws -> String { "token" }
    func appAccessToken() async throws -> String { "token" }
}
