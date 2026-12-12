import SwiftUI
import MapKit

/// 全屏可拖动地图：拖动即改中心点，点击也可直接选点。
/// `focus/focusToken` 用于搜索命中后把视野飞过去（token 变了才移动）。
struct MapPicker: UIViewRepresentable {
    @Binding var coord: CLLocationCoordinate2D?
    var focus: CLLocationCoordinate2D? = nil
    var focusToken: Int = 0
    var onPick: (CLLocationCoordinate2D) -> Void = { _ in }
    var onCenterChange: (CLLocationCoordinate2D) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let mv = MKMapView()
        mv.delegate = context.coordinator
        mv.isPitchEnabled = false
        mv.isRotateEnabled = false
        mv.showsCompass = false
        mv.showsUserLocation = false
        mv.pointOfInterestFilter = .includingAll

        let tap = UITapGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.handleTap(_:)))
        tap.delegate = context.coordinator
        tap.cancelsTouchesInView = false
        mv.addGestureRecognizer(tap)

        let center = coord ?? CLLocationCoordinate2D(latitude: 23.129, longitude: 113.264)
        let span = coord == nil ? 60_000.0 : 2_500.0
        mv.setRegion(MKCoordinateRegion(center: center,
                                        latitudinalMeters: span,
                                        longitudinalMeters: span),
                     animated: false)

        context.coordinator.mapView = mv
        context.coordinator.lastFocusToken = focusToken
        return mv
    }

    func updateUIView(_ mv: MKMapView, context: Context) {
        context.coordinator.parent = self

        if focusToken != context.coordinator.lastFocusToken, let f = focus {
            context.coordinator.lastFocusToken = focusToken
            mv.setRegion(MKCoordinateRegion(center: f,
                                            latitudinalMeters: 1_500,
                                            longitudinalMeters: 1_500),
                         animated: true)
        }

        let existing = mv.annotations.compactMap { $0 as? MKPointAnnotation }
        guard let c = coord else {
            mv.removeAnnotations(existing)
            return
        }
        if let first = existing.first {
            if abs(first.coordinate.latitude - c.latitude) > 0.0000001 ||
                abs(first.coordinate.longitude - c.longitude) > 0.0000001 {
                mv.removeAnnotations(existing)
                let a = MKPointAnnotation()
                a.coordinate = c
                mv.addAnnotation(a)
            }
        } else {
            let a = MKPointAnnotation()
            a.coordinate = c
            mv.addAnnotation(a)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: MapPicker
        weak var mapView: MKMapView?
        var lastFocusToken = 0

        init(_ p: MapPicker) { parent = p }

        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }

        @objc func handleTap(_ g: UITapGestureRecognizer) {
            guard let mv = mapView else { return }
            let pt = g.location(in: mv)
            let c = mv.convert(pt, toCoordinateFrom: mv)
            parent.coord = c
            parent.onPick(c)
        }

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            parent.onCenterChange(mapView.centerCoordinate)
        }
    }
}

/// 地图中心的十字准星（纯装饰，不吃触摸）—— 拖动地图对准这里
struct MapCrosshair: View {
    var body: some View {
        ZStack {
            Circle()
                .fill(Color.white)
                .frame(width: 18, height: 18)
                .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
            Circle()
                .stroke(Color(red: 0.30, green: 0.72, blue: 0.80), lineWidth: 3)
                .frame(width: 18, height: 18)
            Circle()
                .fill(Color(red: 0.91, green: 0.30, blue: 0.24))
                .frame(width: 6, height: 6)
        }
        .frame(width: 34, height: 34)
        .allowsHitTesting(false)
        .offset(y: -9)
    }
}
