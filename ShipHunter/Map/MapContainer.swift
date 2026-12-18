import SwiftUI
import MapLibre

struct MapContainer: UIViewRepresentable {
    let controller: MapController
    func makeUIView(context: Context) -> MLNMapView { controller.makeMapView() }
    func updateUIView(_ uiView: MLNMapView, context: Context) {}
}
