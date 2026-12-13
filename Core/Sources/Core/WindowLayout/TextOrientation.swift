import Foundation

/// The orientation of the client's text at the composition, as the client reports it in the dictionary of
/// `attributes(forCharacterIndex:lineHeightRectangle:)` under InputMethodKit's `IMKTextOrientationName`
/// ("IMKTextOrientation"): a Boolean number, false (0) for vertical text and true (1) for horizontal text.
///
/// Only that key decides. A client that does not send it, or sends something other than a number, has horizontal
/// text: the line rectangle's shape is no evidence (Safari's vertical fields report horizontal text with a tall
/// rectangle, and the system's Japanese input method shows its horizontal window there too).
public enum TextOrientation: Equatable, Sendable {
    case horizontal
    case vertical

    public init(clientAttributes attributes: [AnyHashable: Any]?, orientationKey: String) {
        guard let value = attributes?[orientationKey] as? NSNumber else {
            self = .horizontal
            return
        }
        self = value.boolValue ? .horizontal : .vertical
    }

    public var isVertical: Bool {
        self == .vertical
    }
}
