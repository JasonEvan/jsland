import CoreGraphics
import Testing
@testable import jsland

@Test func islandConnectsToNotchOnSecondaryDisplay() {
    let placement = IslandPlacement(
        screenFrame: CGRect(x: -1512, y: 100, width: 1512, height: 982),
        visibleFrame: CGRect(x: -1512, y: 160, width: 1512, height: 884),
        notchHeight: 38,
        notchWidth: 180
    )

    #expect(placement.frame == CGRect(x: -986, y: 899, width: 460, height: 183))
    let bounds = CGRect(origin: .zero, size: placement.panelFrame.size)
    #expect(placement.outline(in: bounds, expansion: 0) == CGRect(x: 160, y: 0, width: 180, height: 38))
    #expect(placement.outline(in: bounds, expansion: 0.5) == CGRect(x: 90, y: 0, width: 320, height: 110.5))
    let settled = placement.outline(in: bounds, expansion: 1)
    #expect(settled == CGRect(x: 20, y: 0, width: 460, height: 183))
    let opening = IslandTransition(from: 0, to: 1, startedAt: 0)
    let bounced = placement.outline(in: bounds, expansion: opening.expansion(at: 0.18))
    #expect(bounced.width > settled.width)
    #expect(bounced.height == settled.height)
    #expect(bounds.contains(bounced))
    #expect(placement.shouldShow(at: CGPoint(x: -756, y: 1030), isVisible: false))
    #expect(placement.shouldShow(at: CGPoint(x: -912, y: 1075), isVisible: false))
    #expect(placement.shouldShow(at: CGPoint(x: -600, y: 1075), isVisible: false))
    #expect(!placement.shouldShow(at: CGPoint(x: -580, y: 1075), isVisible: false))

    let insideBody = CGPoint(x: -541, y: 910)
    #expect(!placement.shouldShow(at: insideBody, isVisible: false))
    #expect(placement.shouldShow(at: insideBody, isVisible: true))
    #expect(!placement.shouldShow(at: CGPoint(x: -756, y: 880), isVisible: true))
}

@Test func islandFloatsBelowMenuBarOnDisplayWithoutNotch() {
    let placement = IslandPlacement(
        screenFrame: CGRect(x: 0, y: 0, width: 1920, height: 1080),
        visibleFrame: CGRect(x: 0, y: 60, width: 1920, height: 996),
        notchHeight: 0,
        notchWidth: nil
    )

    #expect(placement.frame == CGRect(x: 730, y: 903, width: 460, height: 145))
    #expect(placement.shouldShow(at: CGPoint(x: 960, y: 1075), isVisible: false))
    #expect(!placement.shouldShow(at: CGPoint(x: 960, y: 880), isVisible: true))
}

@Test func islandSettlesAfterOvershootingAndCanReverseDuringBounce() {
    let opening = IslandTransition(from: 0, to: 1, startedAt: 0)
    let partial = opening.expansion(at: 0.06)
    let peak = opening.expansion(at: 0.18)
    let settling = opening.expansion(at: 0.26)
    #expect(partial > 0 && partial < 1)
    #expect(peak > 1.08)
    #expect(settling > 1 && settling < peak)
    #expect(opening.expansion(at: 0.32) == 1)

    let closing = IslandTransition(from: peak, to: 0, startedAt: 0.18)
    #expect(closing.expansion(at: 0.18) == peak)
    let shrinking = closing.expansion(at: 0.30)
    #expect(shrinking > 0 && shrinking < 1)
    #expect(closing.expansion(at: 0.45) == 0)
}
