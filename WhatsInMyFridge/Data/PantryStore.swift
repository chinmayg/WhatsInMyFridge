import Foundation
import Observation

@MainActor
@Observable
final class PantryStore {
    private let repository: any PantryRepository

    private(set) var lists: [PantryListRecord] = []
    private(set) var items: [PantryItemRecord] = []
    private(set) var selectedListID: UUID?
    private(set) var isLoading = false
    var errorMessage: String?

    init(repository: any PantryRepository) {
        self.repository = repository
    }

    var kitchen: PantryListRecord? { lists.first(where: \.isKitchen) }
    var groceryLists: [PantryListRecord] { lists.filter { !$0.isKitchen } }
    var selectedList: PantryListRecord? { lists.first { $0.id == selectedListID } }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            lists = try await repository.fetchLists()
            if selectedListID == nil || !lists.contains(where: { $0.id == selectedListID }) {
                selectedListID = kitchen?.id ?? lists.first?.id
            }
            await loadItems()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func selectList(_ id: UUID) async {
        selectedListID = id
        await loadItems()
    }

    func loadItems(search: String = "") async {
        guard let selectedListID else { items = []; return }
        do {
            items = try await repository.fetchItems(in: selectedListID, search: search)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func saveList(id: UUID?, name: String) async throws {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { throw PantryInputError.emptyName }
        _ = try await repository.saveList(id: id, name: cleanName)
        lists = try await repository.fetchLists()
    }

    func deleteList(id: UUID) async throws {
        try await repository.deleteList(id: id)
        if selectedListID == id { selectedListID = kitchen?.id }
        lists = try await repository.fetchLists()
        await loadItems()
    }

    func reorderLists(_ lists: [PantryListRecord]) async {
        do {
            try await repository.reorderLists(lists.map(\.id))
            self.lists = try await repository.fetchLists()
        } catch { errorMessage = error.localizedDescription }
    }

    func saveItem(id: UUID?, listID: UUID, name: String, quantity: Int?, unit: String?) async throws {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { throw PantryInputError.emptyName }
        if let quantity, quantity <= 0 { throw PantryInputError.invalidQuantity }
        let cleanUnit = unit?.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try await repository.saveItem(
            id: id,
            in: listID,
            name: cleanName,
            quantity: quantity,
            unit: cleanUnit?.isEmpty == false ? cleanUnit : nil
        )
        await load()
    }

    func deleteItem(id: UUID) async {
        do { try await repository.deleteItem(id: id); await load() }
        catch { errorMessage = error.localizedDescription }
    }

    func moveItem(id: UUID, to listID: UUID) async {
        do { try await repository.moveItem(id: id, to: listID); await load() }
        catch { errorMessage = error.localizedDescription }
    }

    func reorderItems(_ items: [PantryItemRecord]) async {
        guard let selectedListID else { return }
        do {
            try await repository.reorderItems(in: selectedListID, orderedIDs: items.map(\.id))
            await loadItems()
        } catch { errorMessage = error.localizedDescription }
    }
}

enum PantryInputError: LocalizedError {
    case emptyName
    case invalidQuantity

    var errorDescription: String? {
        switch self {
        case .emptyName: "Enter a name to continue."
        case .invalidQuantity: "Quantity must be a positive whole number."
        }
    }
}
