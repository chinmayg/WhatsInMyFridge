import Foundation
import Observation

struct DuplicateReviewGroup: Identifiable, Sendable {
    let id: String
    let storeName: String
    let items: [PantryItemRecord]
    let canMerge: Bool
    let proposedQuantity: Int?

    var itemName: String { items.first?.name ?? "Item" }
    var unit: String? { items.first?.unit }
}

@MainActor
@Observable
final class PantryStore {
    private let repository: any PantryRepository

    private(set) var lists: [PantryListRecord] = []
    private(set) var stores: [GroceryStoreRecord] = []
    private(set) var itemsByListID: [UUID: [PantryItemRecord]] = [:]
    private(set) var isLoading = false
    var errorMessage: String?

    init(repository: any PantryRepository) {
        self.repository = repository
    }

    var kitchen: PantryListRecord? { lists.first(where: \.isKitchen) }
    var groceryList: PantryListRecord? { lists.first(where: \.isUnifiedGrocery) }

    func items(in listID: UUID) -> [PantryItemRecord] { itemsByListID[listID] ?? [] }

    var groceryItems: [PantryItemRecord] {
        guard let groceryList else { return [] }
        return items(in: groceryList.id)
    }

    var duplicateReviewGroups: [DuplicateReviewGroup] {
        let pending = groceryItems.filter(\.needsDuplicateReview)
        let grouped = Dictionary(grouping: pending) {
            "\($0.storeID?.uuidString ?? "unassigned")|\($0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
        }
        return grouped.values
            .filter { $0.count > 1 }
            .map { records in
                let sorted = records.sorted { $0.displayOrder < $1.displayOrder }
                let sameUnit = Set(sorted.map { ($0.unit ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }).count == 1
                let allQuantitiesPresent = sorted.allSatisfy { $0.quantity != nil }
                let allQuantitiesAbsent = sorted.allSatisfy { $0.quantity == nil }
                let canMerge = sameUnit && (allQuantitiesPresent || allQuantitiesAbsent)
                let quantity = canMerge && allQuantitiesPresent ? sorted.compactMap(\.quantity).reduce(0, +) : nil
                let groupID = "\(sorted.first?.storeID?.uuidString ?? "unassigned")|\(sorted.first?.name.lowercased() ?? "")"
                return DuplicateReviewGroup(
                    id: groupID,
                    storeName: sorted.first?.storeName ?? "Unassigned",
                    items: sorted,
                    canMerge: canMerge,
                    proposedQuantity: quantity
                )
            }
            .sorted { $0.itemName.localizedCaseInsensitiveCompare($1.itemName) == .orderedAscending }
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            lists = try await repository.fetchLists()
            stores = try await repository.fetchStores()
            for list in lists {
                itemsByListID[list.id] = try await repository.fetchItems(in: list.id, search: "")
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadItems(in listID: UUID, search: String = "") async {
        do { itemsByListID[listID] = try await repository.fetchItems(in: listID, search: search) }
        catch { errorMessage = error.localizedDescription }
    }

    func saveStore(id: UUID?, name: String) async throws {
        _ = try await repository.saveStore(id: id, name: name)
        await refreshListsAndItems()
    }

    func deleteStore(id: UUID) async {
        do {
            try await repository.deleteStore(id: id)
            await load()
        } catch { errorMessage = error.localizedDescription }
    }

    func reorderStores(_ stores: [GroceryStoreRecord]) async {
        do {
            try await repository.reorderStores(stores.map(\.id))
            self.stores = try await repository.fetchStores()
        } catch { errorMessage = error.localizedDescription }
    }

    func findDuplicateItems(name: String, listID: UUID, storeID: UUID?) async throws -> [PantryItemRecord] {
        try await repository.findDuplicateItems(name: name, in: listID, storeID: storeID)
    }

    func saveItem(
        id: UUID?,
        listID: UUID,
        name: String,
        quantity: Int?,
        unit: String?,
        storeID: UUID? = nil,
        storageLocation: PantryLocation? = nil
    ) async throws {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { throw PantryInputError.emptyName }
        if let quantity, quantity <= 0 { throw PantryInputError.invalidQuantity }
        let cleanUnit = unit?.trimmingCharacters(in: .whitespacesAndNewlines)
        _ = try await repository.saveItem(
            id: id,
            in: listID,
            name: cleanName,
            quantity: quantity,
            unit: cleanUnit?.isEmpty == false ? cleanUnit : nil,
            storeID: storeID,
            storageLocation: storageLocation
        )
        await refreshListsAndItems()
    }

    func deleteItem(id: UUID) async {
        do { try await repository.deleteItem(id: id); await refreshListsAndItems() }
        catch { errorMessage = error.localizedDescription }
    }

    func moveItems(ids: [UUID], to listID: UUID) async {
        guard !ids.isEmpty else { return }
        do { try await repository.moveItems(ids: ids, to: listID); await refreshListsAndItems() }
        catch { errorMessage = error.localizedDescription }
    }

    func assignItems(ids: [UUID], to storeID: UUID?) async {
        guard !ids.isEmpty else { return }
        do { try await repository.assignItems(ids: ids, to: storeID); await refreshListsAndItems() }
        catch { errorMessage = error.localizedDescription }
    }

    func setStorageLocation(id: UUID, location: PantryLocation) async {
        do {
            try await repository.setStorageLocation(id: id, location: location)
            await refreshListsAndItems()
        } catch { errorMessage = error.localizedDescription }
    }

    func movePurchasedItem(id: UUID, to kitchenListID: UUID) async -> Bool {
        do {
            try await repository.movePurchasedItem(id: id, to: kitchenListID)
            await refreshListsAndItems()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func undoPurchasedMove(_ item: PantryItemRecord, to groceryListID: UUID) async {
        do {
            _ = try await repository.saveItem(
                id: item.id,
                in: groceryListID,
                name: item.name,
                quantity: item.quantity,
                unit: item.unit,
                storeID: item.storeID,
                storageLocation: nil
            )
            await refreshListsAndItems()
        } catch { errorMessage = error.localizedDescription }
    }

    func findInventoryDuplicates(name: String, listID: UUID, location: PantryLocation, excluding itemID: UUID) async throws -> [PantryItemRecord] {
        try await repository.findInventoryDuplicates(name: name, in: listID, location: location, excluding: itemID)
    }

    func mergeInventoryItems(ids: [UUID], listID: UUID, location: PantryLocation) async {
        do {
            try await repository.mergeInventoryItems(ids: ids, in: listID, location: location)
            await refreshListsAndItems()
        } catch { errorMessage = error.localizedDescription }
    }

    func resolveDuplicateReview(_ group: DuplicateReviewGroup, merge: Bool) async {
        do {
            try await repository.resolveDuplicateReview(ids: group.items.map(\.id), merge: merge)
            await refreshListsAndItems()
        } catch { errorMessage = error.localizedDescription }
    }

    func mergeAddedItem(
        ids: [UUID],
        listID: UUID,
        name: String,
        quantity: Int?,
        unit: String?,
        storeID: UUID?
    ) async throws {
        try await repository.mergeAddedItem(
            ids: ids,
            listID: listID,
            name: name,
            quantity: quantity,
            unit: unit,
            storeID: storeID
        )
        await refreshListsAndItems()
    }

    func reorderItems(in listID: UUID, _ orderedItems: [PantryItemRecord]) async {
        do {
            try await repository.reorderItems(in: listID, orderedIDs: orderedItems.map(\.id))
            await loadItems(in: listID)
        } catch { errorMessage = error.localizedDescription }
    }

    private func refreshListsAndItems() async {
        do {
            lists = try await repository.fetchLists()
            stores = try await repository.fetchStores()
            for list in lists {
                itemsByListID[list.id] = try await repository.fetchItems(in: list.id, search: "")
            }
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
