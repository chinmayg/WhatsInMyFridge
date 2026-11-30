import Foundation
import SwiftData

@MainActor
protocol PantryRepository {
    func fetchLists() async throws -> [PantryListRecord]
    func fetchItems(in listID: UUID, search: String) async throws -> [PantryItemRecord]
    func saveList(id: UUID?, name: String) async throws -> UUID
    func deleteList(id: UUID) async throws
    func reorderLists(_ orderedIDs: [UUID]) async throws
    func saveItem(
        id: UUID?,
        in listID: UUID,
        name: String,
        quantity: Int?,
        unit: String?
    ) async throws -> UUID
    func deleteItem(id: UUID) async throws
    func moveItem(id: UUID, to listID: UUID) async throws
    func reorderItems(in listID: UUID, orderedIDs: [UUID]) async throws
}

@MainActor
final class SwiftDataPantryRepository: PantryRepository {
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    func fetchLists() async throws -> [PantryListRecord] {
        let descriptor = FetchDescriptor<PantryList>(
            sortBy: [SortDescriptor(\.displayOrder), SortDescriptor(\.name)]
        )
        let lists = try context.fetch(descriptor)

        if !lists.contains(where: \.isKitchen) {
            let kitchen = PantryList(name: "Kitchen", displayOrder: 0, isKitchen: true)
            context.insert(kitchen)
            try context.save()
        }

        let refreshed = try context.fetch(descriptor)
        return refreshed.map {
            PantryListRecord(
                id: $0.id,
                name: $0.name,
                displayOrder: $0.displayOrder,
                isKitchen: $0.isKitchen,
                itemCount: $0.items.count
            )
        }
    }

    func fetchItems(in listID: UUID, search: String = "") async throws -> [PantryItemRecord] {
        let descriptor = FetchDescriptor<PantryItem>(
            sortBy: [SortDescriptor(\.displayOrder), SortDescriptor(\.name)]
        )
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return try context.fetch(descriptor)
            .filter { $0.list?.id == listID && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)) }
            .map {
                PantryItemRecord(
                    id: $0.id,
                    listID: listID,
                    name: $0.name,
                    quantity: $0.quantity,
                    unit: $0.unit,
                    displayOrder: $0.displayOrder
                )
            }
    }

    func saveList(id: UUID?, name: String) async throws -> UUID {
        let list: PantryList
        if let id {
            guard let found = try findList(id: id) else { throw PantryRepositoryError.listNotFound }
            list = found
        } else {
            let existingLists = try context.fetch(FetchDescriptor<PantryList>())
            let nextOrder = (existingLists.map(\.displayOrder).max() ?? 0) + 1
            list = PantryList(name: name, displayOrder: nextOrder)
            context.insert(list)
        }
        list.name = name
        try context.save()
        return list.id
    }

    func deleteList(id: UUID) async throws {
        guard let list = try findList(id: id), !list.isKitchen else {
            throw PantryRepositoryError.cannotDeleteKitchen
        }
        context.delete(list)
        try context.save()
    }

    func reorderLists(_ orderedIDs: [UUID]) async throws {
        for (index, id) in orderedIDs.enumerated() {
            if let list = try findList(id: id), !list.isKitchen {
                list.displayOrder = index + 1
            }
        }
        try context.save()
    }

    func saveItem(
        id: UUID?,
        in listID: UUID,
        name: String,
        quantity: Int?,
        unit: String?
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
        try context.save()
        return item.id
    }

    func deleteItem(id: UUID) async throws {
        guard let item = try findItem(id: id) else { throw PantryRepositoryError.itemNotFound }
        context.delete(item)
        try context.save()
    }

    func moveItem(id: UUID, to listID: UUID) async throws {
        guard let item = try findItem(id: id), let list = try findList(id: listID) else {
            throw PantryRepositoryError.itemNotFound
        }
        item.list = list
        item.displayOrder = list.items.count
        try context.save()
    }

    func reorderItems(in listID: UUID, orderedIDs: [UUID]) async throws {
        for (index, id) in orderedIDs.enumerated() {
            if let item = try findItem(id: id), item.list?.id == listID {
                item.displayOrder = index
            }
        }
        try context.save()
    }

    private func findList(id: UUID) throws -> PantryList? {
        var descriptor = FetchDescriptor<PantryList>(predicate: #Predicate { $0.id == id })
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
    case cannotDeleteKitchen

    var errorDescription: String? {
        switch self {
        case .listNotFound: "That list could not be found."
        case .itemNotFound: "That item could not be found."
        case .cannotDeleteKitchen: "The Kitchen inventory list can’t be deleted."
        }
    }
}
