import SwiftData
import SwiftUI

@main
struct WhatsInMyFridgeApp: App {
    private let modelContainer: ModelContainer?
    private let startupError: String?
    @State private var store: PantryStore?

    init() {
        do {
            let container = try ModelContainer(for: PantryList.self, GroceryStore.self, PantryItem.self)
            modelContainer = container
            startupError = nil
            _store = State(initialValue: PantryStore(
                repository: SwiftDataPantryRepository(context: container.mainContext)
            ))
        } catch {
            modelContainer = nil
            startupError = error.localizedDescription
            _store = State(initialValue: nil)
        }
    }

    var body: some Scene {
        WindowGroup {
            if let modelContainer, let store {
                PantryRootView()
                    .environment(store)
                    .modelContainer(modelContainer)
            } else {
                ContentUnavailableView(
                    "Local storage is unavailable",
                    systemImage: "externaldrive.badge.exclamationmark",
                    description: Text(startupError ?? "Restart the app and try again.")
                )
            }
        }
    }
}
