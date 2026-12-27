import SwiftUI

enum RowFocus: Hashable {
    case row(UUID), remove(UUID)

    var id: UUID {
        switch self { case .row(let id), .remove(let id): id }
    }
}

/// A photo fills its frame. A type icon keeps its shape. `behind` hints at an earlier version.
struct Thumbnail: View {
    let file: ShelfItem?
    var behind: ShelfItem?
    let size: CGSize
    var radius: CGFloat = 8

    var body: some View {
        ZStack {
            if let behind {
                picture(behind).opacity(0.4).rotationEffect(.degrees(-7)).offset(x: -2, y: -1)
            }
            if let file { picture(file) }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
    }

    private func picture(_ file: ShelfItem) -> some View {
        Image(nsImage: file.preview).resizable()
            .aspectRatio(contentMode: file.isPhoto ? .fill : .fit)
            .frame(width: size.width, height: size.height)
            .clipShape(RoundedRectangle(cornerRadius: file.isPhoto ? radius : 0))
    }
}

/// One file, or one earlier version of it. Large when it is alone on the shelf.
struct FileRow: View {
    let file: ShelfItem
    /// Set on the newest version of a file that has earlier ones.
    var row: ShelfRow?
    /// An earlier version, listed under the newest.
    var nested = false
    let large: Bool
    var joinsAbove = false
    var joinsBelow = false
    @ObservedObject var store: ShelfStore
    @ObservedObject var state: ShelfState
    let actions: ShelfActions
    let focus: FocusState<RowFocus?>.Binding
    @State private var hovered = false
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    static let height: CGFloat = 39

    private var selected: Bool { store.selected.contains(file.id) }
    private var active: Bool { hovered || focus.wrappedValue?.id == file.id }
    /// With one line showing there is nothing to choose between.
    private var choosable: Bool { store.visible.count > 1 }
    private var open: Bool { store.revealed.contains(file.group) }

    var body: some View {
        HStack(spacing: large ? 14 : 11) {
            HStack(spacing: large ? 14 : 11) {
                Thumbnail(file: file, behind: large ? row?.earlier.last : nil,
                          size: large ? CGSize(width: 70, height: 52) : CGSize(width: 36, height: 27),
                          radius: large ? 8 : 5)
                    .overlay(alignment: .bottomTrailing) {
                        if differentiate && selected && choosable {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 13))
                                .symbolRenderingMode(.palette).foregroundStyle(.black, .white).offset(x: 4, y: 3)
                        }
                    }
                VStack(alignment: .leading, spacing: 4) {
                    Text(file.name).font(.system(size: 14.5, weight: .medium)).truncationMode(.middle)
                    if large { subtitle.font(.system(size: 13)) }
                }
                .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                if !large { note.font(.system(size: 13)).foregroundStyle(muted).lineLimit(1) }
            }
            .frame(maxHeight: .infinity)
            .overlay(FileDragSource(store: store, id: file.id, commands: commands).accessibilityHidden(true))
            .help(file.url.path + "\n" + file.details)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityValue(!choosable ? "" : selected ? "Selected" : "Not selected")
            .accessibilityAddTraits(selected && choosable ? .isSelected : [])
            .accessibilityAction { store.select(file.id, toggling: true) }
            .accessibilityAction(named: Text(removeLabel), remove)
            if file.unavailable && !large {
                Button("Locate") { actions.locate(file.id) }.buttonStyle(.plain).foregroundStyle(accent)
                    .accessibilityLabel("Locate " + file.name)
            }
            if let row, !row.earlier.isEmpty { earlierButton(row) }
            // Room for the remove button, so the control beside it never moves.
            if !large { trailing } else if row?.earlier.isEmpty == false { Color.clear.frame(width: 4, height: 1) }
        }
        .padding(.horizontal, large ? 4 : 10)
        .padding(.leading, nested ? 14 : 0)
        .frame(height: large ? 52 : Self.height)
        .overlay(alignment: .trailing) {
            if large { removeButton.offset(x: 2) }
        }
        // The gaps between the parts belong to the row too.
        .background(FileDragSource(store: store, id: file.id, commands: commands).accessibilityHidden(true))
        .background { if selected && choosable { tint(accent.opacity(0.14)).padding(large ? -5 : 0) } }
        .overlay {
            if focus.wrappedValue == .row(file.id) {
                RoundedRectangle(cornerRadius: 10).strokeBorder(accent, lineWidth: 1.5)
                    .padding(large ? -5 : 0).allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .focusable().focusEffectDisabled()
        .focused(focus, equals: .row(file.id))
        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
            guard let next = store.neighbor(of: file.id, offset: press.key == .upArrow ? -1 : 1) else { return .ignored }
            store.select(next, extending: press.modifiers.contains(.shift))
            focus.wrappedValue = .row(next)
            return .handled
        }
        // Right opens the earlier versions and left closes them, as in an outline.
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            guard let row, !row.earlier.isEmpty, open == (press.key == .leftArrow) else { return .ignored }
            actions.toggleEarlier(row.id)
            return .handled
        }
        .onKeyPress(.space) {
            store.select(file.id, toggling: true)
            return .handled
        }
        .onKeyPress(keys: [.delete, .deleteForward, "\u{7F}"]) { _ in
            remove()
            return .handled
        }
    }

    private func tint(_ color: Color) -> some View {
        UnevenRoundedRectangle(topLeadingRadius: joinsAbove ? 0 : 10, bottomLeadingRadius: joinsBelow ? 0 : 10,
                               bottomTrailingRadius: joinsBelow ? 0 : 10, topTrailingRadius: joinsAbove ? 0 : 10)
            .fill(color)
    }

    @ViewBuilder private var subtitle: some View {
        if let message = store.issue ?? (file.unavailable ? "File unavailable" : state.feedback) {
            Text(message).foregroundStyle(accent).help(message)
        } else if let change = row?.change {
            let lead = Text(change.difference).foregroundStyle(change.output < change.input ? accent : muted)
            Text("\(lead)\(Text(", now " + file.size))").foregroundStyle(muted).monospacedDigit()
        } else {
            Text(file.size).foregroundStyle(muted).monospacedDigit()
        }
    }

    /// Short facts before the size in a list, where the name needs the room.
    @ViewBuilder private var note: some View {
        if file.unavailable {
            Text("Unavailable").foregroundStyle(accent)
        } else if nested {
            Text(file.isCopy ? "Earlier copy" : "Original")
        } else if store.sharedNames.contains(file.name) {
            Text(file.url.deletingLastPathComponent().lastPathComponent).truncationMode(.middle).frame(maxWidth: 110, alignment: .trailing)
        } else if let change = row?.change, let short = change.shortDifference {
            Text(short).foregroundStyle(change.output < change.input ? accent : muted).monospacedDigit()
                .help(change.difference)
        }
    }

    /// The remove button takes the place of the size, so nothing else moves.
    private var trailing: some View {
        ZStack(alignment: .trailing) {
            Text(file.unavailable ? "" : file.size).font(.system(size: 13)).foregroundStyle(muted).monospacedDigit()
                .fixedSize().opacity(active ? 0 : 1).accessibilityHidden(true)
            removeButton.offset(x: 6)
        }
        .frame(minWidth: 22, alignment: .trailing)
    }

    @ViewBuilder private var removeButton: some View {
        if active {
            Button(action: remove) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(muted)
                    .frame(width: 26, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain).focused(focus, equals: .remove(file.id))
            .accessibilityLabel(removeLabel).help(removeLabel)
        }
    }

    private func earlierButton(_ row: ShelfRow) -> some View {
        Button { actions.toggleEarlier(row.id) } label: {
            HStack(spacing: 4) {
                Text(row.earlierLabel).font(.system(size: 13))
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
            .foregroundStyle(muted).fixedSize()
            .frame(height: large ? 40 : Self.height).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel((open ? "Hide " : "Show ") + row.earlierLabel.lowercased() + ", " + file.name)
        .help(row.earlier.map(\.name).joined(separator: "\n"))
    }

    private var removeLabel: String {
        store.removesVersions(file.id) ? "Remove file and copies from shelf" : "Remove from shelf"
    }

    private var spoken: String {
        var parts = [file.name]
        if nested { parts.append(file.isCopy ? "Earlier copy" : "Original") }
        if file.unavailable { parts.append("File unavailable") }
        else if let change = row?.change { parts.append(change.difference + ", now " + file.size) }
        else { parts.append(file.size) }
        if large, let message = store.issue ?? state.feedback { parts.append(message) }
        return parts.joined(separator: ", ")
    }

    private func remove() {
        let next = store.neighbor(of: file.id, offset: 1) ?? store.neighbor(of: file.id, offset: -1)
        let focused = focus.wrappedValue?.id == file.id
        actions.remove(file.id)
        if focused, let next { focus.wrappedValue = .row(next) }
    }

    private func commands() -> [FileCommand] {
        var list: [FileCommand] = []
        if file.unavailable { list.append(FileCommand(title: "Locate…") { actions.locate(file.id) }) }
        if let row, !row.earlier.isEmpty {
            list.append(FileCommand(title: (open ? "Hide " : "Show ") + row.earlierLabel) { actions.toggleEarlier(row.id) })
        }
        list.append(FileCommand(title: store.removesVersions(file.id) ? "Remove File and Copies from Shelf"
                                    : "Remove from Shelf", action: remove))
        return list
    }
}
