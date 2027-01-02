import EmbrCore
import Foundation
import Testing

@testable import Embr

@MainActor
struct TVSupplyBookTests {
    private let defaults = UserDefaults(suiteName: "TVSupplyBookTests.\(UUID().uuidString)")!

    private func run(build: String = "1") -> TVSupplyBook { TVSupplyBook(defaults: defaults, build: build) }

    @Test func aTVGetsWhatThePagePlaysUntilItRefuses() {
        let book = run()
        #expect(book.supply(for: "Bedroom") == .asPlayed)
        book.turn("Bedroom", to: .worker, isLasting: true)
        #expect(book.supply(for: "Bedroom") == .worker)
        #expect(book.supply(for: "Living Room") == .asPlayed)
    }

    @Test func aRefusalIsRememberedOnceItHappenedInTwoRunsAndForThisBuildOnly() {
        for _ in 0..<2 {
            let book = run()
            #expect(book.supply(for: "Bedroom") == .asPlayed)
            book.turn("Bedroom", to: .worker, isLasting: true)
            book.settle("Bedroom")
            book.settle("Bedroom")
        }
        #expect(run().supply(for: "Bedroom") == .worker)
        #expect(run(build: "2").supply(for: "Bedroom") == .asPlayed)
    }

    @Test func aBadNightOrATVThatPlaysNothingIsForgotten() {
        for _ in 0..<3 {
            let book = run()
            book.turn("Bedroom", to: .standard, isLasting: false)
            book.settle("Bedroom")
            book.turn("Bedroom", to: .worker, isLasting: true)
        }
        #expect(run().supply(for: "Bedroom") == .asPlayed)
    }
}
