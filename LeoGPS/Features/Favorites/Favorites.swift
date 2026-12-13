import Foundation
import CoreLocation

/// 收藏的常用地点。坐标与地图、发送目标同一坐标系（GCJ-02），点一下即可跳过去。
struct FavoritePlace: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var lat: Double
    var lon: Double
}

extension AppModel {
    /// 收藏夹存本机 UserDefaults，不进 iCloud，也不随重签丢失。
    private static let favoritesKey = "leogps.favorites.v1"

    func loadFavorites() {
        guard let data = UserDefaults.standard.data(forKey: Self.favoritesKey),
              let list = try? JSONDecoder().decode([FavoritePlace].self, from: data) else { return }
        favorites = list
    }

    private func saveFavorites() {
        guard let data = try? JSONEncoder().encode(favorites) else { return }
        UserDefaults.standard.set(data, forKey: Self.favoritesKey)
    }

    /// 收藏「目前正在修改的定位」；还没选过点就用地图中心
    @discardableResult
    func addFavorite(name: String) -> Bool {
        guard let c = manualCoord ?? mapCenter else {
            append("还没有目标位置，先在地图上点一个点")
            return false
        }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "地点 \(favorites.count + 1)" : trimmed
        // 同一个点重复收藏只更新名字，不要堆两条
        if let idx = favorites.firstIndex(where: {
            abs($0.lat - c.latitude) < 1e-6 && abs($0.lon - c.longitude) < 1e-6
        }) {
            favorites[idx].name = finalName
            append("已更新收藏「\(finalName)」")
        } else {
            favorites.append(FavoritePlace(name: finalName, lat: c.latitude, lon: c.longitude))
            append("已收藏「\(finalName)」\(String(format: "%.6f, %.6f", c.latitude, c.longitude))")
        }
        saveFavorites()
        return true
    }

    func removeFavorite(_ p: FavoritePlace) {
        favorites.removeAll { $0.id == p.id }
        saveFavorites()
        append("已删除收藏「\(p.name)」")
    }

    /// 点收藏：地图飞过去 + 直接设为目标并发送
    func goToFavorite(_ p: FavoritePlace) {
        let c = CLLocationCoordinate2D(latitude: p.lat, longitude: p.lon)
        mapFocus = c
        mapFocusToken += 1
        mapCenter = c
        pickManual(c)
        append("收藏跳转「\(p.name)」")
    }
}
