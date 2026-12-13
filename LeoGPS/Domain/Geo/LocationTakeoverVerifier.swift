enum LocationTakeoverVerifier {
    static func evaluate(distanceMeters: Double?, previous: SysSwitch, immediate: Bool) -> SysSwitch {
        guard let distanceMeters else { return .unknown }
        if distanceMeters < 25 { return .effective }
        if immediate { return previous.isGreen ? .effective : .checking }
        if distanceMeters > 60 { return .notEffective }
        return previous == .unknown ? .checking : previous
    }
}
