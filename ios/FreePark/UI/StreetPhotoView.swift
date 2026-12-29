import MapKit
import SwiftUI

/// Apple's street-level photos (Look Around) for a place. A tap opens them full-screen.
struct StreetPhotoView: View {
    let coordinate: CLLocationCoordinate2D
    private enum Photo { case loading, found(MKLookAroundScene), missing, failed }
    @State private var photo = Photo.loading

    var body: some View {
        Group {
            switch photo {
            case .loading:
                box.overlay(ProgressView())
            case .found(let scene):
                LookAroundPreview(initialScene: scene)
                    .frame(height: 160)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .accessibilityLabel("Street view. Opens full-screen.")
            case .missing:
                Text("No street view here.").font(.footnote).foregroundStyle(.secondary)
            case .failed:
                Text("Couldn't load street view.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        // A new place cancels the old request, so a late photo can't show for the wrong street.
        .task(id: "\(coordinate.latitude),\(coordinate.longitude)") {
            photo = .loading
            do {
                let scene = try await MKLookAroundSceneRequest(coordinate: coordinate).scene
                guard !Task.isCancelled else { return }
                photo = scene.map(Photo.found) ?? .missing
            } catch {
                if !Task.isCancelled { photo = .failed }
            }
        }
    }

    private var box: some View {
        RoundedRectangle(cornerRadius: 14).fill(Color(.secondarySystemBackground)).frame(height: 160)
    }
}
