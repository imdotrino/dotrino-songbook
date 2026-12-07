import SwiftUI

/// The lists of a song — the PWA's ListPicker.vue: a button with how many lists it is in, and a
/// popover to tick several and create a new one.
struct ListPicker: View {
    @ObservedObject var m: AppModel
    let songId: String
    /// The song's `lists` (from the row: no search through every song in each redraw).
    let songLists: [String]?
    @State private var open = false
    @State private var name = ""

    private var inLists: [String] {
        (songLists ?? []).filter { id in m.lists.contains { $0.id == id } }
    }

    var body: some View {
        let count = inLists.count
        Button { open = true } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "text.badge.plus").font(.system(size: 18))
                    .foregroundColor(count > 0 ? Palette.accent : Palette.muted)
                    .frame(width: 40, height: 40).contentShape(Rectangle())
                if count > 0 {
                    Text("\(count)").font(.system(size: 10, weight: .bold)).foregroundColor(Palette.onAccent)
                        .frame(minWidth: 16, minHeight: 16).background(Circle().fill(Palette.accent)).offset(x: -2, y: 2)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(t("lists.pick")).accessibilityValue("\(count)")
        .accessibilityIdentifier("song-lists")
        .popover(isPresented: $open) {
            menu.presentationCompactAdaptation(.popover)
        }
    }

    private var menu: some View {
        VStack(alignment: .leading, spacing: 4) {
            if m.lists.isEmpty {
                Text(t("lists.none")).font(.footnote).foregroundColor(Palette.muted).padding(.bottom, 4)
            }
            ForEach(m.lists) { l in
                let on = inLists.contains(l.id)
                Button { m.toggleSongList(songId, l.id) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: on ? "checkmark.square.fill" : "square").foregroundColor(on ? Palette.accent : Palette.muted)
                        Text(l.name).foregroundColor(Palette.text)
                        Spacer(minLength: 0)
                    }.padding(.vertical, 6).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : []).accessibilityIdentifier("list-opt-\(l.name)")
            }
            Divider().padding(.vertical, 4)
            HStack(spacing: 6) {
                TextField(t("lists.newPlaceholder"), text: $name).textFieldStyle(.roundedBorder).autocorrectionDisabled()
                    .onSubmit { add() }.accessibilityIdentifier("list-new-name")
                Button(t("lists.add")) { add() }.buttonStyle(Pill(small: true))
                    .disabled(name.jsTrim.isEmpty).accessibilityIdentifier("list-new-add")
            }
        }
        .padding(14)
        .frame(minWidth: 260)
        .accessibilityElement(children: .contain).accessibilityIdentifier("song-lists-menu")
    }

    private func add() {
        guard let l = m.createList(name) else { return }
        name = ""
        if !inLists.contains(l.id) { m.toggleSongList(songId, l.id) }
    }
}

/// A search field with its own clear button (the PWA's SearchField.vue).
func searchField(_ title: String, _ text: Binding<String>, id: String, onClear: @escaping () -> Void = {}) -> some View {
    HStack(spacing: 6) {
        TextField(title, text: text).textFieldStyle(.plain).autocorrectionDisabled().accessibilityIdentifier(id)
        if !text.wrappedValue.isEmpty {
            Button { text.wrappedValue = ""; onClear() } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 18)).foregroundColor(Palette.muted)
                    .frame(width: 30, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel(t("search.clear")).accessibilityIdentifier("\(id)-clear")
        }
    }
    .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 6).frame(minHeight: 46)
    .background(RoundedRectangle(cornerRadius: 14).fill(Palette.card))
    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Palette.line2))
}

/// The library while a list is being reordered: its songs in one column, dragged by their handle.
struct ListOrderView: View {
    @ObservedObject var m: AppModel
    let list: SongList
    @State private var order: [String] = []

    var body: some View {
        List {
            ForEach(order, id: \.self) { id in
                if let s = m.songs.first(where: { $0.id == id }) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.title).font(.body.bold()).foregroundColor(Palette.text).lineLimit(1)
                        Text(s.artist.isEmpty ? t("library.noArtist") : s.artist).font(.subheadline).foregroundColor(Palette.muted).lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(t("lists.dragHandle", ["title": s.title]))
                    .accessibilityIdentifier("list-order-row")
                    .listRowBackground(Palette.card)
                }
            }
            .onMove { from, to in
                order.move(fromOffsets: from, toOffset: to)
                m.reorderList(list.id, order)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .environment(\.editMode, .constant(.active))
        .onAppear { order = m.songs(of: list).map(\.id) }
        .accessibilityIdentifier("list-order")
    }
}
