import SwiftUI

/// Sits at the top of the map screen so the colours' time is never a silent surprise.
struct NotNowBanner: View {
    let model: AppModel

    var body: some View {
        if !model.isNow {
            HStack {
                Image(systemName: "clock")
                Text(momentText)
                Spacer()
                Button("Back to now") { model.useNow() }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(UIColor.brandYellow))
                    .foregroundStyle(.black)
            }
            .font(.footnote)
            .padding(10)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .combine)
        }
    }

    private var momentText: String { "Showing " + ClockText.moment(model.moment) }
}

/// Loading and error states for the street tiles. A failed load never looks like "no
/// restrictions": the error replaces the loading spinner and offers a retry.
struct LoadingErrorBanner: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 8) {
            if model.isLoadingStreets {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading street details…")
                }
                .font(.footnote)
                .padding(8)
                // RoundedRectangle, not Capsule: at the largest Dynamic Type sizes the text can
                // wrap, and a capsule's corner (half the height) would then clip the spinner.
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityElement(children: .combine)
            }
            if let error = model.loadError {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    Text(error)
                    Spacer()
                    Button("Retry") { retry() }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(UIColor.brandYellow))
                        .foregroundStyle(.black)
                }
                .font(.footnote)
                .padding(10)
                .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                .accessibilityElement(children: .combine)
            }
        }
    }

    private func retry() {
        Task {
            if model.zones.isEmpty { await model.start() } else { await model.reloadStreets() }
        }
    }
}
