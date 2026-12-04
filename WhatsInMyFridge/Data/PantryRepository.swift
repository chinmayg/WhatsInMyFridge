import Foundation
import SwiftData

@MainActor
protocol PantryRepository {
    func fetchLists() async throws -> [PantryListRecord]
    func fetchStores() async throws -> [GroceryStoreRecord]
    func fetchItems(in listID: UUID, search: String) async throws -> [PantryItemRecord]
    func findDuplicateItems(name: String, in listID: UUID, storeID: UUID?) async throws -> [PantryItemRecord]
    func saveStore(id: UUID?, name: String) async throws -> UUID
    func deleteStore(id: UUID) async throws
    func reorderStores(_ orderedIDs: [UUID]) async throws
    func saveItem(
        id: UUID?,
        in listID: UUID,
        name: String,
        quantity: Int?,
        unit: String?,
        storeID: UUID?,
        storageLocation: PantryLocation?
    ) async throws -> UUID
    func deleteItem(id: UUID) async throws
    func moveItems(ids: [UUID], to listID: UUID) async throws
    func assignItems(ids: [UUID], to storeID: UUID?) async throws
    func setStorageLocation(id: UUID, location: PantryLocation) async throws
    func movePurchasedItem(id: UUID, to kitchenListID: UUID) async throws
    func findInventoryDuplicates(name: String, in listID: UUID, location: PantryLocation, excluding itemID: UUID) async throws -> [PantryItemRecord]
    func mergeInventoryItems(ids: [UUID], in listID: UUID, location: PantryLocation) async throws
    func reorderItems(in listID: UUID, orderedIDs: [UUID]) async throws
    func resolveDuplicateReview(ids: [UUID], merge: Bool) async throws
    func mergeAddedItem(
        ids: [UUID],
        listID: UUID,
        name: String,
        quantity: Int?,
        unit: String?,
        storeID: UUID?
    ) async throws
}

@MainActor
final class SwiftDataPantryRepository: PantryRepository {
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    func fetchLists() async throws -> [PantryListRecord] {
        try consolidateGroceryListsIfNeeded()
        let descriptor = FetchDescriptor<PantryList>(
            sortBy: [SortDescriptor(\.displayOrder), SortDescriptor(\.name)]
        )
        return try context.fetch(descriptor)
            .filter { $0.isKitchen || $0.isUnifiedGrocery }
            .map {
                PantryListRecord(
                    id: $0.id,
                    name: $0.name,
                    displayOrder: $0.displayOrder,
                    isKitchen: $0.isKitchen,
                    isUnifiedGrocery: $0.isUnifiedGrocery,
                    itemCount: $0.items.count
                )
            }
    }

    func fetchStores() async throws -> [GroceryStoreRecord] {
        let descriptor = FetchDescriptor<GroceryStore>(sortBy: [SortDescriptor(\.displayOrder), SortDescriptor(\.name)])
        return try context.fetch(descriptor).map {
            GroceryStoreRecord(id: $0.id, name: $0.name, displayOrder: $0.displayOrder, itemCount: $0.items.count)
        }
    }

    func fetchItems(in listID: UUID, search: String = "") async throws -> [PantryItemRecord] {
        let descriptor = FetchDescriptor<PantryItem>(sortBy: [SortDescriptor(\.displayOrder), SortDescriptor(\.name)])
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return try context.fetch(descriptor)
            .filter { $0.list?.id == listID && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)) }
            .map(makeRecord)
    }

    func findDuplicateItems(name: String, in listID: UUID, storeID: UUID?) async throws -> [PantryItemRecord] {
        let normalizedName = Self.normalized(name)
        let descriptor = FetchDescriptor<PantryItem>()
        return try context.fetch(descriptor)
            .filter {
                $0.list?.id == listID &&
                $0.store?.id == storeID &&
                Self.normalized($0.name) == normalizedName
            }
            .map(makeRecord)
    }

    func saveStore(id: UUID?, name: String) async throws -> UUID {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { throw PantryInputError.emptyName }
        let descriptor = FetchDescriptor<GroceryStore>()
        let stores = try context.fetch(descriptor)
        guard !stores.contains(where: {
            $0.id != id && Self.normalized($0.name) == Self.normalized(cleanName)
        }) else { throw PantryRepositoryError.duplicateStoreName }

        let store: GroceryStore
        if let id {
            guard let found = try findStore(id: id) else { throw PantryRepositoryError.storeNotFound }
            store = found
        } else {
            store = GroceryStore(name: cleanName, displayOrder: (stores.map(\.displayOrder).max() ?? -1) + 1)
            context.insert(store)
        }
        store.name = cleanName
        try context.save()
        return store.id
    }

    func deleteStore(id: UUID) async throws {
        guard let store = try findStore(id: id) else { throw PantryRepositoryError.storeNotFound }
        for item in store.items { item.store = nil }
        context.delete(store)
        try context.save()
    }

    func reorderStores(_ orderedIDs: [UUID]) async throws {
        for (index, id) in orderedIDs.enumerated() {
            if let store = try findStore(id: id) { store.displayOrder = index }
        }
        try context.save()
    }

    func saveItem(
        id: UUID?,
        in listID: UUID,
        name: String,
        quantity: Int?,
        unit: String?,
        storeID: UUID?,
        storageLocation: PantryLocation?
    ) async throws -> UUID {
        guard let list = try findList(id: listID) else { throw PantryRepositoryError.listNotFound }
        let item: PantryItem
        if let id {
            guard let found = try findItem(id: id) else { throw PantryRepositoryError.itemNotFound }
            item = found
        } else {
            item = PantryItem(name: name, list: list)
            item.displayOrder = list.items.count
            context.insert(item)
        }
        item.name = name
        item.quantity = quantity
        item.unit = unit
        item.list = list
        item.store = try storeID.map { id in
            guard let store = try findStore(id: id) else { throw PantryRepositoryError.storeNotFound }
            return store
        }
        item.storageLocation = storageLocation?.rawValue
        item.isPurchased = false
        try context.save()
        return item.id
    }

    func deleteItem(id: UUID) async throws {
        guard let item = try findItem(id: id) else { throw PantryRepositoryError.itemNotFound }
        context.delete(item)
        try context.save()
    }

    func moveItems(ids: [UUID], to listID: UUID) async throws {
        guard let list = try findList(id: listID) else { throw PantryRepositoryError.listNotFound }
        var nextOrder = list.items.count
        for id in ids {
            guard let item = try findItem(id: id), item.list?.id != listID else { continue }
            item.list = list
            item.displayOrder = nextOrder
            item.store = nil
            item.isPurchased = false
            item.storageLocation = nil
            nextOrder += 1
        }
        try context.save()
    }

    func assignItems(ids: [UUID], to storeID: UUID?) async throws {
        let destination = try storeID.map { id in
            guard let store = try findStore(id: id) else { throw PantryRepositoryError.storeNotFound }
            return store
        }
        for id in ids {
            if let item = try findItem(id: id), item.list?.isUnifiedGrocery == true {
                item.store = destination
            }
        }
        try context.save()
    }

    func setStorageLocation(id: UUID, location: PantryLocation) async throws {
        guard let item = try findItem(id: id), item.list?.isKitchen == true else {
            throw PantryRepositoryError.itemNotFound
        }
        item.storageLocation = location.rawValue
        try context.save()
    }

    func movePurchasedItem(id: UUID, to kitchenListID: UUID) async throws {
        guard let kitchen = try findList(id: kitchenListID), kitchen.isKitchen,
              let item = try findItem(id: id), item.list?.isUnifiedGrocery == true else {
            throw PantryRepositoryError.itemNotFound
        }
        item.list = kitchen
        item.displayOrder = kitchen.items.count
        item.storageLocation = PantryLocation.needsPutAway.rawValue
        item.store = nil
        item.isPurchased = false
        try context.save()
    }

    func findInventoryDuplicates(
        name: String,
        in listID: UUID,
        location: PantryLocation,
        excluding itemID: UUID
    ) async throws -> [PantryItemRecord] {
        let normalizedName = Self.normalized(name)
        return try context.fetch(FetchDescriptor<PantryItem>())
            .filter {
                $0.id != itemID &&
                $0.list?.id == listID &&
                $0.storageLocation == location.rawValue &&
                Self.normalized($0.name) == normalizedName
            }
            .map(makeRecord)
    }

    func mergeInventoryItems(ids: [UUID], in listID: UUID, location: PantryLocation) async throws {
        let candidates = try ids.compactMap { try findItem(id: $0) }
        guard let survivor = candidates.first else { throw PantryRepositoryError.itemNotFound }
        guard let targetList = try findList(id: listID), targetList.isKitchen,
              areMergeCompatible(candidates),
              candidates.allSatisfy({ $0.list?.id == listID && Self.normalized($0.name) == Self.normalized(survivor.name) }) else {
            throw PantryRepositoryError.incompatibleDuplicateItems
        }
        let quantities = candidates.compactMap(\.quantity)
        survivor.quantity = quantities.isEmpty ? nil : quantities.reduce(0, +)
        survivor.storageLocation = location.rawValue
        survivor.store = nil
        survivor.isPurchased = false
        survivor.needsDuplicateReview = false
        for duplicate in candidates.dropFirst() { context.delete(duplicate) }
        try context.save()
    }

    func reorderItems(in listID: UUID, orderedIDs: [UUID]) async throws {
        for (index, id) in orderedIDs.enumerated() {
            if let item = try findItem(id: id), item.list?.id == listID { item.displayOrder = index }
        }
        try context.save()
    }

    func resolveDuplicateReview(ids: [UUID], merge: Bool) async throws {
        let candidates = try ids.compactMap { try findItem(id: $0) }
        if merge, let survivor = candidates.first {
            guard areMergeCompatible(candidates) else { throw PantryRepositoryError.incompatibleDuplicateItems }
            let quantities = candidates.compactMap(\.quantity)
            survivor.quantity = quantities.isEmpty ? nil : quantities.reduce(0, +)
            survivor.needsDuplicateReview = false
            for duplicate in candidates.dropFirst() { context.delete(duplicate) }
        } else {
            for item in candidates { item.needsDuplicateReview = false }
        }
        try context.save()
    }

    func mergeAddedItem(
        ids: [UUID],
        listID: UUID,
        name: String,
        quantity: Int?,
        unit: String?,
        storeID: UUID?
    ) async throws {
        guard (try findList(id: listID)) != nil else { throw PantryRepositoryError.listNotFound }
        let existing = try ids.compactMap { try findItem(id: $0) }
        guard !existing.isEmpty else { throw PantryRepositoryError.itemNotFound }
        let candidateUnits = existing.map { Self.normalized($0.unit ?? "") } + [Self.normalized(unit ?? "")]
        let candidateQuantities = existing.map(\.quantity) + [quantity]
        let quantitiesAreCompatible = candidateQuantities.allSatisfy { $0 != nil } || candidateQuantities.allSatisfy { $0 == nil }
        guard existing.allSatisfy({ $0.list?.id == listID && $0.store?.id == storeID && Self.normalized($0.name) == Self.normalized(name) }),
              Set(candidateUnits).count == 1,
              quantitiesAreCompatible else {
            throw PantryRepositoryError.incompatibleDuplicateItems
        }
        let survivor = existing[0]
        let allQuantities = existing.compactMap(\.quantity) + [quantity].compactMap { $0 }
        survivor.name = name
        survivor.quantity = allQuantities.isEmpty ? nil : allQuantities.reduce(0, +)
        survivor.unit = unit
        survivor.needsDuplicateReview = false
        for duplicate in existing.dropFirst() { context.delete(duplicate) }
        try context.save()
    }

    private func consolidateGroceryListsIfNeeded() throws {
        let descriptor = FetchDescriptor<PantryList>(sortBy: [SortDescriptor(\.displayOrder), SortDescriptor(\.name)])
        var lists = try context.fetch(descriptor)

        let kitchen: PantryList
        var createdKitchen = false
        if let existingKitchen = lists.first(where: \.isKitchen) {
            kitchen = existingKitchen
        } else {
            kitchen = PantryList(name: "Kitchen", displayOrder: 0, isKitchen: true)
            context.insert(kitchen)
            lists.append(kitchen)
            createdKitchen = true
        }

        let grocery: PantryList
        var createdGrocery = false
        if let existing = lists.first(where: \.isUnifiedGrocery) {
            grocery = existing
        } else {
            grocery = PantryList(name: "Groceries", displayOrder: 1, isUnifiedGrocery: true)
            context.insert(grocery)
            lists.append(grocery)
            createdGrocery = true
        }

        let oldLists = lists.filter { !$0.isKitchen && !$0.isUnifiedGrocery }
        let hasLegacyPurchasedItems = grocery.items.contains(where: \.isPurchased) || oldLists.contains { $0.items.contains(where: \.isPurchased) }
        let kitchenNeedsLocations = kitchen.items.contains { $0.storageLocation == nil }
        guard createdKitchen || createdGrocery || !oldLists.isEmpty || hasLegacyPurchasedItems || kitchenNeedsLocations else { return }
        var stores = try context.fetch(FetchDescriptor<GroceryStore>())
        for (index, oldList) in oldLists.enumerated() {
            let storeName = oldList.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let store: GroceryStore
            if let existing = stores.first(where: { Self.normalized($0.name) == Self.normalized(storeName) }) {
                store = existing
            } else {
                store = createStore(name: storeName.isEmpty ? "Unsorted" : storeName, order: stores.count + index)
                stores.append(store)
            }
            for item in Array(oldList.items) {
                if item.isPurchased {
                    item.list = kitchen
                    item.store = nil
                    item.storageLocation = PantryLocation.needsPutAway.rawValue
                    item.displayOrder = kitchen.items.count
                    item.isPurchased = false
                    item.needsDuplicateReview = false
                } else {
                    item.list = grocery
                    item.store = store
                    item.storageLocation = nil
                    item.displayOrder = grocery.items.count
                }
            }
            context.delete(oldList)
        }
        for item in Array(grocery.items) where item.isPurchased {
            item.list = kitchen
            item.store = nil
            item.storageLocation = PantryLocation.needsPutAway.rawValue
            item.displayOrder = kitchen.items.count
            item.isPurchased = false
            item.needsDuplicateReview = false
        }
        for item in Array(kitchen.items) where item.storageLocation == nil {
            item.storageLocation = PantryLocation.pantry.rawValue
        }
        let migratedGroups = Dictionary(grouping: grocery.items) {
            "\($0.store?.id.uuidString ?? "unassigned")|\(Self.normalized($0.name))"
        }
        for items in migratedGroups.values {
            let needsReview = items.count > 1
            for item in items { item.needsDuplicateReview = needsReview }
        }
        grocery.name = "Groceries"
        grocery.isUnifiedGrocery = true
        try context.save()
    }

    private func createStore(name: String, order: Int) -> GroceryStore {
        let store = GroceryStore(name: name, displayOrder: order)
        context.insert(store)
        return store
    }

    private func makeRecord(_ item: PantryItem) -> PantryItemRecord {
        PantryItemRecord(
            id: item.id,
            listID: item.list?.id ?? item.id,
            name: item.name,
            quantity: item.quantity,
            unit: item.unit,
            displayOrder: item.displayOrder,
            storeID: item.store?.id,
            storeName: item.store?.name,
            needsDuplicateReview: item.needsDuplicateReview,
            storageLocation: item.storageLocation.flatMap(PantryLocation.init(rawValue:))
        )
    }

    private func areMergeCompatible(_ items: [PantryItem]) -> Bool {
        guard let first = items.first else { return false }
        let sameUnits = items.allSatisfy { Self.normalized($0.unit ?? "") == Self.normalized(first.unit ?? "") }
        let allQuantitiesPresent = items.allSatisfy { $0.quantity != nil }
        let allQuantitiesAbsent = items.allSatisfy { $0.quantity == nil }
        return sameUnits && (allQuantitiesPresent || allQuantitiesAbsent)
    }

    private static func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func findList(id: UUID) throws -> PantryList? {
        var descriptor = FetchDescriptor<PantryList>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func findStore(id: UUID) throws -> GroceryStore? {
        var descriptor = FetchDescriptor<GroceryStore>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func findItem(id: UUID) throws -> PantryItem? {
        var descriptor = FetchDescriptor<PantryItem>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }
}

enum PantryRepositoryError: LocalizedError {
    case listNotFound
    case itemNotFound
    case storeNotFound
    case duplicateStoreName
    case incompatibleDuplicateItems

    var errorDescription: String? {
        switch self {
        case .listNotFound: "That list could not be found."
        case .itemNotFound: "That item could not be found."
        case .storeNotFound: "That store could not be found."
        case .duplicateStoreName: "A store with that name already exists."
        case .incompatibleDuplicateItems: "These items have different units or quantities and can’t be combined safely."
        }
    }
}
