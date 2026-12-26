import Foundation
import Testing
@testable import EmbrCore

@Suite struct FullscreenGesturesTests {
    @Test func everyGestureStartsOn() {
        let standard = FullscreenGestures.standard
        #expect(standard.enabledCount == FullscreenGestures.gestureCount)
        #expect(standard.pictureDoubleTap == .toggleChat)
        #expect(standard.pictureTwoFingerTap == .mute)
        #expect(FullscreenGestures.none.enabledCount == 0)
    }

    @Test func decodesMissingAndUnknownValuesToDefaults() throws {
        let json = #"{"pinchToZoom":false,"pictureDoubleTap":"warp","cardTwoFingerTap":"hideChat"}"#
        let decoded = try JSONDecoder().decode(FullscreenGestures.self, from: Data(json.utf8))
        #expect(decoded.pinchToZoom == false)
        #expect(decoded.pictureDoubleTap == .toggleChat)
        #expect(decoded.cardTwoFingerTap == .hideChat)
        #expect(decoded.handleSnaps)
        #expect(decoded.chatTwoFingerTap && decoded.chatTwoFingerPull)
        #expect(decoded.enabledCount == FullscreenGestures.gestureCount - 1)
    }

    @Test func roundTrips() throws {
        var gestures = FullscreenGestures.standard
        gestures.handleDoubleTap = .hideChat
        gestures.edgeSwipe = false
        gestures.chatTwoFingerPull = false
        let data = try JSONEncoder().encode(gestures)
        #expect(try JSONDecoder().decode(FullscreenGestures.self, from: data) == gestures)
    }

    @Test func snapsOnlyWithinTheRadiusToTheNearestPreset() {
        let detents: [Double] = [240, 320, 432]
        #expect(FullscreenGestureMath.snap(330, to: detents, enabled: true) == (320, 1))
        #expect(FullscreenGestureMath.snap(306, to: detents, enabled: true) == (320, 1))
        #expect(FullscreenGestureMath.snap(300, to: detents, enabled: true).snapped == nil)
        #expect(FullscreenGestureMath.snap(300, to: detents, enabled: true).width == 300)
        #expect(FullscreenGestureMath.snap(330, to: detents, enabled: false) == (330, nil))
        #expect(FullscreenGestureMath.snap(283, to: [280, 286], enabled: true) == (280, 0))
        #expect(FullscreenGestureMath.snap(284, to: [280, 286], enabled: true) == (286, 1))
    }

    @Test func aCardLandsOnTheHalfItIsFlungInto() {
        #expect(FullscreenGestureMath.endsOnLeadingSide(centerX: 300, velocityX: 0, containerWidth: 800))
        #expect(!FullscreenGestureMath.endsOnLeadingSide(centerX: 500, velocityX: 0, containerWidth: 800))
        #expect(FullscreenGestureMath.endsOnLeadingSide(centerX: 500, velocityX: -600, containerWidth: 800))
        #expect(!FullscreenGestureMath.endsOnLeadingSide(centerX: 300, velocityX: 600, containerWidth: 800))
    }

    @Test func onlyAHardFlingThrowsACardOffItsEdge() {
        #expect(!FullscreenGestureMath.throwsOffEdge(cardMinX: 460, cardWidth: 320, velocityX: 0, containerWidth: 800, leading: false))
        #expect(FullscreenGestureMath.throwsOffEdge(cardMinX: 460, cardWidth: 320, velocityX: 1500, containerWidth: 800, leading: false))
        #expect(!FullscreenGestureMath.throwsOffEdge(cardMinX: 460, cardWidth: 320, velocityX: -1500, containerWidth: 800, leading: false))
        #expect(FullscreenGestureMath.throwsOffEdge(cardMinX: 20, cardWidth: 320, velocityX: -1500, containerWidth: 800, leading: true))
        #expect(!FullscreenGestureMath.throwsOffEdge(cardMinX: 20, cardWidth: 320, velocityX: 100, containerWidth: 800, leading: true))
    }

    @Test func aHandleHidesChatOnlyPastItsOvershoot() {
        #expect(!FullscreenGestureMath.dragHides(overshoot: 0, velocityTowardEdge: 5000, enabled: true))
        #expect(!FullscreenGestureMath.dragHides(overshoot: 20, velocityTowardEdge: 2000, enabled: true))
        #expect(FullscreenGestureMath.dragHides(overshoot: 30, velocityTowardEdge: 1200, enabled: true))
        #expect(!FullscreenGestureMath.dragHides(overshoot: 30, velocityTowardEdge: 300, enabled: true))
        #expect(FullscreenGestureMath.dragHides(overshoot: 60, velocityTowardEdge: 0, enabled: true))
        #expect(!FullscreenGestureMath.dragHides(overshoot: 200, velocityTowardEdge: 0, enabled: false))
    }

    @Test func theRubberBandNeverPassesItsLimitAndRisesSteadily() {
        var last = 0.0
        for step in stride(from: 0.0, through: 2000, by: 10) {
            let shown = FullscreenGestureMath.rubberBand(step)
            #expect(shown >= last)
            #expect(shown < 120)
            #expect(shown <= step)
            last = shown
        }
        #expect(FullscreenGestureMath.rubberBand(-40) == 0)
    }

    @Test func aPinchZoomsPastItsThresholdAndKeepsWhatWasThereBelowIt() {
        #expect(FullscreenGestureMath.zoom(afterPinchScale: 1.2, wasZoomed: false))
        #expect(!FullscreenGestureMath.zoom(afterPinchScale: 1.04, wasZoomed: false))
        #expect(FullscreenGestureMath.zoom(afterPinchScale: 1.04, wasZoomed: true))
        #expect(!FullscreenGestureMath.zoom(afterPinchScale: 0.8, wasZoomed: true))
    }

    @Test func aSwipeStepsLayoutsOnlyWhenItGoesAcross() {
        #expect(FullscreenGestureMath.layoutStep(translationX: -90, translationY: 10, velocityX: 0) == 1)
        #expect(FullscreenGestureMath.layoutStep(translationX: 90, translationY: 10, velocityX: 0) == -1)
        #expect(FullscreenGestureMath.layoutStep(translationX: -40, translationY: 5, velocityX: -800) == 1)
        #expect(FullscreenGestureMath.layoutStep(translationX: -40, translationY: 5, velocityX: -200) == nil)
        #expect(FullscreenGestureMath.layoutStep(translationX: -90, translationY: 80, velocityX: -900) == nil)
    }

    @Test func anUpAndDownDragOnTheHandleStepsOpacityByTenths() {
        let step = FullscreenGestureMath.opacityStepDistance
        #expect(FullscreenGestureMath.opacity(from: 0.5, dragUp: step * 0.9) == 0.5)
        #expect(FullscreenGestureMath.opacity(from: 0.5, dragUp: step) == 0.6)
        #expect(FullscreenGestureMath.opacity(from: 0.5, dragUp: -step * 2) == 0.3)
        #expect(FullscreenGestureMath.opacity(from: 0.75, dragUp: step) == 0.8)
        #expect(FullscreenGestureMath.opacity(from: 0.75, dragUp: -step) == 0.7)
        #expect(FullscreenGestureMath.opacity(from: 0.9, dragUp: step * 5) == 1)
        #expect(FullscreenGestureMath.opacity(from: 0.1, dragUp: -step * 5) == 0)
        for start in stride(from: 0.0, through: 1.0, by: 0.05) {
            for travel in stride(from: -400.0, through: 400, by: 7) {
                let value = FullscreenGestureMath.opacity(from: start, dragUp: travel)
                #expect((0...1).contains(value))
                if value != start { #expect(abs(value * 10 - (value * 10).rounded()) < 1e-9) }
                if travel > 0 { #expect(value >= start - 1e-9) } else { #expect(value <= start + 1e-9) }
            }
        }
    }

    @Test func theOpacityDragIsOnByDefaultAndDecodesOnItsOwn() throws {
        #expect(FullscreenGestures.standard.handleOpacityDrag)
        #expect(!FullscreenGestures.none.handleOpacityDrag)
        let decoded = try JSONDecoder().decode(FullscreenGestures.self, from: Data(#"{"handleOpacityDrag":false}"#.utf8))
        #expect(!decoded.handleOpacityDrag)
        #expect(decoded.handleSnaps)
    }
}
