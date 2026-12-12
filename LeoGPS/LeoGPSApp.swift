import SwiftUI

@main
struct LeoGPSApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .preferredColorScheme(.light)
                .onAppear {
                    model.start()
                }
        }
    }
}
