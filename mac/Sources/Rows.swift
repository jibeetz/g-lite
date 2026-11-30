import AppKit

// The rows layout of Windows (app/Rows.cs): titled sections, one below the other, their rows on the page without box or rules,
// each with a title and a hint under it at the left and one control at the right. A page keeps the device's picture above them (sticky) and
// scrolls the sections under it. A row or section the device doesn't have is hidden (isHidden), one that doesn't apply now greyed
// (RowView.enable); a stack view leaves hidden views out, so nothing moves by hand as Windows' RowLayout does.
enum Rows {
    static let height: CGFloat = 44, inset: CGFloat = 0
    // Every kind of control has one width in a row, so the same control looks the same on every screen.
    static let controlWidth: CGFloat = 240, valueWidth: CGFloat = 64
    // The picture and the sections keep the window's usual width, centred, when the window is wider (full screen): a key picture's
    // height follows its width, so it pushed the rows out of sight.
    static let maxWidth: CGFloat = 640

    // A section: its heading in small dim spaced capitals (Windows' Rows.Heading), then its rows.
    static func section(_ title: String, _ rows: [NSView]) -> NSStackView {
        let heading = NSTextField(labelWithAttributedString: NSAttributedString(string: title.uppercased(), attributes: [
            .font: NSFont.systemFont(ofSize: 10, weight: .semibold), .foregroundColor: NSColor.secondaryLabelColor, .kern: 1.2]))
        heading.setAccessibilityLabel(title)
        let box = SectionBox(rows)
        let section = NSStackView(views: [heading, box])
        section.orientation = .vertical
        section.alignment = .leading
        section.spacing = 6
        box.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
        return section
    }

    // A row: title and hint at the left, the control at the right, centred in the row's height.
    static func row(_ title: String, _ hint: String, _ control: NSView) -> RowView { RowView(title, hint, control) }

    // A slider with its value at its left, as "100%".
    static func slider(_ slider: NSSlider, _ value: NSTextField) -> NSView {
        value.alignment = .right
        let holder = NSStackView(views: [value, slider])
        holder.spacing = 8
        value.widthAnchor.constraint(equalToConstant: valueWidth).isActive = true
        slider.widthAnchor.constraint(equalToConstant: controlWidth).isActive = true
        return holder
    }

    // A paragraph across a section, as tall as its lines.
    static func note(_ text: String) -> NSView {
        let label = Ui.hint(text)
        label.preferredMaxLayoutWidth = 560
        let holder = NSView()
        label.translatesAutoresizingMaskIntoConstraints = false
        holder.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: holder.topAnchor, constant: 14),
            label.bottomAnchor.constraint(equalTo: holder.bottomAnchor, constant: -14),
            label.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: inset),
            label.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -inset),
        ])
        return holder
    }

    // Pictures that take turns in the sticky place (the key picture, the Game view's), each the full width.
    static func sticky(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.spacing = 0
        for view in views { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        return stack
    }

    // The page: header, then the sticky picture (if any), then the sections, which scroll; the status line and buttons at the
    // bottom, under a line.
    static func page(header: NSView, sticky: NSView?, sections: [NSView], status: NSView?, buttons: [NSView]) -> NSView {
        var stickyHolder: NSView?
        if let sticky = sticky {
            let holder = NSView()
            sticky.translatesAutoresizingMaskIntoConstraints = false
            holder.addSubview(sticky)
            let fill = sticky.widthAnchor.constraint(equalTo: holder.widthAnchor)
            fill.priority = .defaultHigh
            NSLayoutConstraint.activate([
                fill, sticky.widthAnchor.constraint(lessThanOrEqualToConstant: maxWidth),
                sticky.centerXAnchor.constraint(equalTo: holder.centerXAnchor),
                sticky.topAnchor.constraint(equalTo: holder.topAnchor), sticky.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
            ])
            stickyHolder = holder
        }
        let top = NSStackView(views: [header] + (stickyHolder.map { [$0] } ?? []))
        top.orientation = .vertical
        top.alignment = .leading
        top.spacing = 18
        if let holder = stickyHolder { holder.widthAnchor.constraint(equalTo: top.widthAnchor).isActive = true }

        let content = NSStackView(views: sections)
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 28
        for section in sections { section.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true }
        let document = FlippedView()
        content.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(content)
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = document
        document.translatesAutoresizingMaskIntoConstraints = false
        let clip = scroll.contentView
        NSLayoutConstraint.activate([
            document.topAnchor.constraint(equalTo: clip.topAnchor),
            document.leadingAnchor.constraint(equalTo: clip.leadingAnchor),
            document.widthAnchor.constraint(equalTo: clip.widthAnchor),
            content.topAnchor.constraint(equalTo: document.topAnchor),
            content.leadingAnchor.constraint(greaterThanOrEqualTo: document.leadingAnchor, constant: 24),
            content.centerXAnchor.constraint(equalTo: document.centerXAnchor),
            content.widthAnchor.constraint(lessThanOrEqualToConstant: maxWidth),
            { let fill = content.widthAnchor.constraint(equalTo: document.widthAnchor, constant: -48); fill.priority = .defaultHigh; return fill }(),
            content.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -16),
        ])

        let line = NSBox()
        line.boxType = .separator
        let footer = NSStackView(views: (status.map { [$0] } ?? []) + buttons)
        footer.distribution = .fill
        status?.setContentHuggingPriority(.defaultLow, for: .horizontal)
        status?.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for button in buttons { button.setContentHuggingPriority(.required, for: .horizontal) }

        let page = NSView()
        for view in [top, scroll] { view.translatesAutoresizingMaskIntoConstraints = false; page.addSubview(view) }
        NSLayoutConstraint.activate([
            top.topAnchor.constraint(equalTo: page.safeAreaLayoutGuide.topAnchor, constant: 16),
            top.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: 24),
            top.trailingAnchor.constraint(equalTo: page.trailingAnchor, constant: -24),
            scroll.topAnchor.constraint(equalTo: top.bottomAnchor, constant: 18),
            scroll.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: page.trailingAnchor),
        ])
        // Without a status line or buttons (Settings), no footer.
        if status == nil && buttons.isEmpty {
            scroll.bottomAnchor.constraint(equalTo: page.bottomAnchor).isActive = true
            return page
        }
        for view in [line, footer] { view.translatesAutoresizingMaskIntoConstraints = false; page.addSubview(view) }
        NSLayoutConstraint.activate([
            scroll.bottomAnchor.constraint(equalTo: line.topAnchor),
            line.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: page.trailingAnchor),
            footer.topAnchor.constraint(equalTo: line.bottomAnchor, constant: 12),
            footer.leadingAnchor.constraint(equalTo: page.leadingAnchor, constant: 24),
            footer.trailingAnchor.constraint(equalTo: page.trailingAnchor, constant: -24),
            footer.bottomAnchor.constraint(equalTo: page.bottomAnchor, constant: -14),
            footer.heightAnchor.constraint(greaterThanOrEqualToConstant: 28),
        ])
        return page
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

// A section's rows, on the page.
final class SectionBox: NSView {
    private let stack: NSStackView

    init(_ rows: [NSView]) {
        stack = NSStackView(views: rows)
        super.init(frame: .zero)
        stack.orientation = .vertical
        stack.spacing = 0
        stack.alignment = .leading
        for row in rows { row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
}

final class RowView: NSView {
    let title: NSTextField, hint: NSTextField
    let control: NSView

    init(_ titleText: String, _ hintText: String, _ rowControl: NSView) {
        title = NSTextField(labelWithString: titleText)
        hint = NSTextField(wrappingLabelWithString: hintText)
        control = rowControl
        super.init(frame: .zero)
        title.font = .systemFont(ofSize: NSFont.systemFontSize)
        hint.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        hint.textColor = .secondaryLabelColor
        // Each line ends with an ellipsis at the control, the whole text in the tooltip (Windows' RowTitle).
        hint.maximumNumberOfLines = 1
        for label in [title, hint] { label.lineBreakMode = .byTruncatingTail }
        for label in [title, hint] { label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        // The control keeps its size; the text takes the rest of the row.
        if let stack = control as? NSStackView { stack.setHuggingPriority(.required, for: .horizontal) }
        control.setContentHuggingPriority(.required, for: .horizontal)
        let text = NSStackView(views: [title, hint])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 1
        for view in [text, control] { view.translatesAutoresizingMaskIntoConstraints = false; addSubview(view) }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: Rows.height),
            text.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 4),
            text.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -4),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
            text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Rows.inset),
            control.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Rows.inset),
            control.centerYAnchor.constraint(equalTo: centerYAnchor),
            text.trailingAnchor.constraint(equalTo: control.leadingAnchor, constant: -12),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    // An empty hint takes no line, so the title is centred (the G keys' rows).
    override func layout() {
        hint.isHidden = hint.stringValue.isEmpty
        super.layout()
        let cut = title.intrinsicContentSize.width > title.frame.width + 1
            || (!hint.isHidden && hint.intrinsicContentSize.width > hint.frame.width + 1)
        toolTip = cut ? title.stringValue + (hint.isHidden ? "" : "\n" + hint.stringValue) : nil
    }

    // A row whose setting doesn't apply now is greyed, both lines.
    func enable(_ on: Bool) {
        title.textColor = on ? .labelColor : .tertiaryLabelColor
        hint.textColor = on ? .secondaryLabelColor : .tertiaryLabelColor
    }
}
