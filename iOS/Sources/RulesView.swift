import SwiftUI
import InboxCore

/// Settings › Rules: the first rule that matches new inbox mail decides what happens to it.
struct RulesView: View {
    @Environment(PhoneStore.self) private var store
    @State private var editing: MailRule?
    @State private var adding = false

    var body: some View {
        List {
          Group {
            Section {
                ForEach(store.rules) { r in
                    Button { editing = r } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(Self.condition(r)).foregroundStyle(r.on ? Ink.ink : Ink.muted)
                                Text(Self.action(r)).font(.footnote).foregroundStyle(Ink.muted)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(get: { r.on }, set: { on in update(r.id) { $0.on = on } })).labelsHidden().tint(Ink.accent)
                        }
                    }
                    .buttonStyle(.plain)
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) { store.saveRules(store.rules.filter { $0.id != r.id }) } label: {
                            Label("Delete".ui, systemImage: "trash")
                        }
                        .tint(.red)
                    }
                }
                .onMove { from, to in var all = store.rules; all.move(fromOffsets: from, toOffset: to); store.saveRules(all) }
                Button("Add a Rule".ui) { adding = true }
            } footer: {
                Text("From the top, the first rule that matches a new mail in the inbox decides. Rules here run on this iPhone; the Mac keeps its own.".ui)
            }
                  }
          .listRowBackground(Ink.card)
        }
        .scrollContentBackground(.hidden)
        .background(Ink.ground)
        .navigationTitle("Rules".ui)
        .toolbar { if !store.rules.isEmpty { EditButton() } }
        .sheet(item: $editing) { r in RuleEditor(rule: r) { saved in update(r.id) { $0 = saved } } }
        .sheet(isPresented: $adding) {
            RuleEditor(rule: MailRule(field: .from, contains: "", action: .archive)) { store.saveRules(store.rules + [$0]) }
        }
    }

    private func update(_ id: UUID, _ change: (inout MailRule) -> Void) {
        var all = store.rules
        if let i = all.firstIndex(where: { $0.id == id }) { change(&all[i]); store.saveRules(all) }
    }

    static func condition(_ r: MailRule) -> String {
        String(format: (r.field == .from ? "Sender contains “%@”" : "Subject contains “%@”").ui, r.contains)
    }

    static func action(_ r: MailRule) -> String {
        switch r.action {
        case .archive: "Archive".ui
        case .markRead: "Mark as read".ui
        case .feed: "Put in the Feed".ui
        case .move: String(format: "Move to %@".ui, r.folder ?? "")
        }
    }
}

struct RuleEditor: View {
    @Environment(PhoneStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var rule: MailRule
    var save: (MailRule) -> Void

    var body: some View {
        NavigationStack {
            Form {
              Group {
                Section("When".ui) {
                    Picker("Field".ui, selection: $rule.field) {
                        Text("Sender".ui).tag(MailRule.Field.from)
                        Text("Subject".ui).tag(MailRule.Field.subject)
                    }
                    TextField("contains…".ui, text: $rule.contains).textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section("Do".ui) {
                    Picker("Action".ui, selection: $rule.action) {
                        Text("Archive".ui).tag(MailRule.Action.archive)
                        Text("Mark as read".ui).tag(MailRule.Action.markRead)
                        Text("Put in the Feed".ui).tag(MailRule.Action.feed)
                        Text("Move to a folder".ui).tag(MailRule.Action.move)
                    }
                    if rule.action == .move {
                        Picker("Folder".ui, selection: Binding(get: { rule.folder ?? "" }, set: { rule.folder = $0 })) {
                            ForEach(store.folderNames, id: \.self) { Text($0).tag($0) }
                        }
                    }
                }
                          }
              .listRowBackground(Ink.card)
            }
            .scrollContentBackground(.hidden)
            .background(Ink.ground)
            .tint(Ink.ink)
            .navigationTitle("Rule".ui)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel".ui) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save".ui) { save(rule); dismiss() }
                        .disabled(rule.contains.trimmingCharacters(in: .whitespaces).isEmpty || (rule.action == .move && (rule.folder ?? "").isEmpty))
                }
            }
        }
    }
}
