import Foundation
import Testing
@testable import Embr

@Suite struct PlaybackHeatCapTests {
    @Test func heatCapsAutoByThermalStateAndPower() {
        #expect(PlaybackHeatCap.make(thermal: .nominal, lowPower: false) == .none)
        #expect(PlaybackHeatCap.make(thermal: .fair, lowPower: false) == .none)
        #expect(PlaybackHeatCap.make(thermal: .nominal, lowPower: true).maximumResolution.height == 720)
        #expect(PlaybackHeatCap.make(thermal: .serious, lowPower: false).maximumResolution.height == 720)
        #expect(PlaybackHeatCap.make(thermal: .critical, lowPower: true).maximumResolution.height == 480)
        #expect(PlaybackHeatCap.make(thermal: .critical, lowPower: false).reason == .hot)
    }
}
