import Foundation
import Cocoa
import CoreGraphics
import ApplicationServices
import os.log

final class SettingsCard: NSView {
    var onReset: (() -> Void)?

    init(title: String, symbol: String, content: NSStackView) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true

        let icon = NSView()
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.wantsLayer = true
        icon.layer?.cornerRadius = 7
        icon.layer?.backgroundColor = NSColor(calibratedWhite: 0.62, alpha: 1).cgColor
        let iconView = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconView.contentTintColor = .white
        iconView.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        icon.addSubview(iconView)

        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        label.textColor = .labelColor
        label.translatesAutoresizingMaskIntoConstraints = false

        let reset = NSButton()
        reset.translatesAutoresizingMaskIntoConstraints = false
        reset.isBordered = false
        reset.bezelStyle = .inline
        reset.image = NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: "Сбросить")
        reset.contentTintColor = .secondaryLabelColor
        reset.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        reset.target = self
        reset.action = #selector(resetTapped)
        reset.toolTip = "Восстановить значения из системы"

        content.translatesAutoresizingMaskIntoConstraints = false

        let header = NSStackView(views: [icon, label])
        header.orientation = .horizontal
        header.spacing = 10
        header.translatesAutoresizingMaskIntoConstraints = false
        header.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 10, right: 12)

        addSubview(header)
        addSubview(reset)
        addSubview(content)

        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 28),
            icon.heightAnchor.constraint(equalToConstant: 28),
            iconView.centerXAnchor.constraint(equalTo: icon.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: reset.leadingAnchor, constant: -8),
            header.topAnchor.constraint(equalTo: topAnchor),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
            reset.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            reset.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor),
            content.trailingAnchor.constraint(equalTo: trailingAnchor),
            content.topAnchor.constraint(equalTo: header.bottomAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
    }

    @objc private func resetTapped() { onReset?() }
}
