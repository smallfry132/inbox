import SwiftUI
import UIKit

/// i5 · The Home Screen icon: the white one, Ink or Green (Icon Composer files, built in).
struct IconPicker: View {
    struct Choice: Identifiable {
        let id: String?          // nil is the main icon
        let title: String
        let ground: Color
        let envelope: Color
    }
    static let choices = [
        Choice(id: nil, title: "Default", ground: .white, envelope: Color(white: 0.09)),
        Choice(id: "Inbox-Ink", title: "Ink", ground: Color(white: 0.09), envelope: .white),
        Choice(id: "Inbox-Green", title: "Green", ground: Color(red: 0.078, green: 0.502, blue: 0.239), envelope: .white),
    ]

    @State private var current = UIApplication.shared.alternateIconName
    @State private var failed: String?

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Self.choices) { c in
                let on = current == c.id
                Button { choose(c.id) } label: {
                    VStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 15, style: .continuous)
                            .fill(c.ground)
                            .frame(width: 64, height: 64)
                            .overlay {
                                Image("Envelope").resizable().scaledToFit().frame(width: 38)
                                    .foregroundStyle(c.envelope)
                            }
                            .overlay {
                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                    .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5)
                            }
                            .padding(3)
                            .overlay {
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(on ? Ink.safe : .clear, lineWidth: 2.5)
                            }
                            .shadow(color: .black.opacity(0.08), radius: 4, y: 2)
                        Text(c.title.ui).font(.system(size: 13, weight: on ? .semibold : .regular))
                            .foregroundStyle(on ? Ink.ink : Ink.muted)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(c.title.ui)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.vertical, 8)
        if let failed { Text(failed).font(.footnote).foregroundStyle(.red) }
    }

    private func choose(_ id: String?) {
        guard id != current else { return }
        UIApplication.shared.setAlternateIconName(id) { error in
            Task { @MainActor in
                if let error { failed = error.localizedDescription } else { current = id; failed = nil }
            }
        }
    }
}
