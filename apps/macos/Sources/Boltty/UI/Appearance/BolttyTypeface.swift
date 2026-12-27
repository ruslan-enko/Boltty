import AppKit
import SwiftUI

func appFont(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
  .systemFont(ofSize: size, weight: weight)
}

extension NSFont {
  var withMonospacedDigits: NSFont {
    let descriptor = fontDescriptor.addingAttributes([
      .featureSettings: [[
        NSFontDescriptor.FeatureKey.typeIdentifier: kNumberSpacingType,
        NSFontDescriptor.FeatureKey.selectorIdentifier: kMonospacedNumbersSelector,
      ]],
    ])
    return NSFont(descriptor: descriptor, size: pointSize) ?? self
  }
}

enum BolttyInterfaceTypography {
  static let display = fixed(size: 30, weight: .medium)
  static let title = Font.system(.title, weight: .medium)
  static let name = fixed(size: 15, weight: .medium)
  static let reading = fixed(size: 15)
  static let label = fixed(size: 13, weight: .medium)
  static let note = fixed(size: 13)
  static let mark = fixed(size: 11, weight: .medium)
  static let body = Font.system(.body)
  static let callout = Font.system(.callout)
  static let headline = Font.system(.headline, weight: .medium)

  static func fixed(
    size: CGFloat,
    weight: Font.Weight = .regular
  ) -> Font {
    .system(size: size, weight: weight)
  }
}
