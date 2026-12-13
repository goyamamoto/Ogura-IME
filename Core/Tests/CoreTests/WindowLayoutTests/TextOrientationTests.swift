import Core
import Foundation
import Testing

/// InputMethodKit's IMKTextOrientationName, as clients send it
private let key = "IMKTextOrientation"

// Word, TextEdit and Chrome send 0 in vertical text, 1 in horizontal text
@Test func testTextOrientationFromTheClientsNumber() async throws {
    #expect(TextOrientation(clientAttributes: [key: NSNumber(value: false)], orientationKey: key) == .vertical)
    #expect(TextOrientation(clientAttributes: [key: NSNumber(value: 0)], orientationKey: key) == .vertical)
    #expect(TextOrientation(clientAttributes: [key: NSNumber(value: true)], orientationKey: key) == .horizontal)
    #expect(TextOrientation(clientAttributes: [key: NSNumber(value: 1)], orientationKey: key) == .horizontal)
    #expect(TextOrientation(clientAttributes: [key: false], orientationKey: key).isVertical)
}

// No dictionary, no key, or something that is not a number: horizontal (the rectangle's shape is never a reason)
@Test func testTextOrientationIsHorizontalWithoutTheKey() async throws {
    #expect(TextOrientation(clientAttributes: nil, orientationKey: key) == .horizontal)
    #expect(TextOrientation(clientAttributes: [:], orientationKey: key) == .horizontal)
    #expect(TextOrientation(clientAttributes: ["IMKLineHeight": NSNumber(value: 20)], orientationKey: key) == .horizontal)
    #expect(TextOrientation(clientAttributes: [key: "0"], orientationKey: key) == .horizontal)
}
