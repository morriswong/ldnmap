import SwiftUI

/// Loading and error states for the street tiles, over the map. A failed load never looks like "no
/// restrictions": the error replaces the loading spinner and offers a retry.
struct LoadingErrorBanner: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: Space.item) {
            if model.isLoadingStreets {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Loading street details…")
                }
                .font(.footnote).mapChrome()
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
                .font(.footnote).mapChrome()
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
