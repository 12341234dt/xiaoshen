import SwiftUI

@main
struct DeepMateApp: App {
    @StateObject private var store = ChatStore()

    var body: some Scene {
        WindowGroup {
            ChatView()
                .environmentObject(store)
                .environmentObject(AppSettings.shared)
        }
    }
}
