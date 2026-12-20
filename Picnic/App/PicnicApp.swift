import SwiftData
import SwiftUI

@main
struct PicnicApp: App {
    @State private var appState = AppState()
    @State private var photoLibrary = PhotoLibraryService()
    private let modelContainer = PicnicStore.makeContainer()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appState)
                .environment(photoLibrary)
        }
        .modelContainer(modelContainer)
    }
}
