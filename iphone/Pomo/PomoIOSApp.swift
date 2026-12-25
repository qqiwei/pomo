import SwiftUI

@main
struct PomoIOSApp: App {
    @StateObject private var viewModel = PomoViewModel()

    var body: some Scene {
        WindowGroup {
            PomoRootView(vm: viewModel)
        }
    }
}
