import XCTest

/// A room in #one shows its messages with the settings under Bedienungshilfen, one at a time. The run sets
/// them on the simulator before it starts, and names them in SETTINGS_ON; the test checks that they are on.
final class SettingsRoomUITests: NewestMessageTestCase {
    func testRoomShowsItsMessages() throws {
        let wanted = try XCTUnwrap(env["SETTINGS_ON"], "no SETTINGS_ON").split(separator: ",").map(String.init)
        let on: [String: Bool] = [
            "ReduceMotion": UIAccessibility.isReduceMotionEnabled, "BoldText": UIAccessibility.isBoldTextEnabled,
            "ReduceTransparency": UIAccessibility.isReduceTransparencyEnabled, "Contrast": UIAccessibility.isDarkerSystemColorsEnabled,
            "ButtonShapes": UIAccessibility.buttonShapesEnabled, "CrossFade": UIAccessibility.prefersCrossFadeTransitions,
            "WithoutColour": UIAccessibility.shouldDifferentiateWithoutColor, "Invert": UIAccessibility.isInvertColorsEnabled,
            "Greyscale": UIAccessibility.isGrayscaleEnabled, "VoiceOver": UIAccessibility.isVoiceOverRunning,
            "SwitchControl": UIAccessibility.isSwitchControlRunning, "SpeakScreen": UIAccessibility.isSpeakScreenEnabled,
        ]
        let now = on.filter(\.value).map(\.key).sorted()
        let note = XCTAttachment(string: "on: \(now)")
        note.name = "settings \(now.joined(separator: " "))"
        note.lifetime = .keepAlways
        add(note)
        print("SETTINGS wanted \(wanted) on \(now)")
        let size = "UICTContentSizeCategoryXXL"
        let room = try makeRoom(readUpTo: 15)
        var app = try open(room, size)
        try check(app, room, shows: 16, "opened with news")
        let jump = app.buttons["room.jumpToEnd"]
        if jump.waitForExistence(timeout: 10) { jump.tap() }
        try check(app, room, shows: Self.count, "after Zum Ende springen")
        app.terminate()
        app = try open(room, size)
        try check(app, room, shows: Self.count, "opened again from the device")
        app.terminate()
        for name in wanted where name != "none" { XCTAssertTrue(now.contains(name), "\(name) is not on, so this run says nothing about it") }
    }
}
