import UIKit
import XCTest

enum AuditedTab: String { case sync, settings }

enum TabAuditPass {
    case standard, systemTabs, contentOnly
}

@MainActor
extension XCTestCase {
    /// On iPadOS 27.2 a minimal two-tab SwiftUI app reports two unattributed UILabel
    /// findings with top tabs and zero with those tabs hidden. Require the same
    /// content to pass a second time without the tab strip. Never waive app findings.
    func checkTabAudits(in app: XCUIApplication, tab: AuditedTab, run: (TabAuditPass) -> Void) {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let affected = version.majorVersion == 27 && version.minorVersion == 2
            && UIDevice.current.userInterfaceIdiom == .pad && app.buttons["ToggleSideBar"].firstMatch.exists
        run(affected ? .systemTabs : .standard)
        guard affected else { return }
        app.terminate()
        app.launchArguments.append("--pumpsync-audit-hide-tabs-\(tab.rawValue)")
        app.launch()
        run(.contentOnly)
    }

    func auditTabContent(_ app: XCUIApplication, screen: String, pass: TabAuditPass,
                         additional: XCUIAccessibilityAuditType = [], revealCoveredText: ((XCUIElement) -> Void)? = nil) {
        let previous = continueAfterFailure
        continueAfterFailure = true
        defer { continueAfterFailure = previous }
        if pass == .contentOnly {
            XCTAssertFalse(app.buttons["arrow.triangle.2.circlepath"].firstMatch.exists,
                "The second audit must remove the system tab strip.")
        }
        var systemTabFindings = 0
        var coveredLabels: [String] = []
        do {
            let checks: XCUIAccessibilityAuditType = [.hitRegion, .textClipped, .dynamicType, .sufficientElementDescription]
            for types in [XCUIAccessibilityAuditType.contrast, checks.union(additional)] {
                try app.performAccessibilityAudit(for: types) { issue in
                    let element = issue.element
                    let evidence = "NATIVE_DETAIL_AUDIT screen=\(screen) pass=\(pass) type=\(issue.auditType) "
                        + "description=\(issue.detailedDescription) element=\(String(describing: element))"
                    print(evidence)
                    self.attachText(evidence, named: "native-detail-audit-\(screen)")
                    if let element, element.exists {
                        self.attachText("label=\(element.label) identifier=\(element.identifier) frame=\(element.frame)",
                            named: "native-detail-audit-element-\(screen)")
                    }
                    self.attachText(app.debugDescription, named: "native-detail-audit-hierarchy-\(screen)")
                    if pass == .systemTabs, element == nil, issue.auditType == .dynamicType,
                        issue.detailedDescription == "User will not be able to change the font size of this UILabel" {
                        systemTabFindings += 1
                        return systemTabFindings <= 2
                    }
                    if issue.auditType == .contrast, let element,
                        self.verifyRenderedSettingsSidebarContrast(element, in: app) { return true }
                    // Leave the audited hierarchy still until both passes finish. Only
                    // defer a covered label when the caller can scroll it into view.
                    if revealCoveredText != nil, issue.auditType == .contrast, let element,
                       element.exists, element.elementType == .staticText, !element.label.isEmpty,
                       !app.visibleContentFrame().contains(element.frame) {
                        let label = element.label
                        let candidates = app.staticTexts.matching(NSPredicate(format: "label == %@", label))
                        guard candidates.count == 1, candidates.element.frame == element.frame else { return false }
                        coveredLabels.append(label)
                        return true
                    }
                    return false
                }
            }
            if pass == .systemTabs {
                XCTAssertEqual(systemTabFindings, 2, "Reassess the measured iPadOS 27.2 top-tab behavior if it changes.")
            }
            // The Dynamic Type audit can recreate accessibility nodes. Resolve only
            // the exact, unique static text whose frame matched the original issue.
            for label in coveredLabels {
                let element = app.staticTexts.matching(NSPredicate(format: "label == %@", label)).element
                revealCoveredText?(element)
                XCTAssertTrue(element.exists)
                XCTAssertEqual(element.label, label)
                XCTAssertTrue(app.visibleContentFrame().contains(element.frame))
                let ratio = try XCTUnwrap(renderedTextContrast(element))
                XCTAssertGreaterThanOrEqual(ratio, 7)
                let evidence = "Revealed text contrast: \(label) · \(ratio):1 · \(element.frame)"
                print(evidence)
                attachText(evidence, named: "revealed-contrast-\(screen)")
            }
        } catch {
            XCTFail("\(screen) accessibility audit failed: \(error)")
        }
    }

    func attachText(_ text: String, named name: String) {
        let attachment = XCTAttachment(string: text)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// iPadOS 27.2 reports contrast failures for split Settings text with readable rendered glyphs.
    /// Check the visible text inside the sidebar against the surface actually behind it.
    func verifyRenderedSettingsSidebarContrast(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        guard UIDevice.current.userInterfaceIdiom == .pad, version.majorVersion == 27, version.minorVersion == 2,
            element.exists, element.elementType == .staticText else { return false }
        let sidebar = app.navigationBars["Settings"].firstMatch
        let window = app.windowFrame
        guard sidebar.exists, sidebar.frame.width < window.width * 0.6 else { return false }
        let frame = element.frame
        guard window.contains(frame), frame.minX >= sidebar.frame.minX,
            frame.maxX <= sidebar.frame.maxX, frame.minY >= sidebar.frame.maxY - 0.5,
            let ratio = renderedTextContrast(element), ratio >= 4.5 else { return false }
        let evidence = "Rendered Settings sidebar contrast: \(element.label) · \(ratio):1"
        print(evidence)
        let attachment = XCTAttachment(string: evidence)
        attachment.name = "settings-sidebar-rendered-contrast"
        attachment.lifetime = .keepAlways
        add(attachment)
        return true
    }

    func renderedTextContrast(_ element: XCUIElement, centeredButtonTitle: Bool = false) -> Double? {
        guard var image = element.screenshot().image.cgImage else { return nil }
        if centeredButtonTitle {
            // Exclude capsule edges and the underlying Form. The center contains
            // only the single text title and the surface it actually appears on.
            let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
            guard let titleArea = image.cropping(to: rect.insetBy(dx: rect.width * 0.25, dy: rect.height * 0.2)) else { return nil }
            image = titleArea
        }
        let width = image.width, height = image.height
        guard width > 0, height > 0 else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drew = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drew else { return nil }
        var histogram: [Int: Int] = [:]
        for offset in stride(from: 0, to: bytes.count, by: 4) where bytes[offset + 3] > 250 {
            let key = (Int(bytes[offset] >> 3) << 10) | (Int(bytes[offset + 1] >> 3) << 5) | Int(bytes[offset + 2] >> 3)
            histogram[key, default: 0] += 1
        }
        func luminance(_ key: Int) -> Double {
            let components = [(key >> 10) & 31, (key >> 5) & 31, key & 31].map { value -> Double in
                let normalized = Double(value * 8 + 4) / 255
                return normalized <= 0.04045 ? normalized / 12.92 : pow((normalized + 0.055) / 1.055, 2.4)
            }
            return components[0] * 0.2126 + components[1] * 0.7152 + components[2] * 0.0722
        }
        guard let background = histogram.max(by: { $0.value < $1.value }) else { return nil }
        let backgroundLuminance = luminance(background.key)
        let foreground = histogram.filter { abs(luminance($0.key) - backgroundLuminance) > 0.15 && $0.value >= max(3, width * height / 1000) }.max { $0.value < $1.value }
        guard let foreground else { return nil }
        let foregroundLuminance = luminance(foreground.key)
        return (max(backgroundLuminance, foregroundLuminance) + 0.05) / (min(backgroundLuminance, foregroundLuminance) + 0.05)
    }
}
