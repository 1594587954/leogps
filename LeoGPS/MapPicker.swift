import SwiftUI
import MapKit

/// 可点击选点的地图。点击任意位置即把坐标写回 binding。
struct MapPicker: UIViewRepresentable {
    @Binding var coord: CLLocationCoordinate2D?
    var onPick: (CLLocationCoordinate2D) -> Void = { _ in }
    /// 地图可视区中心变化时回调（配合中心准星使用，不依赖点击手势）
    var onCenterChange: (CLLocationCoordinate2D) -> Void = { _ in }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let mv = MKMapView()
        mv.delegate = context.coordinator
        mv.isPitchEnabled = false
        mv.isRotateEnabled = false
        mv.showsCompass = false
        mv.pointOfInterestFilter = .excludingAll

        let tap = UITapGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.handleTap(_:)))
        tap.delegate = context.coordinator
        tap.cancelsTouchesInView = false
        mv.addGestureRecognizer(tap)

        let center = coord ?? CLLocationCoordinate2D(latitude: 23.129, longitude: 113.264)
        let span = coord == nil ? 200_000.0 : 2_500.0
        mv.setRegion(MKCoordinateRegion(center: center,
                                        latitudinalMeters: span,
                                        longitudinalMeters: span),
                     animated: false)

        context.coordinator.mapView = mv
        return mv
    }

    func updateUIView(_ mv: MKMapView, context: Context) {
        context.coordinator.parent = self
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
            mv.removeAnnotations(existing)
            let a = MKPointAnnotation()
            a.coordinate = c
            mv.addAnnotation(a)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: MapPicker
        weak var mapView: MKMapView?

        init(_ p: MapPicker) { parent = p }

        // 让自定义 tap 与地图自身的平移/缩放手势共存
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

        // 拖动地图时把中心点报出去，供「用中心点」按钮取值
        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            parent.onCenterChange(mapView.centerCoordinate)
        }
    }
}

/// 地图中心的十字准星（纯装饰，不吃触摸）
struct MapCrosshair: View {
    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.85), lineWidth: 1.5)
                .frame(width: 22, height: 22)
            Rectangle()
                .fill(Color.white.opacity(0.85))
                .frame(width: 1, height: 34)
            Rectangle()
                .fill(Color.white.opacity(0.85))
                .frame(width: 34, height: 1)
            Circle()
                .fill(Color.red)
                .frame(width: 5, height: 5)
        }
        .shadow(color: .black.opacity(0.5), radius: 2)
        .allowsHitTesting(false)
    }
}
