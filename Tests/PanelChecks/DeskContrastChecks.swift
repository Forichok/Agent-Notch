import Foundation
import SwiftUI
import NotchCore

@MainActor func checkDeskContrast() throws {
    func require(_ ratio: Double, atLeast threshold: Double, _ label: String) throws {
        guard ratio >= threshold else {
            throw NSError(domain: "DeskContrastChecks", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "\(label) measured \(String(format: "%.2f", ratio)):1, expected at least \(threshold):1"
            ])
        }
    }

    for id in ThemeID.allCases {
        let search = DeskInk.theme(id, on: .search)
        try require(DeskInk.minimumContrast(DeskInk.searchIcon(id), theme: search, layers: [[]]),
                    atLeast: 3, "\(id) search magnifier")

        for surface in DeskInk.Surface.allCases {
            let theme = DeskInk.theme(id, on: surface)
            for role in DeskInk.foregroundRoles {
                let ratio = DeskInk.minimumContrast(theme.color(role), theme: theme,
                                                    layers: DeskInk.layers(surface, theme: theme))
                try require(ratio, atLeast: 4.5, "\(id) \(surface) \(role)")
            }

            for (role, primary) in [(InkRole.pillText, false), (.primaryText, true)] {
                let ratio = DeskInk.minimumContrast(theme.color(role), theme: theme,
                                                    layers: DeskInk.pillLayers(surface, theme: theme, primary: primary))
                try require(ratio, atLeast: 4.5, "\(id) \(surface) \(role)")
            }
        }
    }

    let pixel = DeskInk.theme(.pixel, on: .search)
    guard pixel.design == .monospaced, pixel.pillRadius == 0,
          pixel.color(.optionOn) == Theme.pixel.color(.optionOn),
          pixel.color(.accent) == Theme.pixel.color(.accent) else {
        throw NSError(domain: "DeskContrastChecks", code: 2, userInfo: [
            NSLocalizedDescriptionKey: "Pixel search lost its square selection or console colors"
        ])
    }
}
