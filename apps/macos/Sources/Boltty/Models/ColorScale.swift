import AppKit

enum ColorScale: String, CaseIterable {
  case neutral
  case yellow
  case orange
  case red
  case green
  case blue

  static let steps = [50, 100, 200, 300, 400, 500, 600, 700, 800, 900, 950]

  func step(_ step: Int) -> OKLCH {
    guard let value = Self.table[self]?[step] else {
      preconditionFailure("\(self) has no step \(step)")
    }
    return value
  }

  func color(_ step: Int) -> NSColor { self.step(step).color }

  private static let table: [ColorScale: [Int: OKLCH]] = [
    .neutral: [
      50: OKLCH(0.985, 0, 0),
      100: OKLCH(0.97, 0, 0),
      200: OKLCH(0.922, 0, 0),
      300: OKLCH(0.87, 0, 0),
      400: OKLCH(0.708, 0, 0),
      500: OKLCH(0.556, 0, 0),
      600: OKLCH(0.439, 0, 0),
      700: OKLCH(0.371, 0, 0),
      800: OKLCH(0.269, 0, 0),
      900: OKLCH(0.205, 0, 0),
      950: OKLCH(0.145, 0, 0),
    ],
    .yellow: [
      50: OKLCH(0.985, 0.021, 87.2),
      100: OKLCH(0.97, 0.042, 87.2),
      200: OKLCH(0.922, 0.102, 87.2),
      300: OKLCH(0.86, 0.203, 87.2),
      400: OKLCH(0.708, 0.167, 87.2),
      500: OKLCH(0.556, 0.131, 87.2),
      600: OKLCH(0.439, 0.104, 87.2),
      700: OKLCH(0.371, 0.088, 87.2),
      800: OKLCH(0.269, 0.064, 87.2),
      900: OKLCH(0.205, 0.049, 87.2),
      950: OKLCH(0.145, 0.036, 87.2),
    ],
    .orange: [
      50: OKLCH(0.985, 0.011, 55),
      100: OKLCH(0.97, 0.022, 55),
      200: OKLCH(0.922, 0.06, 55),
      300: OKLCH(0.87, 0.104, 55),
      400: OKLCH(0.76, 0.19, 55),
      500: OKLCH(0.556, 0.157, 55),
      600: OKLCH(0.439, 0.124, 55),
      700: OKLCH(0.371, 0.105, 55),
      800: OKLCH(0.269, 0.077, 55),
      900: OKLCH(0.205, 0.059, 55),
      950: OKLCH(0.145, 0.043, 55),
    ],
    .red: [
      50: OKLCH(0.985, 0.01, 29),
      100: OKLCH(0.97, 0.019, 29),
      200: OKLCH(0.922, 0.052, 29),
      300: OKLCH(0.87, 0.09, 29),
      400: OKLCH(0.68, 0.24, 29),
      500: OKLCH(0.556, 0.24, 29),
      600: OKLCH(0.439, 0.203, 29),
      700: OKLCH(0.371, 0.172, 29),
      800: OKLCH(0.269, 0.125, 29),
      900: OKLCH(0.205, 0.096, 29),
      950: OKLCH(0.145, 0.069, 29),
    ],
    .green: [
      50: OKLCH(0.985, 0.02, 148),
      100: OKLCH(0.97, 0.043, 148),
      200: OKLCH(0.922, 0.085, 148),
      300: OKLCH(0.8, 0.15, 148),
      400: OKLCH(0.708, 0.17, 148),
      500: OKLCH(0.556, 0.17, 148),
      600: OKLCH(0.439, 0.153, 148),
      700: OKLCH(0.371, 0.133, 148),
      800: OKLCH(0.269, 0.105, 148),
      900: OKLCH(0.205, 0.084, 148),
      950: OKLCH(0.145, 0.061, 148),
    ],
    .blue: [
      50: OKLCH(0.985, 0.008, 255.5),
      100: OKLCH(0.97, 0.016, 255.5),
      200: OKLCH(0.922, 0.042, 255.5),
      300: OKLCH(0.87, 0.071, 255.5),
      400: OKLCH(0.708, 0.168, 255.5),
      500: OKLCH(0.624, 0.206, 255.5),
      600: OKLCH(0.439, 0.185, 255.5),
      700: OKLCH(0.371, 0.159, 255.5),
      800: OKLCH(0.269, 0.116, 255.5),
      900: OKLCH(0.205, 0.089, 255.5),
      950: OKLCH(0.145, 0.065, 255.5),
    ],
  ]
}
