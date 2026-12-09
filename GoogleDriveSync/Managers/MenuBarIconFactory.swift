import AppKit

enum MenuBarIconFactory {
    static func image(
        rcloneInstalled: Bool,
        isSyncing: Bool,
        hasFolderError: Bool,
        needsReconnect: Bool,
        needsApproval: Bool
    ) -> NSImage {
        let symbol: String
        let color: NSColor

        if !rcloneInstalled {
            symbol = "exclamationmark.icloud"
            color = .systemRed
        } else if hasFolderError || needsReconnect {
            symbol = "xmark.icloud"
            color = .systemRed
        } else if needsApproval {
            symbol = "exclamationmark.icloud"
            color = .systemOrange
        } else if isSyncing {
            symbol = "arrow.triangle.2.circlepath.icloud"
            color = .systemOrange
        } else {
            symbol = "checkmark.icloud"
            color = .systemGreen
        }

        let configuration = NSImage.SymbolConfiguration(pointSize: 16, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))

        guard let image = NSImage(
            systemSymbolName: symbol,
            accessibilityDescription: "GoogleDriveSync"
        )?.withSymbolConfiguration(configuration) else {
            return NSImage(size: NSSize(width: 16, height: 16))
        }

        // A template image is recoloured by the menu bar; a non-template image keeps its colour.
        image.isTemplate = false
        return image
    }
}
