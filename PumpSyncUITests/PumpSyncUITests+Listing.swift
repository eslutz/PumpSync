import ImageIO
import UIKit
import UniformTypeIdentifiers
import XCTest

extension PumpSyncUITests {
    func testIPadAppStoreScreenshots() async throws {
        let orientation: UIDeviceOrientation = capturesListingLandscape ? .landscapeLeft : .portrait
        if capturesOnlyAdditionalListingScreenshots {
            try await captureAdditionalListingScreenshots(prefix: "ipad-pro-13", orientation: orientation)
            return
        }
        let initialApp = launchScreenshotFixture(
            orientation: orientation,
            launchArguments: ["--pumpsync-screenshot-initial-sync"]
        )
        XCTAssertTrue(initialApp.buttons["Start first import"].waitForExistence(timeout: 5))
        let list = initialApp.collectionViews.containing(.button, identifier: "SyncNowButton").firstMatch
        if list.exists, list.frame.width >= 900, UIApplication.shared.preferredContentSizeCategory == .large {
            let action = initialApp.buttons["SyncNowButton"].frame
            XCTAssertLessThan(action.width, list.frame.width * 0.85, "Wide windows should keep a readable form width")
            XCTAssertEqual(action.midX, list.frame.midX, accuracy: 2)
        }
        try await attachListingScreenshot(named: "ipad-pro-13-app-store-listing-01-status-overview.png", from: initialApp)
        initialApp.terminate()

        let app = launchScreenshotFixture(orientation: orientation)
        XCTAssertTrue(app.buttons["RecentSyncRow0"].waitForExistence(timeout: 5))
        try await attachListingScreenshot(named: "ipad-pro-13-app-store-listing-02-sync-workflow.png", from: app)

        navigate(to: "Settings", in: app)
        XCTAssertTrue(app.buttons["TandemAccountLink"].waitForExistence(timeout: 5))
        showImportSettingsBesideListIfSplit(in: app)
        try await attachListingScreenshot(named: "ipad-pro-13-app-store-listing-03-settings-pumpsync.png", from: app)

        tapNavigationLink("Tandem account", in: app)
        XCTAssertTrue(savedTandemEmail(in: app).waitForExistence(timeout: 5))
        try await attachListingScreenshot(named: "ipad-pro-13-app-store-listing-06-tandem-account.png", from: app)
        tapBack(in: app)

        tapNavigationLink("Apple Health", in: app)
        XCTAssertTrue(app.staticTexts["PumpSync can write"].waitForExistence(timeout: 5))
        try await attachListingScreenshot(named: "ipad-pro-13-app-store-listing-07-apple-health.png", from: app)

        tapBack(in: app)
        tapNavigationLink("Data and privacy", in: app)
        XCTAssertTrue(app.staticTexts["Pump data"].waitForExistence(timeout: 5))
        try await attachListingScreenshot(named: "ipad-pro-13-app-store-listing-08-data-handling.png", from: app)

        tapBack(in: app)
        tapNavigationLink("Support and diagnostics", in: app)
        revealDeveloperDiagnosticsSection(in: app)
        try await attachListingScreenshot(named: "ipad-pro-13-app-store-listing-09-developer.png", from: app)
        app.terminate()
        try await captureAdditionalListingScreenshots(prefix: "ipad-pro-13", orientation: orientation)
    }

    func testIPhoneAppStoreScreenshots() async throws {
        let capturesInnerDisplay = ProcessInfo.processInfo.environment["PUMPSYNC_LISTING_SCREENSHOT_URL"] != nil
        // The open Duo's screen is rotated relative to the device's portrait orientation.
        let orientation: UIDeviceOrientation = capturesInnerDisplay && !capturesListingLandscape ? .landscapeLeft : .portrait
        if capturesOnlyAdditionalListingScreenshots {
            try await captureAdditionalListingScreenshots(
                prefix: "iphone", orientation: orientation, verifyInnerDisplay: capturesInnerDisplay
            )
            return
        }
        let initialApp = launchScreenshotFixture(
            orientation: orientation,
            launchArguments: ["--pumpsync-screenshot-initial-sync"]
        )
        XCTAssertTrue(initialApp.buttons["Start first import"].waitForExistence(timeout: 5))
        if capturesInnerDisplay {
            try assertListingOnInnerDisplay(initialApp)
        }
        try await attachListingScreenshot(named: "iphone-app-store-listing-01-status-overview.png", from: initialApp)
        initialApp.terminate()

        let app = launchScreenshotFixture(orientation: orientation)
        XCTAssertTrue(app.buttons["RecentSyncRow0"].waitForExistence(timeout: 5))
        try await attachListingScreenshot(named: "iphone-app-store-listing-02-sync-workflow.png", from: app)

        navigate(to: "Settings", in: app)
        XCTAssertTrue(app.buttons["TandemAccountLink"].waitForExistence(timeout: 5))
        showImportSettingsBesideListIfSplit(in: app)
        try await attachListingScreenshot(named: "iphone-app-store-listing-03-settings-pumpsync.png", from: app)

        tapNavigationLink("Tandem account", in: app)
        XCTAssertTrue(savedTandemEmail(in: app).waitForExistence(timeout: 5))
        try await attachListingScreenshot(named: "iphone-app-store-listing-06-tandem-account.png", from: app)
        tapBack(in: app)

        tapNavigationLink("Apple Health", in: app)
        XCTAssertTrue(app.staticTexts["PumpSync can write"].waitForExistence(timeout: 5))
        try await attachListingScreenshot(named: "iphone-app-store-listing-07-apple-health.png", from: app)
        tapBack(in: app)

        tapNavigationLink("Insulin concentration", in: app)
        XCTAssertTrue(app.buttons["Concentration-U-100"].waitForExistence(timeout: 5))
        attachScreenshot(named: "iphone-insulin-concentration-alignment.png", from: app)
        tapBack(in: app)

        tapNavigationLink("Data and privacy", in: app)
        XCTAssertTrue(app.staticTexts["Pump data"].waitForExistence(timeout: 5))
        try await attachListingScreenshot(named: "iphone-app-store-listing-08-data-handling.png", from: app)
        tapBack(in: app)

        tapNavigationLink("Support and diagnostics", in: app)
        revealDeveloperDiagnosticsSection(in: app)
        try await attachListingScreenshot(named: "iphone-app-store-listing-09-developer.png", from: app)
        app.terminate()
        try await captureAdditionalListingScreenshots(prefix: "iphone", orientation: orientation)
    }

    private func captureAdditionalListingScreenshots(
        prefix: String, orientation: UIDeviceOrientation, verifyInnerDisplay: Bool = false
    ) async throws {
        let screenshotPrefix = "\(prefix)-app-store-listing"
        let setup = launchScreenshotFixture(orientation: orientation, launchArguments: ["--pumpsync-screenshot-new-account"])
        let start = setup.buttons["GetStartedButton"]
        revealFormControl(start, in: setup)
        start.tap()
        let progress = setup.descendants(matching: .any)["SetupProgress"].firstMatch
        XCTAssertTrue(progress.waitForExistence(timeout: 5))
        XCTAssertEqual(progress.label, "Step 1 of 4, Connect Tandem")
        if verifyInnerDisplay {
            try assertListingOnInnerDisplay(setup)
        }
        try await attachListingScreenshot(named: "\(screenshotPrefix)-00-connect-tandem.png", from: setup)
        setup.terminate()

        let sync = launchScreenshotFixture(orientation: orientation, launchArguments: ["--pumpsync-screenshot-sync-success"])
        let summary = sync.buttons["RecentSyncRow0"]
        revealFormControl(summary, in: sync)
        summary.tap()
        XCTAssertTrue(sync.staticTexts["SyncSamplesSaved"].waitForExistence(timeout: 5))
        try await attachListingScreenshot(named: "\(screenshotPrefix)-02a-sync-result-details.png", from: sync)
        sync.terminate()

        let preview = launchScreenshotFixture(
            orientation: orientation, launchArguments: ["--pumpsync-screenshot-preview", "populated"]
        )
        navigate(to: "Settings", in: preview)
        tapNavigationLink("Support and diagnostics", in: preview)
        tapNavigationLink("Inspect source data", in: preview)
        XCTAssertTrue(preview.staticTexts["PreviewSafetyNotice"].waitForExistence(timeout: 8))
        let record = preview.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Carbohydrates")).firstMatch
        revealFormControl(record, in: preview)
        try await attachListingScreenshot(named: "\(screenshotPrefix)-10-source-data.png", from: preview)
    }

    private func assertListingOnInnerDisplay(_ app: XCUIApplication) throws {
        let frame = try XCTUnwrap(app.screenshot().image.cgImage)
        XCTAssertTrue(
            (2006...2007).contains(min(frame.width, frame.height)) && (2852...2853).contains(max(frame.width, frame.height)),
            "Set the iPhone Duo to Open so the app is on its inner display"
        )
    }

    /// In the Settings split view the Tandem account page opens beside the list, which would make listing shot 03 the
    /// same as shot 06. Show the import settings there instead.
    private func showImportSettingsBesideListIfSplit(in app: XCUIApplication) {
        let concentration = app.buttons["InsulinConcentrationLink"]
        guard savedTandemEmail(in: app).exists, concentration.isHittable else { return }
        concentration.tap()
        XCTAssertTrue(app.buttons["Concentration-U-100"].waitForExistence(timeout: 5))
        XCTAssertFalse(savedTandemEmail(in: app).exists, "Shot 03 must differ from shot 06")
    }

    private var capturesListingLandscape: Bool {
        ProcessInfo.processInfo.environment["PUMPSYNC_LISTING_ORIENTATION"] == "landscape"
    }

    private var capturesOnlyAdditionalListingScreenshots: Bool {
        ProcessInfo.processInfo.environment["PUMPSYNC_LISTING_SCREENSHOT_SET"] == "additional"
    }

    private func attachListingScreenshot(named name: String, from app: XCUIApplication) async throws {
        guard let captureURL = ProcessInfo.processInfo.environment["PUMPSYNC_LISTING_SCREENSHOT_URL"] else {
            attachScreenshot(named: name, from: app)
            return
        }

        guard let url = URL(string: captureURL), url.scheme == "http", url.host() == "127.0.0.1",
            url.port != nil, url.user() == nil, url.password() == nil, url.query() == nil, url.fragment() == nil,
            url.path().hasPrefix("/screenshot/"), url.lastPathComponent.count >= 32
        else {
            return XCTFail("A native display capture requires a local simulator helper")
        }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        // A thrown URL error can include the complete private route in a test log.
        guard let (png, response) = try? await session.data(for: request) else {
            return XCTFail("The local simulator capture helper did not respond")
        }
        guard (response as? HTTPURLResponse)?.statusCode == 200, response.mimeType == "image/png" else {
            return XCTFail("Could not capture the native simulator display")
        }
        let attachment = XCTAttachment(data: try opaquePNG(png), uniformTypeIdentifier: UTType.png.identifier)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// simctl framebuffer captures carry an alpha channel even though every pixel is opaque.
    /// App Store Connect rejects screenshots with alpha, so redraw into an RGB bitmap and
    /// re-encode. Opaque pixels are copied unchanged.
    private func opaquePNG(_ data: Data) throws -> Data {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let colorSpace = try XCTUnwrap(image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: colorSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            )
        )
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let opaque = try XCTUnwrap(context.makeImage())
        let output = NSMutableData()
        let destination = try XCTUnwrap(
            CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil)
        )
        CGImageDestinationAddImage(destination, opaque, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination), "Could not encode the opaque screenshot")
        return output as Data
    }
}
