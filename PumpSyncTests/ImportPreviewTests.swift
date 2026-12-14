import XCTest
import SwiftUI
import UIKit
@testable import PumpSync

@MainActor
final class ImportPreviewTests: XCTestCase {
    private var source: DirectImportTestSource?

    func testBackgroundCoverMakesDifferentPrivateScreensIndistinguishable() throws {
        func pixels(_ marker: Color, _ phase: ScenePhase, _ scheme: ColorScheme) throws -> Data {
            let size = CGSize(width: 220, height: 160)
            let width = Int(size.width), height = Int(size.height)
            let view = marker.frame(width: size.width, height: size.height)
                .modifier(BackgroundPrivacyCover())
                .environment(\.scenePhase, phase)
                .environment(\.colorScheme, scheme)
            // Render directly into a zeroed RGBA buffer. Asking a lazily rendered
            // CGImage for its provider data can time out on a busy simulator.
            var rgba = Data(count: width * height * 4)
            try rgba.withUnsafeMutableBytes { (buffer: UnsafeMutableRawBufferPointer) in
                let context = try XCTUnwrap(CGContext(
                    data: buffer.baseAddress, width: width, height: height,
                    bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
                ))
                ImageRenderer(content: view).render { renderedSize, draw in
                    XCTAssertEqual(renderedSize, size)
                    draw(context)
                }
            }
            return rgba
        }
        for scheme in [ColorScheme.light, .dark] {
            let activeRed = try pixels(.red, .active, scheme)
            let activeBlue = try pixels(.blue, .active, scheme)
            let coveredRed = try pixels(.red, .background, scheme)
            let coveredBlue = try pixels(.blue, .background, scheme)
            XCTAssertNotEqual(activeRed, activeBlue)
            XCTAssertEqual(coveredRed, coveredBlue, "Background must conceal all of the screen")
            let cover = try pixels(.clear, .background, scheme)
            XCTAssertEqual(cover, coveredRed)
            XCTAssertTrue(stride(from: 3, to: cover.count, by: 4).allSatisfy { cover[$0] == 255 },
                          "Every pixel must be opaque even over transparent content")
            // The switcher can show the scene before it ever reaches the background.
            XCTAssertEqual(try pixels(.red, .inactive, scheme), coveredRed)
            XCTAssertEqual(try pixels(.blue, .inactive, scheme), coveredBlue)
            XCTAssertNotEqual(coveredRed, activeRed)
            XCTAssertEqual(try pixels(.red, .active, scheme), activeRed)
        }
    }

    func testLoadedRecordsSurviveSceneBackgroundAndResume() async throws {
        let date = Date(timeIntervalSince1970: 1_791_158_400)
        let sample = SampleDTO(externalId: "retained", type: "insulin.bolus", value: 1.2, unit: "IU", startAt: date, endAt: date, metadata: [:], source: .init(deviceId: "Test pump", eventIds: ["retained"]))
        let controller = try await rendererController(samples: [sample], date: date)
        let root = { (phase: ScenePhase) in
            ImportPreviewView(controller: controller, retry: {})
                .environment(\.scenePhase, phase)
        }
        let host = UIHostingController(rootView: root(.active))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let previousWindow = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        defer {
            window.isHidden = true
            previousWindow?.makeKey()
        }
        window.rootViewController = host
        window.makeKeyAndVisible()
        try await Task.sleep(for: .milliseconds(150))
        for phase in [ScenePhase.inactive, .background, .active] {
            host.rootView = root(phase)
            try await Task.sleep(for: .milliseconds(150))
            host.view.layoutIfNeeded()
            XCTAssertEqual(findScrollView(in: host.view) != nil, phase == .active,
                           "The list containing pump records must leave the hierarchy before snapshotting")
            guard case .ready(let plan, _, _) = controller.state else {
                return XCTFail("Loaded records disappeared after scene phase \(phase)")
            }
            XCTAssertEqual(plan.samples.map(\.original.externalId), ["retained"])
            XCTAssertEqual(plan.concentration, .u200)
        }
    }

    func testInspectionOrdersNewestFirstWithoutChangingImportOrder() async throws {
        let date = Date(timeIntervalSince1970: 1_791_158_400)
        let samples = [("old", 0.0), ("latest", 120.0), ("middle-a", 60.0), ("middle-z", 60.0)].map { id, offset in
            SampleDTO(externalId: id, type: "insulin.bolus", value: 1, unit: "IU", startAt: date.addingTimeInterval(offset), endAt: date.addingTimeInterval(offset), metadata: [:], source: .init(deviceId: "Test pump", eventIds: [id]))
        }
        let controller = try await rendererController(samples: samples, date: date)
        XCTAssertEqual(controller.recordsNewestFirst.map(\.original.externalId), ["latest", "middle-z", "middle-a", "old"])
        guard case .ready(let plan, _, _) = controller.state else { return XCTFail("Expected records") }
        XCTAssertEqual(plan.samples.map(\.original.externalId), ["old", "middle-a", "middle-z", "latest"])
        XCTAssertEqual(controller.recordsNewestFirst.first?.original.value, 1)
        XCTAssertEqual(controller.recordsNewestFirst.first?.convertedValue, 2)
        XCTAssertEqual(controller.state.diagnostic, ImportPreviewDiagnostic(status: .ready, source: .tandemSource, recordCount: 4))
        XCTAssertEqual(ImportPreviewController.State.loading.diagnostic, ImportPreviewDiagnostic(status: .loading))
        controller.fail("Private test detail")
        XCTAssertEqual(controller.state.diagnostic, ImportPreviewDiagnostic(status: .failed))
        controller.cancel()
        XCTAssertEqual(controller.state.diagnostic, ImportPreviewDiagnostic(status: .idle))
    }

    func testRepeatedHourShowsTheOffsetForBothEndsAndForIndividualEvents() throws {
        let locale = Locale(identifier: "en_US")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        for (id, epoch, duration, before, after) in [
            ("America/New_York", 1_793_511_000.0, 3000.0, "GMT-4", "GMT-5"),
            ("Australia/Lord_Howe", 1_775_313_900.0, 1320.0, "GMT+11", "GMT+10:30")
        ] {
            let start = Date(timeIntervalSince1970: epoch)
            let end = start.addingTimeInterval(duration)
            let zone = try XCTUnwrap(TimeZone(identifier: id))
            let time = SourceTimePresentation(timeZone: zone, calendar: calendar, locale: locale, start: start, end: end)
            let range = time.range(from: start, to: end).components(separatedBy: " – ")
            XCTAssertEqual(range.count, 2)
            XCTAssertTrue(range.first?.contains(before) == true, range.description)
            XCTAssertTrue(range.last?.contains(after) == true, range.description)
            XCTAssertTrue(start.formatted(time.detail).contains(before))
            XCTAssertTrue(end.formatted(time.detail).contains(after))
            // Loading only one occurrence of the repeated hour is still ambiguous.
            let one = SourceTimePresentation(timeZone: zone, calendar: calendar, locale: locale, start: end, end: end)
            XCTAssertTrue(end.formatted(one.timestamp).contains(after))
        }
    }

    func testSourceDatesUseTheReportZoneForMidnightAndOmitOrdinaryOffsets() throws {
        // Both times are in the same day in UTC, on different days in Los Angeles.
        let start = Date(timeIntervalSince1970: 1_791_158_400 + 6 * 3600 + 55 * 60)
        let end = start.addingTimeInterval(600)
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let locale = Locale(identifier: "fr_FR")
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let time = SourceTimePresentation(timeZone: zone, calendar: calendar, locale: locale, start: start, end: end)
        calendar.timeZone = zone
        let local = Date.FormatStyle(date: .abbreviated, time: .shortened, locale: locale, calendar: calendar, timeZone: zone)
        let clock = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: zone)
        XCTAssertFalse(calendar.isDate(start, inSameDayAs: end))
        XCTAssertEqual(time.range(from: start, to: end), "\(start.formatted(local)) – \(end.formatted(local))")
        let earlier = start.addingTimeInterval(-60)
        XCTAssertEqual(time.range(from: earlier, to: start), "\(earlier.formatted(local)) – \(start.formatted(clock))")
    }

    func testShortBasalDurationsDoNotLookLikeZeroMinutes() {
        let start = Date(timeIntervalSince1970: 1_791_158_400)
        let end = start.addingTimeInterval(5)
        let time = SourceTimePresentation(timeZone: .gmt, calendar: Calendar(identifier: .gregorian),
                                          locale: Locale(identifier: "en_US"), start: start, end: end)
        let seconds = time.range(from: start, to: end)
        XCTAssertTrue(seconds.contains(":00:00") && seconds.contains(":00:05"), seconds)
        let fraction = time.range(from: start, to: start.addingTimeInterval(0.25))
        XCTAssertTrue(fraction.contains(":00:00.000") && fraction.contains(":00:00.250"), fraction)
    }

    func testPreviewAdoptsANewZoneOnlyOnASuccessfulRefresh() async throws {
        let start = Date(timeIntervalSince1970: 1_793_511_000)
        let end = start.addingTimeInterval(3000)
        let sample = SampleDTO(externalId: "fall", type: "insulin.basal", value: 0.5, unit: "IU",
                               startAt: start, endAt: end, metadata: [:], source: .init(deviceId: "Test pump", eventIds: ["fall"]))
        let controller = try await rendererController(samples: [sample], date: start)
        guard case .ready(let original, _, let firstZone) = controller.state else { return XCTFail("Expected initial snapshot") }
        XCTAssertEqual(firstZone, .gmt)
        let id = "America/New_York"
        await controller.load(context: original.context) { (self.request(zone: id), .u200) }
        guard case .ready(let refreshed, _, let zone) = controller.state else { return XCTFail("Expected refreshed snapshot") }
        XCTAssertEqual(zone.identifier, id)
        XCTAssertEqual(refreshed, original)
        try await capture(controller, name: "test-target-clock-change", size: CGSize(width: 375, height: 812), text: .large, color: .light)
        XCTAssertEqual(request(zone: nil).reportTimeZone, .gmt)
        XCTAssertNil(request(zone: "Invalid/Zone").reportTimeZone)
        controller.cancel()
        XCTAssertNil(controller.loadedAt)
    }

    func testFailedRefreshRetainsSnapshotConcentrationAndTimestamp() async throws {
        let date = Date(timeIntervalSince1970: 1_791_158_400)
        let controller = try await rendererController(samples: [], date: date)
        guard case .ready(let original, _, _) = controller.state else { return XCTFail("Expected initial snapshot") }
        let loadedAt = try XCTUnwrap(controller.loadedAt)
        await source?.setResult(.failure(.unavailable))
        await controller.load(context: original.context) { (self.request(zone: "America/New_York"), .u500) }
        guard case .ready(let retained, _, let zone) = controller.state else { return XCTFail("Refresh failure must keep the loaded snapshot") }
        XCTAssertEqual(retained, original)
        XCTAssertEqual(retained.concentration, .u200)
        XCTAssertEqual(controller.loadedAt, loadedAt)
        XCTAssertEqual(zone, TimeZone(identifier: "UTC"))
        XCTAssertNotNil(controller.refreshError)
        XCTAssertFalse(controller.isRefreshing)
    }

    func testRejectedReportAccessClearsTheRetainedPreview() async throws {
        let date = Date(timeIntervalSince1970: 1_791_158_400)
        let sample = SampleDTO(externalId: "previous", type: "insulin.bolus", value: 1, unit: "IU",
                               startAt: date, endAt: date, metadata: [:], source: .init(deviceId: "Test pump", eventIds: ["previous"]))
        for rejection in [DirectTandemError.credentialsRejected, .accessDenied] {
            let controller = try await rendererController(samples: [sample], date: date)
            guard case .ready(let original, _, _) = controller.state else { return XCTFail("Expected the initial snapshot") }
            XCTAssertEqual(controller.recordsNewestFirst.count, 1)
            await source?.setResult(.failure(rejection))
            await controller.load(context: original.context) { (self.request(), .u200) }
            guard case .failed(let message) = controller.state else { return XCTFail("Do not show records after access is denied") }
            XCTAssertEqual(message, rejection.localizedDescription)
            XCTAssertTrue(controller.recordsNewestFirst.isEmpty)
            XCTAssertNil(controller.refreshError)
            XCTAssertNil(controller.loadedAt)
            XCTAssertFalse(controller.isRefreshing)
        }
    }

    func testCaptureTestTargetPreviewRendererEvidence() async throws {
        let date = Date(timeIntervalSince1970: 1_791_158_400)
        let samples = [
            SampleDTO(externalId: "fixture-basal", type: "insulin.basal", value: 0.25, unit: "IU", startAt: date, endAt: date.addingTimeInterval(1800), metadata: [:], source: .init(deviceId: "Test-target sample pump", eventIds: ["fixture-basal"])),
            SampleDTO(externalId: "fixture-bolus", type: "insulin.bolus", value: 1.2, unit: "IU", startAt: date.addingTimeInterval(1800), endAt: date.addingTimeInterval(1800), metadata: [:], source: .init(deviceId: "Test-target sample pump", eventIds: ["fixture-bolus"])),
            SampleDTO(externalId: "fixture-carbs", type: "nutrition.carbohydrates", value: 24, unit: "g", startAt: date.addingTimeInterval(1800), endAt: date.addingTimeInterval(1800), metadata: [:], source: .init(deviceId: "Test-target sample pump", eventIds: ["fixture-carbs"]))
        ]
        let ready = try await rendererController(samples: samples, date: date)
        try await capture(ready, name: "test-target-ready-standard-light", size: CGSize(width: 393, height: 852), text: .large, color: .light)
        let provider = try XCTUnwrap(source)
        guard case .ready(let plan, _, _) = ready.state else { return XCTFail("Expected a loaded preview") }
        await provider.hold()
        let refresh = Task { await ready.load(context: plan.context) { (self.request(), .u200) } }
        await Task.yield()
        XCTAssertTrue(ready.isRefreshing)
        do {
            try await capture(ready, name: "test-target-refreshing", size: CGSize(width: 393, height: 852), text: .large, color: .light)
        } catch {
            await provider.release()
            throw error
        }
        await provider.release()
        await refresh.value
        try await capture(try await rendererController(samples: samples, date: date), name: "test-target-ready-AX5-dark", size: CGSize(width: 393, height: 852), text: .accessibility5, color: .dark)
        try await capture(try await rendererController(samples: samples, date: date), name: "test-target-ready-AX5-dark-rows", size: CGSize(width: 393, height: 852), text: .accessibility5, color: .dark, showLastRecord: true)
        try await capture(try await rendererController(samples: samples, date: date), name: "test-target-ready-iPad", size: CGSize(width: 820, height: 1180), text: .large, color: .light)
        let empty = try await rendererController(samples: [], date: date)
        try await capture(empty, name: "test-target-empty", size: CGSize(width: 393, height: 852), text: .large, color: .light)
        let large = (0..<1000).map { index in
            SampleDTO(externalId: "fixture-\(index)", type: "insulin.bolus", value: 1, unit: "IU", startAt: date.addingTimeInterval(Double(index)), endAt: date.addingTimeInterval(Double(index)), metadata: [:], source: .init(deviceId: "Test-target sample pump", eventIds: ["fixture-\(index)"]))
        }
        let largeController = try await rendererController(samples: large, date: date)
        try await capture(largeController, name: "test-target-large-1000", size: CGSize(width: 393, height: 852), text: .large, color: .light)
        try await capture(try await rendererController(samples: samples, date: date), name: "test-target-ready-AX5-light", size: CGSize(width: 402, height: 874), text: .accessibility5, color: .light)
        ready.fail("Your Tandem account changed. Load the records again.")
        try await capture(ready, name: "test-target-failure-light", size: CGSize(width: 402, height: 874), text: .large, color: .light, requiresReady: false)
        let context = snapshot()
        let dataSource = DirectImportTestSource(.failure(.unavailable), held: true)
        let loading = ImportPreviewController(dataSource: dataSource, currentContext: { context })
        let loadingTask = Task { await loading.load(context: context) { (self.request(), .u100) } }
        await Task.yield()
        guard case .loading = loading.state else { return XCTFail("Expected loading fixture") }
        try await capture(loading, name: "test-target-loading-light", size: CGSize(width: 402, height: 874), text: .large, color: .light, requiresReady: false)
        loading.cancel()
        await dataSource.release()
        await loadingTask.value
    }

    private func rendererController(samples: [SampleDTO], date: Date) async throws -> ImportPreviewController {
        let context = snapshot()
        let source = DirectImportTestSource(.success(.init(samples: samples, effectiveMinDate: date, effectiveMaxDate: date.addingTimeInterval(7200), dataSourceMode: .tandemSource)))
        self.source = source
        let controller = ImportPreviewController(dataSource: source, currentContext: { context })
        await controller.load(context: context) { (self.request(), .u200) }
        guard case .ready = controller.state else { throw DirectTandemError.invalidResponse }
        return controller
    }

    private func capture(_ controller: ImportPreviewController, name: String, size: CGSize, text: DynamicTypeSize, color: ColorScheme, showLastRecord: Bool = false, requiresReady: Bool = true) async throws {
        let host = UIHostingController(rootView: NavigationStack {
            // This extra test window can be inactive even while the simulator
            // is running. The separate lifecycle tests exercise the cover.
            ImportPreviewView(controller: controller, retry: {})
                .environment(\.scenePhase, .active)
        }.environment(\.dynamicTypeSize, text).environment(\.colorScheme, color))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let previousWindow = scene.keyWindow
        let window = UIWindow(windowScene: scene)
        defer {
            window.isHidden = true
            previousWindow?.makeKey()
        }
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(350))
        let scroll = try XCTUnwrap(findScrollView(in: host.view), "The preview list must be visible in \(name)")
        XCTAssertGreaterThan(scroll.contentSize.height, 0, "Empty render in \(name)")
        if showLastRecord {
            // Large SwiftUI rows are measured lazily as they come on screen.
            for _ in 0..<5 {
                let bottom = scroll.contentSize.height + scroll.adjustedContentInset.bottom - scroll.bounds.height
                guard bottom > scroll.contentOffset.y + 1 else { break }
                scroll.setContentOffset(CGPoint(x: 0, y: bottom), animated: false)
                try await Task.sleep(for: .milliseconds(150))
            }
            XCTAssertGreaterThanOrEqual(scroll.contentOffset.y + scroll.bounds.height + 1, scroll.contentSize.height)
        }
        if requiresReady {
            guard case .ready = controller.state else { return XCTFail("Renderer lost ready data before capture") }
        }
        let image = UIGraphicsImageRenderer(size: size).image { _ in
            XCTAssertTrue(host.view.drawHierarchy(in: window.bounds, afterScreenUpdates: true), "Incomplete render in \(name)")
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func findScrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView { return scroll }
        for child in view.subviews {
            if let scroll = findScrollView(in: child) { return scroll }
        }
        return nil
    }

    private func snapshot() -> ImportSessionSnapshot {
        .init(accountId: UUID(), credentialRevision: 0)
    }
    private func request(zone: String? = "UTC") -> TandemSyncRequest {
        .init(tandem: .init(username: "fixture", password: "fixture", region: "us"), minDate: nil, maxDate: nil, timeZoneIdentifier: zone)
    }

}
