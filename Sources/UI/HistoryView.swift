import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var controller: BrowserController
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = HistoryStore.shared

    @State private var searchText = ""
    @State private var confirmClear = false

    private var results: [HistoryEntry] {
        store.search(searchText)
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.entries.isEmpty {
                    emptyState
                } else {
                    List {
                        if results.isEmpty {
                            Section {
                                Text("مفيش نتائج لـ «\(searchText)».")
                                    .font(.footnote)
                                    .foregroundColor(.secondary)
                            }
                        } else {
                            ForEach(results) { entry in
                                Button {
                                    open(entry)
                                } label: {
                                    entryRow(entry)
                                }
                                .buttonStyle(.plain)
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        store.remove(entry)
                                    } label: {
                                        Label("حذف", systemImage: "trash")
                                    }
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .searchable(text: $searchText, prompt: "ابحث في سجل التصفح")
                }
            }
            .navigationTitle("سجل التصفح")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("تم") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    if !store.entries.isEmpty {
                        Button("مسح الكل") { confirmClear = true }
                            .foregroundColor(.red)
                    }
                }
            }
            .confirmationDialog("مسح سجل التصفح بالكامل؟", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("مسح الكل", role: .destructive) {
                    store.removeAll()
                }
                Button("إلغاء", role: .cancel) {}
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "clock.arrow.circlepath")
                .font(.system(size: 42, weight: .medium))
                .foregroundColor(SafariStyle.accent)
            Text("سجل التصفح فاضي")
                .font(.headline.weight(.bold))
            Text("الصفحات اللي بتزورها هتتسجّل هنا تلقائيًا وتقدر ترجع لأي صفحة بضغطة.")
                .font(.footnote)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func entryRow(_ entry: HistoryEntry) -> some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(SafariStyle.accent.opacity(0.13))
                Text(String(entry.host.prefix(1)).uppercased())
                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                    .foregroundColor(SafariStyle.accent)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.displayTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                Text(entry.host)
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .environment(\.layoutDirection, .leftToRight)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 2) {
                Text(Self.formatter.string(from: entry.visitedAt))
                    .font(.caption2)
                    .foregroundColor(.secondary)
                Image(systemName: "chevron.left")
                    .font(.caption2.weight(.bold))
                    .foregroundColor(.secondary.opacity(0.7))
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
    }

    private func open(_ entry: HistoryEntry) {
        guard let url = URL(string: entry.url) else { return }
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            controller.navigate(to: url)
        }
    }

    private static let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ar_EG")
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        return formatter
    }()
}
