import Foundation

/// View › Bigger / Smaller / Actual Size: the document text size as a multiple of the theme's
/// sizes. One value for every window, remembered across launches. Steps follow Safari's zoom.
public enum TextScale {
    public static let steps: [Double] = [0.5, 0.67, 0.75, 0.85, 1, 1.15, 1.25, 1.5, 1.75, 2, 2.5, 3]
    public static let actual: Double = 1
    public static let defaultsKey = "TextScale"

    /// The next step up; `value` itself at the top.
    public static func bigger(_ value: Double) -> Double {
        steps.first { $0 > value + 0.001 } ?? steps.last!
    }

    /// The next step down; `value` itself at the bottom.
    public static func smaller(_ value: Double) -> Double {
        steps.last { $0 < value - 0.001 } ?? steps.first!
    }

    public static func canGrow(_ value: Double) -> Bool { value < steps.last! - 0.001 }
    public static func canShrink(_ value: Double) -> Bool { value > steps.first! + 0.001 }

    /// The stored scale, clamped to the steps' range; 1 when unset or invalid.
    public static func stored(_ defaults: UserDefaults = .standard) -> Double {
        let v = defaults.double(forKey: defaultsKey)
        guard v > 0, v.isFinite else { return actual }
        return min(max(v, steps.first!), steps.last!)
    }

    /// Stores the scale; Actual Size removes the key.
    public static func store(_ value: Double, _ defaults: UserDefaults = .standard) {
        if abs(value - actual) < 0.001 { defaults.removeObject(forKey: defaultsKey) }
        else { defaults.set(value, forKey: defaultsKey) }
    }
}
