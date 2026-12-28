import Foundation
import Cocoa
import CoreGraphics
import ApplicationServices
import os.log

final class SettingsWindowController: NSWindowController, NSTextFieldDelegate {
    private var canvas: ArrangementView!
    private var fields: [String: (w: NSTextField, h: NSTextField, ox: NSTextField, oy: NSTextField)] = [:]
    private var infos: [DisplayInfo] = []
    private var offsets: [String: CGPoint] = [:]
    private var sizes: [String: CGSize] = [:]

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 560),
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered, defer: false)
        window.title = "MouseAlign — расстановка экранов"
        window.backgroundColor = NSColor.windowBackgroundColor
        window.center()
        self.init(window: window)
        buildUI()
    }

    private func makeField(_ value: String) -> NSTextField {
        let f = NSTextField(string: value)
        f.translatesAutoresizingMaskIntoConstraints = false
        f.widthAnchor.constraint(equalToConstant: 90).isActive = true
        return f
    }

    private func makeLabel(_ text: String) -> NSTextField {
        let l = NSTextField(labelWithString: text)
        l.font = .systemFont(ofSize: 11)
        l.textColor = .secondaryLabelColor
        return l
    }

    private func buildUI() {
        guard let window else { return }
        infos = DisplayManager.shared.snapshot()
        let overrides = DisplayManager.shared.loadOverrides()
        for info in infos {
            let ov = overrides[info.hwKey]
            offsets[info.hwKey] = CGPoint(x: CGFloat(ov?.offsetXMM ?? 0), y: CGFloat(ov?.offsetYMM ?? 0))
        }

        canvas = ArrangementView(frame: .zero)
        canvas.translatesAutoresizingMaskIntoConstraints = false
        canvas.infos = infos
        canvas.offsets = offsets
        for info in infos {
            sizes[info.hwKey] = CGSize(width: info.physWidthMM, height: info.physHeightMM)
        }
        canvas.sizes = sizes
        canvas.needsNormalize = true
        canvas.onOffsetsChanged = { [weak self] offsets in
            self?.offsets = offsets
            self?.syncOffsetFields()
        }
        canvas.onSizesChanged = { [weak self] sizes in
            guard let self else { return }
            self.sizes = sizes
            self.syncSizeFields()
            self.canvas.needsDisplay = true
        }
        
        // Add text field delegates to update layout immediately on input
        for info in infos {
            guard let f = fields[info.hwKey] else { continue }
            f.w.delegate = self
            f.h.delegate = self
            f.ox.delegate = self
            f.oy.delegate = self
        }

        let side = NSStackView()
        side.orientation = .vertical
        side.alignment = .leading
        side.spacing = 10
        side.translatesAutoresizingMaskIntoConstraints = false
        side.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)

        for info in infos {
            let ov = overrides[info.hwKey]
            let w = makeField(ov?.widthMM.map { String(format: "%.1f", $0) } ?? String(format: "%.1f", info.physWidthMM))
            let h = makeField(ov?.heightMM.map { String(format: "%.1f", $0) } ?? String(format: "%.1f", info.physHeightMM))
            let ox = makeField(ov?.offsetXMM.map { String(format: "%.1f", $0) } ?? "0.0")
            let oy = makeField(ov?.offsetYMM.map { String(format: "%.1f", $0) } ?? "0.0")
            fields[info.hwKey] = (w, h, ox, oy)

            let rows = NSStackView()
            rows.orientation = .vertical
            rows.spacing = 0
            rows.alignment = .leading
            rows.translatesAutoresizingMaskIntoConstraints = false
            let items: [(String, NSTextField)] = [("Ширина, мм", w), ("Высота, мм", h), ("Смещ. X, мм", ox), ("Смещ. Y, мм", oy)]
            for (i, item) in items.enumerated() {
                if i > 0 {
                    let sep = NSBox()
                    sep.boxType = .separator
                    sep.translatesAutoresizingMaskIntoConstraints = false
                    rows.addArrangedSubview(sep)
                    sep.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
                }
                let row = NSStackView(views: [makeLabel(item.0), item.1])
                row.orientation = .horizontal
                row.spacing = 8
                row.translatesAutoresizingMaskIntoConstraints = false
                row.edgeInsets = NSEdgeInsets(top: 0, left: 12, bottom: 0, right: 12)
                row.heightAnchor.constraint(equalToConstant: 36).isActive = true
                rows.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
                item.1.trailingAnchor.constraint(equalTo: row.trailingAnchor, constant: -12).isActive = true
            }

            let names = displayNames()
            let title = names[info.id] ?? info.hwKey
            let card = SettingsCard(title: title, symbol: "display", content: rows)
            card.onReset = { [weak self] in
                guard let self, let f = self.fields[info.hwKey] else { return }
                let (sw, sh) = DisplayManager.shared.systemSize(id: info.id, bounds: info.bounds, rot: info.rotation)
                f.w.stringValue = String(format: "%.1f", sw)
                f.h.stringValue = String(format: "%.1f", sh)
                f.ox.stringValue = "0.0"
                f.oy.stringValue = "0.0"
                self.offsets[info.hwKey] = .zero
                self.sizes[info.hwKey] = CGSize(width: sw, height: sh)
                self.canvas.offsets = self.offsets
                self.canvas.sizes = self.sizes
                self.canvas.needsNormalize = true
                self.canvas.needsDisplay = true
            }
            side.addArrangedSubview(card)
        }

        let save = NSButton(title: "Сохранить", target: self, action: #selector(save))
        save.bezelStyle = .rounded
        save.keyEquivalent = "\r"
        save.translatesAutoresizingMaskIntoConstraints = false

        let bottomBar = NSView()
        bottomBar.translatesAutoresizingMaskIntoConstraints = false
        let separator = NSBox()
        separator.boxType = .separator
        separator.translatesAutoresizingMaskIntoConstraints = false
        bottomBar.addSubview(separator)
        bottomBar.addSubview(save)

        let panel = NSView()
        panel.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = false
        let doc = NSView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(side)
        NSLayoutConstraint.activate([
            side.leadingAnchor.constraint(equalTo: doc.leadingAnchor),
            side.trailingAnchor.constraint(equalTo: doc.trailingAnchor),
            side.topAnchor.constraint(equalTo: doc.topAnchor),
            side.bottomAnchor.constraint(lessThanOrEqualTo: doc.bottomAnchor),
        ])
        scroll.documentView = doc
        let docHeight = doc.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor)
        docHeight.priority = .defaultHigh
        docHeight.isActive = true
        NSLayoutConstraint.activate([
            doc.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
        ])
        panel.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: panel.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: panel.bottomAnchor),
        ])
        for card in side.arrangedSubviews {
            card.widthAnchor.constraint(equalTo: doc.widthAnchor, constant: -32).isActive = true
        }

        let content = window.contentView!
        content.addSubview(canvas)
        content.addSubview(panel)
        content.addSubview(bottomBar)
        NSLayoutConstraint.activate([
            canvas.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            canvas.topAnchor.constraint(equalTo: content.topAnchor),
            canvas.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),
            canvas.widthAnchor.constraint(greaterThanOrEqualToConstant: 400),
            panel.leadingAnchor.constraint(equalTo: canvas.trailingAnchor),
            panel.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            panel.topAnchor.constraint(equalTo: content.topAnchor),
            panel.bottomAnchor.constraint(equalTo: bottomBar.topAnchor),
            panel.widthAnchor.constraint(equalToConstant: 300),
            bottomBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            bottomBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            bottomBar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            bottomBar.heightAnchor.constraint(equalToConstant: 48),
            separator.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor),
            separator.topAnchor.constraint(equalTo: bottomBar.topAnchor),
            save.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor, constant: -16),
            save.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),
        ])
    }

    private func syncOffsetFields() {
        for info in infos {
            guard let f = fields[info.hwKey], let off = offsets[info.hwKey] else { continue }
            f.ox.stringValue = String(format: "%.1f", off.x)
            f.oy.stringValue = String(format: "%.1f", off.y)
        }
    }

    private func syncSizeFields() {
        for info in infos {
            guard let f = fields[info.hwKey], let s = sizes[info.hwKey] else { continue }
            f.w.stringValue = String(format: "%.1f", s.width)
            f.h.stringValue = String(format: "%.1f", s.height)
        }
    }

    @objc private func save() {
        var overrides: [String: DisplayOverride] = [:]
        for info in infos {
            guard let f = fields[info.hwKey] else { continue }
            overrides[info.hwKey] = DisplayOverride(
                name: info.hwKey,
                widthMM: Double(f.w.stringValue),
                heightMM: Double(f.h.stringValue),
                offsetXMM: Double(f.ox.stringValue),
                offsetYMM: Double(f.oy.stringValue))
        }
        let dir = (Config.configPath as NSString).deletingLastPathComponent
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let data = try? encoder.encode(overrides) {
            try? data.write(to: URL(fileURLWithPath: Config.configPath))
        }
        DisplayManager.shared.reloadDisplays()
        infos = DisplayManager.shared.snapshot()
        canvas.infos = infos
        for info in infos {
            if sizes[info.hwKey] == nil {
                sizes[info.hwKey] = CGSize(width: info.physWidthMM, height: info.physHeightMM)
            }
        }
        canvas.sizes = sizes
        canvas.needsNormalize = true
        canvas.needsDisplay = true
    }
    
    // MARK: - NSTextFieldDelegate
    
    func controlTextDidChange(_ obj: Notification) {
        guard let textField = obj.object as? NSTextField else { return }
        
        // Find which display this field belongs to
        for info in infos {
            guard let f = fields[info.hwKey] else { continue }
            
            if textField == f.w || textField == f.h {
                // Size field changed
                if let w = Double(f.w.stringValue), let h = Double(f.h.stringValue) {
                    sizes[info.hwKey] = CGSize(width: w, height: h)
                    canvas.sizes = sizes
                    canvas.needsDisplay = true
                }
            } else if textField == f.ox || textField == f.oy {
                // Offset field changed
                if let x = Double(f.ox.stringValue), let y = Double(f.oy.stringValue) {
                    offsets[info.hwKey] = CGPoint(x: x, y: y)
                    canvas.offsets = offsets
                    canvas.needsDisplay = true
                }
            }
        }
    }
}
