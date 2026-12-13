import SwiftUI
import MapKit

/// 全屏可拖动地图：拖动即改中心点，点击也可直接选点。
/// `focus/focusToken` 用于搜索命中后把视野飞过去（token 变了才移动）。
/// `land/latToken` 用于「定位真的生效」时把地图挪过去 + 落点波纹动画。
struct MapPicker: UIViewRepresentable {
    @Binding var coord: CLLocationCoordinate2D?
    var actual: CLLocationCoordinate2D? = nil
    var focus: CLLocationCoordinate2D? = nil
    var focusToken: Int = 0
    var land: CLLocationCoordinate2D? = nil
    var landToken: Int = 0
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
        context.coordinator.lastLandToken = landToken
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

        // 定位生效：地图滑过去 + 放大到街区级 + 落点波纹
        if landToken != context.coordinator.lastLandToken, let c = land {
            context.coordinator.lastLandToken = landToken
            context.coordinator.drop(mv, at: c)
        }

        context.coordinator.updateActualLocation(mv, coordinate: actual)

        let existing = mv.annotations.compactMap { $0 as? MKPointAnnotation }
        if !existing.isEmpty { mv.removeAnnotations(existing) }
    }

    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        var parent: MapPicker
        weak var mapView: MKMapView?
        var lastFocusToken = 0
        var lastLandToken = 0
        private var actualMarker: ActualLocationMark?

        init(_ p: MapPicker) { parent = p }

        func gestureRecognizer(_ g: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            true
        }

        @objc func handleTap(_ g: UITapGestureRecognizer) {
            guard let mv = mapView else { return }
            let pt = g.location(in: mv)
            let c = mv.convert(pt, toCoordinateFrom: mv)
            mv.setRegion(MKCoordinateRegion(center: c, span: mv.region.span), animated: true)
            parent.coord = c
            parent.onPick(c)
        }

        func updateActualLocation(_ mapView: MKMapView, coordinate: CLLocationCoordinate2D?) {
            guard let coordinate else {
                if let actualMarker { mapView.removeAnnotation(actualMarker) }
                actualMarker = nil
                return
            }
            if let actualMarker {
                let changed = abs(actualMarker.coordinate.latitude - coordinate.latitude) > 1e-8
                    || abs(actualMarker.coordinate.longitude - coordinate.longitude) > 1e-8
                if changed { actualMarker.coordinate = coordinate }
            } else {
                let marker = ActualLocationMark(coordinate)
                actualMarker = marker
                mapView.addAnnotation(marker)
            }
        }

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) {
            parent.onCenterChange(mapView.centerCoordinate)
        }

        /// 落点动画：先把地图挪过去（带过渡），再放一个扩散波纹 + 弹一下的点
        func drop(_ mv: MKMapView, at c: CLLocationCoordinate2D) {
            mv.removeAnnotations(mv.annotations.filter { $0 is LandMark })
            let mark = LandMark(c)
            mv.addAnnotation(mark)

            // 街区级视野（约 1.2km），拖动过来时能明显看出"挪到了这里"
            let currentMeters = mv.region.span.longitudeDelta * 111_000
            let meters = min(max(currentMeters * 0.45, 900), 3_000)
            mv.setRegion(MKCoordinateRegion(center: c,
                                            latitudinalMeters: meters,
                                            longitudinalMeters: meters),
                         animated: true)

            DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { [weak mv] in
                guard let mv = mv, mv.annotations.contains(where: { $0 === mark }) else { return }
                mv.removeAnnotation(mark)
            }
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is ActualLocationMark {
                let view = mapView.dequeueReusableAnnotationView(withIdentifier: ActualLocationView.reuseID)
                    as? ActualLocationView ?? ActualLocationView(annotation: annotation,
                                                                  reuseIdentifier: ActualLocationView.reuseID)
                view.annotation = annotation
                return view
            }
            guard annotation is LandMark else { return nil }
            let v = mapView.dequeueReusableAnnotationView(withIdentifier: LandMarkView.reuseID)
                as? LandMarkView ?? LandMarkView(annotation: annotation, reuseIdentifier: LandMarkView.reuseID)
            v.annotation = annotation
            return v
        }

        func mapView(_ mapView: MKMapView, didAdd views: [MKAnnotationView]) {
            for v in views where v is LandMarkView {
                (v as? LandMarkView)?.play()
            }
        }
    }
}

final class ActualLocationMark: NSObject, MKAnnotation {
    dynamic var coordinate: CLLocationCoordinate2D
    init(_ coordinate: CLLocationCoordinate2D) { self.coordinate = coordinate }
}

final class ActualLocationView: MKAnnotationView {
    static let reuseID = "actualLocation"

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 24, height: 24)
        backgroundColor = .clear
        canShowCallout = false
        isUserInteractionEnabled = false
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.2
        layer.shadowRadius = 3
        layer.shadowOffset = CGSize(width: 0, height: 1)

        let outer = UIView(frame: bounds)
        outer.backgroundColor = .white
        outer.layer.cornerRadius = 12
        addSubview(outer)
        let dot = UIView(frame: CGRect(x: 5, y: 5, width: 14, height: 14))
        dot.backgroundColor = UIColor(red: 0.23, green: 0.53, blue: 0.82, alpha: 1)
        dot.layer.cornerRadius = 7
        outer.addSubview(dot)
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// 落点标记（只用于动画，不是可点的兴趣点）
final class LandMark: NSObject, MKAnnotation {
    dynamic var coordinate: CLLocationCoordinate2D
    init(_ c: CLLocationCoordinate2D) { coordinate = c }
}

/// 一圈扩散波纹 + 中间一个弹出来的实心点
final class LandMarkView: MKAnnotationView {
    static let reuseID = "landMark"
    private let ring = CAShapeLayer()
    private let dot = CAShapeLayer()
    private let halo = CAShapeLayer()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 30, height: 30)
        backgroundColor = .clear
        canShowCallout = false
        isUserInteractionEnabled = false
        centerOffset = .zero

        let accent = UIColor(red: 0.18, green: 0.40, blue: 0.76, alpha: 1)

        halo.path = UIBezierPath(ovalIn: CGRect(x: 3, y: 3, width: 24, height: 24)).cgPath
        halo.fillColor = UIColor.black.withAlphaComponent(0.18).cgColor
        layer.addSublayer(halo)

        ring.path = UIBezierPath(ovalIn: CGRect(x: 2, y: 2, width: 26, height: 26)).cgPath
        ring.fillColor = UIColor.clear.cgColor
        ring.strokeColor = accent.cgColor
        ring.lineWidth = 3
        layer.addSublayer(ring)

        dot.path = UIBezierPath(ovalIn: CGRect(x: 8, y: 8, width: 14, height: 14)).cgPath
        dot.fillColor = accent.cgColor
        dot.strokeColor = UIColor.white.cgColor
        dot.lineWidth = 2.5
        layer.addSublayer(dot)
    }

    required init?(coder: NSCoder) { fatalError() }

    func play() {
        ring.removeAllAnimations()
        dot.removeAllAnimations()
        halo.removeAllAnimations()

        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 0.25
        scale.toValue = 3.2
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1.0
        fade.toValue = 0.0
        let group = CAAnimationGroup()
        group.animations = [scale, fade]
        group.duration = 1.10
        group.timingFunction = CAMediaTimingFunction(name: .easeOut)
        group.repeatCount = 2
        ring.add(group, forKey: "ripple")

        let pop = CASpringAnimation(keyPath: "transform.scale")
        pop.fromValue = 0.2
        pop.toValue = 1.0
        pop.damping = 9
        pop.initialVelocity = 7
        pop.duration = 0.55
        dot.add(pop, forKey: "pop")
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
                .stroke(Color(red: 0.18, green: 0.40, blue: 0.76), lineWidth: 3)
                .frame(width: 18, height: 18)
            Circle()
                .fill(Color(red: 0.12, green: 0.57, blue: 0.55))
                .frame(width: 6, height: 6)
        }
        .frame(width: 34, height: 34)
        .allowsHitTesting(false)
        .offset(y: -9)
    }
}
