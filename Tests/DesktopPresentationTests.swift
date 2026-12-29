import XCTest
import UIKit
@testable import GLKVMTouch

final class DesktopPresentationTests: XCTestCase {
    private let viewSize = CGSize(width: 400, height: 600)
    private let rawBounds = CGRect(x: 0.1, y: 0.2, width: 0.8, height: 0.5)

    func testRotationCoordinatesAndPinchAnchors() throws {
        for (angle, origin) in zip(DesktopViewOptions.Rotation.allCases,
                                   [CGPoint.zero, CGPoint(x: 1, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)]) {
            let options = DesktopViewOptions(rotation: angle)
            let layout = DesktopPresentation(rawBounds: rawBounds, viewSize: viewSize, options: options)
            XCTAssertFalse(layout.needsFit)
            let rect = layout.displayedRect
            let first = layout.containerPoint(forHost: layout.rawRect.origin)
            XCTAssertEqual(first.x, rect.minX + rect.width * origin.x, accuracy: 0.001)
            XCTAssertEqual(first.y, rect.minY + rect.height * origin.y, accuracy: 0.001)
            let point = CGPoint(x: rect.midX + 25, y: rect.midY - 30)
            let host = layout.inverseHost(point)
            let anchor = layout.anchored(hostPoint: host, at: point, zoom: 3)
            let zoomed = DesktopPresentation(rawBounds: rawBounds, viewSize: viewSize,
                                              zoom: anchor.zoom, pan: anchor.pan, options: options)
            XCTAssertTrue(zoomed.needsFit)
            let remote = try XCTUnwrap(NativeGeometry.remotePoint(
                forContainerNormalized: CGPoint(x: point.x / viewSize.width, y: point.y / viewSize.height),
                layout: zoomed, containerSize: viewSize))
            XCTAssertEqual(remote.x, (host.x - layout.rawRect.minX) / layout.rawRect.width, accuracy: 0.0001)
            XCTAssertEqual(remote.y, (host.y - layout.rawRect.minY) / layout.rawRect.height, accuracy: 0.0001)
        }
    }

    func testQualityCapsUpscalingAndOriginalPixelsCanPan() {
        let small = DesktopPresentation(rawBounds: rawBounds, viewSize: viewSize,
            options: DesktopViewOptions(mode: .quality), sourcePointSize: CGSize(width: 160, height: 150))
        XCTAssertFalse(small.needsFit)
        XCTAssertEqual(small.displayedSize, CGSize(width: 160, height: 150))
        let large = DesktopPresentation(rawBounds: rawBounds, viewSize: viewSize,
            options: DesktopViewOptions(rotation: .right, mode: .original),
            sourcePointSize: CGSize(width: 960, height: 900))
        XCTAssertTrue(large.needsFit)
        XCTAssertEqual(large.displayedSize, CGSize(width: 900, height: 960))
        XCTAssertEqual(large.panLimit, CGPoint(x: 250, y: 180))
        XCTAssertEqual(large.normalizedBounds, CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    func testAspectFitCentersRawDesktopAndMasksOnlySourceRect() {
        let layout = DesktopPresentation(rawBounds: rawBounds, viewSize: viewSize)
        XCTAssertTrue(layout.isValid)
        let expectedRaw = CGRect(x: 40, y: 120, width: 320, height: 300)
        XCTAssertEqual(layout.rawRect, expectedRaw)
        XCTAssertEqual(layout.maskFrame, expectedRaw)
        XCTAssertEqual(layout.fitScale, 1.25, accuracy: 0.0001)
        XCTAssertEqual(layout.displayScale, 1.25, accuracy: 0.0001)
        XCTAssertEqual(layout.displayedRect.minX, 0, accuracy: 0.001)
        XCTAssertEqual(layout.displayedRect.minY, 112.5, accuracy: 0.001)
        XCTAssertEqual(layout.displayedRect.width, 400, accuracy: 0.001)
        XCTAssertEqual(layout.displayedRect.height, 375, accuracy: 0.001)
        XCTAssertEqual(layout.clippedRect, layout.displayedRect)
        XCTAssertEqual(layout.normalizedBounds.minX, 0, accuracy: 0.0001)
        XCTAssertEqual(layout.normalizedBounds.minY, 112.5 / 600, accuracy: 0.0001)
        XCTAssertEqual(layout.normalizedBounds.width, 1, accuracy: 0.0001)
        XCTAssertEqual(layout.normalizedBounds.height, 375 / 600, accuracy: 0.0001)
        XCTAssertEqual(layout.hostCenter.x, 200, accuracy: 0.001)
        XCTAssertEqual(layout.hostCenter.y, 337.5, accuracy: 0.001)
        let mappedOrigin = CGPoint(
            x: layout.hostCenter.x + layout.hostTransform.a * (expectedRaw.minX - viewSize.width / 2),
            y: layout.hostCenter.y + layout.hostTransform.d * (expectedRaw.minY - viewSize.height / 2)
        )
        XCTAssertEqual(mappedOrigin.x, layout.displayedRect.minX, accuracy: 0.001)
        XCTAssertEqual(mappedOrigin.y, layout.displayedRect.minY, accuracy: 0.001)
        XCTAssertEqual(layout.containerPoint(forHost: layout.rawCenter), layout.displayCenter)
    }

    func testZoomPanClampInverseEdgesAndAnchor() {
        let zoomed = DesktopPresentation(rawBounds: rawBounds, viewSize: viewSize, zoom: 4,
                                         pan: CGPoint(x: 9999, y: 9999))
        XCTAssertEqual(zoomed.zoom, 4)
        XCTAssertEqual(zoomed.displayScale, 5, accuracy: 0.0001)
        XCTAssertEqual(zoomed.displayedSize.width, 1600, accuracy: 0.001)
        XCTAssertEqual(zoomed.displayedSize.height, 1500, accuracy: 0.001)
        XCTAssertEqual(zoomed.panLimit.x, 600, accuracy: 0.001)
        XCTAssertEqual(zoomed.panLimit.y, 450, accuracy: 0.001)
        XCTAssertEqual(zoomed.effectivePan.x, 600, accuracy: 0.001)
        XCTAssertEqual(zoomed.effectivePan.y, 450, accuracy: 0.001)
        XCTAssertEqual(zoomed.clippedRect, CGRect(x: 0, y: 0, width: 400, height: 600))
        XCTAssertEqual(zoomed.normalizedBounds, CGRect(x: 0, y: 0, width: 1, height: 1))
        let topLeft = zoomed.inverseHost(CGPoint(x: 0, y: 0))
        XCTAssertEqual(topLeft.x, 40, accuracy: 0.001)
        XCTAssertEqual(topLeft.y, 120, accuracy: 0.001)
        let bottomRight = zoomed.inverseHost(CGPoint(x: 400, y: 600))
        XCTAssertEqual(bottomRight.x, 120, accuracy: 0.001)
        XCTAssertEqual(bottomRight.y, 240, accuracy: 0.001)
        for point in [CGPoint(x: 0, y: 0), CGPoint(x: 400, y: 0),
                      CGPoint(x: 0, y: 600), CGPoint(x: 400, y: 600)] {
            let host = zoomed.inverseHost(point)
            XCTAssertTrue(zoomed.rawRect.insetBy(dx: -0.01, dy: -0.01).contains(host))
            let normalized = zoomed.inverseNormalized(point)
            XCTAssertGreaterThanOrEqual(normalized.x, rawBounds.minX - 0.001)
            XCTAssertLessThanOrEqual(normalized.x, rawBounds.maxX + 0.001)
            XCTAssertGreaterThanOrEqual(normalized.y, rawBounds.minY - 0.001)
            XCTAssertLessThanOrEqual(normalized.y, rawBounds.maxY + 0.001)
        }
        let left = DesktopPresentation(rawBounds: rawBounds, viewSize: viewSize, zoom: 4,
                                       pan: CGPoint(x: -9999, y: -9999))
        XCTAssertEqual(left.effectivePan.x, -600, accuracy: 0.001)
        XCTAssertEqual(left.effectivePan.y, -450, accuracy: 0.001)
        let lowerRight = left.inverseHost(CGPoint(x: 400, y: 600))
        XCTAssertEqual(lowerRight.x, 360, accuracy: 0.001)
        XCTAssertEqual(lowerRight.y, 420, accuracy: 0.001)
        XCTAssertEqual(DesktopPresentation(rawBounds: rawBounds, viewSize: viewSize, zoom: 0.1).zoom, 1)
        XCTAssertEqual(DesktopPresentation(rawBounds: rawBounds, viewSize: viewSize, zoom: 99).zoom, 8)
        let base = DesktopPresentation(rawBounds: rawBounds, viewSize: viewSize)
        let anchorHost = CGPoint(x: 280, y: 300)
        let target = CGPoint(x: 300, y: 250)
        let anchored = base.anchored(hostPoint: anchorHost, at: target, zoom: 4)
        let updated = DesktopPresentation(rawBounds: rawBounds, viewSize: viewSize,
                                          zoom: anchored.zoom, pan: anchored.pan)
        XCTAssertEqual(updated.zoom, 4)
        let mapped = updated.containerPoint(forHost: anchorHost)
        XCTAssertEqual(mapped.x, target.x, accuracy: 0.01)
        XCTAssertEqual(mapped.y, target.y, accuracy: 0.01)
    }

    func testRotationAndMediaChangeRefitWithClampedPan() {
        let portrait = DesktopPresentation(rawBounds: rawBounds, viewSize: CGSize(width: 400, height: 600),
                                           zoom: 3, pan: CGPoint(x: 500, y: 100))
        XCTAssertEqual(portrait.panLimit.x, 400, accuracy: 0.001)
        XCTAssertEqual(portrait.effectivePan.x, 400, accuracy: 0.001)
        let rotated = DesktopPresentation(rawBounds: rawBounds, viewSize: CGSize(width: 600, height: 400),
                                          zoom: portrait.zoom, pan: portrait.effectivePan)
        XCTAssertEqual(rotated.fitScale, 1.25, accuracy: 0.0001)
        XCTAssertEqual(rotated.zoom, 3, accuracy: 0.0001)
        XCTAssertEqual(rotated.panLimit.x, 600, accuracy: 0.001)
        XCTAssertEqual(rotated.panLimit.y, 175, accuracy: 0.001)
        XCTAssertEqual(rotated.effectivePan.x, 400, accuracy: 0.001)
        XCTAssertEqual(rotated.effectivePan.y, 100, accuracy: 0.001)
        XCTAssertEqual(rotated.normalizedBounds, CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertEqual(rotated.maskFrame, CGRect(x: 60, y: 80, width: 480, height: 200))
        let changed = DesktopPresentation(rawBounds: CGRect(x: 0.2, y: 0.25, width: 0.5, height: 0.5),
                                          viewSize: CGSize(width: 600, height: 400),
                                          zoom: 1, pan: .zero)
        XCTAssertEqual(changed.fitScale, 2, accuracy: 0.0001)
        XCTAssertEqual(changed.clippedRect.width, 600, accuracy: 0.01)
        XCTAssertEqual(changed.clippedRect.height, 400, accuracy: 0.01)
        XCTAssertEqual(changed.normalizedBounds, CGRect(x: 0, y: 0, width: 1, height: 1))
    }
}
