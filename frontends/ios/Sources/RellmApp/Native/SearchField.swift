import SwiftUI

/// The search box every list page has, in the page itself (a tab's first page has no system navigation bar to hold a
/// `.searchable` field): a rounded field with a magnifier and a clear button. It writes every edit through its binding; the
/// model behind it decides when to ask (the feeds wait 311 ms after typing stops, as the web app's).
struct PageSearchField: View {
    @Binding var text: String
    let prompt: String
    @Environment(\.appTheme) private var theme
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
            TextField(prompt, text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($focused)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(10)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(focused ? theme.accent.opacity(0.7) : .clear, lineWidth: 1.5))
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
    }
}

private struct DraftKey: Equatable {
    var date: Date
    var on: Bool
}

/// A date and time cutoff the reader switches on and picks: "Posts Before" (only posts from before it) and "Events After"
/// (what is still going on after it). Editing the picker settles for half a second before it is applied, so the wheel doesn't
/// refetch on every tick (as the web app's).
struct CutoffRow: View {
    let title: String
    let date: Date?
    let set: (Date?) -> Void
    /// What the picker starts at when switched on.
    var initial: Date = Date()
    @State private var draft = Date()

    var body: some View {
        HStack(spacing: 10) {
            Toggle(title, isOn: Binding(get: { date != nil }, set: { on in set(on ? draft : nil) }))
                .font(.subheadline.weight(.semibold))
                .fixedSize()
            if date != nil {
                DatePicker(title, selection: $draft, displayedComponents: [.date, .hourAndMinute])
                    .labelsHidden()
                    .transition(.opacity)
            }
            Spacer(minLength: 0)
        }
        .onAppear { draft = date ?? initial }
        .onChange(of: date) { _, new in if let new, new != draft { draft = new } }
        // (Keyed by the switch too: turning the filter off cancels an edit that is still settling.)
        .task(id: DraftKey(date: draft, on: date != nil)) {
            guard let current = date, current != draft else { return }
            try? await Task.sleep(for: .milliseconds(500))
            // (Switched off while the wheel was settling: don't switch it back on.)
            if !Task.isCancelled, date != nil { set(draft) }
        }
        .animation(Motion.smooth, value: date != nil)
    }
}
