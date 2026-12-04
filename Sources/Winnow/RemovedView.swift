import SwiftUI
import WinnowKit

/// The success screen after a removal: what went, how much room it took, and the way back.
struct RemovedView: View {
    @Bindable var app: AppModel
    var summary: RemovalSummary

    private var title: String {
        guard let name = summary.appName else { return L("Leftovers moved to the Trash") }
        let wholeApp = summary.records.contains { $0.items.contains { $0.kind == .app } }
        return wholeApp ? L("\(name) was removed") : L("Parts of \(name) were removed")
    }

    var body: some View {
        ZStack {
            VStack(spacing: 26) {
                DrawnCheck()
                Text(title)
                    .font(.system(size: 30, weight: .bold))
                    .multilineTextAlignment(.center)
                    .rises(after: 0.25)
                HStack(spacing: 12) {
                    tile(L("Moved to the Trash"), delay: 0.35) {
                        CountUp(value: Double(summary.freed), delay: 0.35, duration: 1) { Format.bytes(Int64($0)) }
                    }
                    tile(L("Parts"), delay: 0.42) {
                        CountUp(value: Double(summary.parts), delay: 0.35, duration: 1) { Format.count(Int($0.rounded())) }
                    }
                    if let free = summary.diskFree {
                        tile(L("Free on disk now"), delay: 0.49) {
                            CountUp(value: Double(free), delay: 0.35, duration: 1) { Format.bytes(Int64($0)) }
                        }
                    }
                }
                .frame(maxWidth: 580)
                Label(L("Everything stays in the Trash until you empty it."), systemImage: "trash")
                    .foregroundStyle(.secondary)
                    .rises(after: 0.56)
                HStack(spacing: 12) {
                    Button(L("Put Back"), systemImage: "arrow.uturn.backward") { app.putBack(summary.records) }
                        .labelStyle(.titleAndIcon)
                        .secondaryActionStyle()
                        .disabled(!summary.records.contains { app.canPutBack($0) })
                    Button(L("Done")) { app.finishRemoved() }
                        .primaryActionStyle()
                        .keyboardShortcut(.defaultAction)
                }
                .controlSize(.extraLarge)
                .rises(after: 0.63)
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if app.settings.showConfetti {
                Confetti()
            }
        }
        .navigationTitle(title)
        .toolbar(removing: .title)
    }

    private func tile(_ label: String, delay: Double, @ViewBuilder value: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            value()
                .font(.system(size: 24, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: Theme.cardRadius))
        .rises(after: delay)
    }
}
