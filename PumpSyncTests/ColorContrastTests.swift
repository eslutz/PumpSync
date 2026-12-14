import UIKit
import XCTest

/// Check the bundled colors in all supported appearances. XCUI audits still
/// exercise the rendered text, composited materials and system controls.
@MainActor
final class ColorContrastTests: XCTestCase {
    func testTextAndIndicatorsOnGroupedSurfaces() throws {
        for appearance in [UIUserInterfaceStyle.light, .dark] {
            for contrast in [UIAccessibilityContrast.normal, .high] {
                let traits = UITraitCollection {
                    $0.userInterfaceStyle = appearance
                    $0.accessibilityContrast = contrast
                }
                let mode = "\(appearance.rawValue) contrast \(contrast.rawValue)"
                let backgrounds = [
                    try asset("GroupedBackgroundColor", traits), UIColor.systemGroupedBackground,
                    UIColor.secondarySystemGroupedBackground, UIColor.tertiarySystemGroupedBackground
                ].map { $0.resolvedColor(with: traits) }
                for name in ["AccentColor", "StatusPositiveColor", "StatusNegativeColor", "StatusWarningColor",
                             "SecondaryTextColor", "DestructiveActionColor"] {
                    let foreground = try asset(name, traits)
                    for background in backgrounds {
                        let value = ratio(foreground, background)
                        XCTAssertGreaterThanOrEqual(value, 4.5, "\(name) on \(background), \(mode)")
                    }
                }
                let prominent = try asset("ProminentActionColor", traits)
                let positive = try asset("StatusPositiveColor", traits)
                let glyph = try asset("OnStatusPositiveColor", traits)
                XCTAssertGreaterThanOrEqual(ratio(.white, prominent), 4.5, "Primary action, \(mode)")
                XCTAssertGreaterThanOrEqual(ratio(glyph, positive), 4.5, "Completed setup step, \(mode)")
            }
        }
    }

    private func asset(_ name: String, _ traits: UITraitCollection) throws -> UIColor {
        try XCTUnwrap(UIColor(named: name)).resolvedColor(with: traits)
    }

    private func ratio(_ first: UIColor, _ second: UIColor) -> Double {
        let a = luminance(first)
        let b = luminance(second)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    private func luminance(_ color: UIColor) -> Double {
        func linear(_ value: CGFloat) -> Double {
            let component = Double(value)
            return component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
        }
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha), alpha == 1 else {
            XCTFail("Expected an opaque sRGB color")
            return 0
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}
