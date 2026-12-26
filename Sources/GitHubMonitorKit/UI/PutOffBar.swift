import SwiftUI

/// The line under a list that says what is not in it.
///
/// Always there while something is put off: a list that is shorter than
/// GitHub's own and does not say so is a list nobody can trust.
struct PutOffBar: View {
    let state: AppState
    let controller: RefreshController
    let list: SavedList

    @StateObject private var disclosure = Disclosure()

    var body: some View {
        let items = state.selectedPutOff(in: list)
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Divider()
                Button {
                    disclosure.isExpanded.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "moon.zzz")
                        Text("\(items.count) put off")
                        Text(disclosure.isExpanded ? "Hide" : "Show")
                            .foregroundStyle(Ink.blue)
                        Spacer(minLength: 0)
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointerStyle(.link)

                if disclosure.isExpanded {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(items) { row($0) }
                        }
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                    }
                    // Beside the list and not in place of it.
                    .frame(maxHeight: 180)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func row(_ item: PullRequestItem) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).lineLimit(1)
                Text(verbatim: "\(item.repository)#\(item.number) \u{00B7} \(when(item))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button("Review") { controller.openReviews(for: [item.id]) }
            Button("Bring Back") { controller.bringBack([item.id]) }
        }
        .controlSize(.small)
    }

    private func when(_ item: PullRequestItem) -> String {
        guard let until = state.settings.putOff[item.id]?.until else { return "until the next push" }
        return "until " + until.formatted(.dateTime.weekday(.wide).hour().minute())
    }
}
