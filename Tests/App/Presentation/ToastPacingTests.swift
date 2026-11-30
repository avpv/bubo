import XCTest
@testable import Bubo

// MARK: - Toast pacing + palette copy
//
// Pure table tests for the two pieces of planner-facing copy logic
// that have no view dependencies: how long a toast stays up for a
// given text, and that every catalogue preset explains itself.

@MainActor
final class ToastPacingTests: XCTestCase {

    func testShortTextKeepsFloorDuration() {
        XCTAssertEqual(ToastState.readingDuration(for: "Marked done"), 2.5, accuracy: 0.001)
        XCTAssertEqual(ToastState.readingDuration(for: ""), 2.5, accuracy: 0.001)
    }

    func testLongerTextStaysLonger() {
        let short = ToastState.readingDuration(for: "Scheduled backlog")
        let long = ToastState.readingDuration(for: "Scheduled backlog · Planned 3 of 7 tasks")
        XCTAssertGreaterThan(long, short)
    }

    func testDurationIsCapped() {
        let text = String(repeating: "x", count: 500)
        XCTAssertEqual(ToastState.readingDuration(for: text), 8.0, accuracy: 0.001)
    }
}

@MainActor
final class PalettePresetCopyTests: XCTestCase {

    func testEveryCataloguePresetHasSummary() {
        for preset in IntentPresets.all {
            XCTAssertNotNil(
                CommandPalette.presetSummary(preset.name),
                "preset \(preset.name ?? "nil") has no plain-language summary"
            )
        }
    }

    func testUnknownPresetHasNoSummary() {
        XCTAssertNil(CommandPalette.presetSummary("Something custom"))
        XCTAssertNil(CommandPalette.presetSummary(nil))
    }
}
