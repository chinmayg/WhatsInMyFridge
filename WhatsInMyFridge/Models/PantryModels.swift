import Foundation
import SwiftData

enum PantryLocation: String, CaseIterable, Identifiable, Sendable {
    case needsPutAway
    case pantry
    case fridge
    case freezer
    case other

    var id: String { rawValue }

    var title: String {
        switch self {
        case .needsPutAway: "Needs put away"
        case .pantry: "Pantry"
        case .fridge: "Fridge"
        case .freezer: "Freezer"
        case .other: "Other"
        }
    }
}

@Model
final class PantryList {
    var id: UUID
    var name: String
    var displayOrder: Int
    var isKitchen: Bool
    var isUnifiedGrocery: Bool = false

    @Relationship(deleteRule: .cascade, inverse: \PantryItem.list)
    var items: [PantryItem] = []

    init(
        id: UUID = UUID(),
        name: String,
        displayOrder: Int = 0,
        isKitchen: Bool = false,
        isUnifiedGrocery: Bool = false
    ) {
        self.id = id
        self.name = name
        self.displayOrder = displayOrder
        self.isKitchen = isKitchen
        self.isUnifiedGrocery = isUnifiedGrocery
    }
}

@Model
final class GroceryStore {
    var id: UUID
    var name: String
    var displayOrder: Int

    @Relationship(deleteRule: .nullify, inverse: \PantryItem.store)
    var items: [PantryItem] = []

    init(id: UUID = UUID(), name: String, displayOrder: Int = 0) {
        self.id = id
        self.name = name
        self.displayOrder = displayOrder
    }
}

@Model
final class PantryItem {
    var id: UUID
    var name: String
    var quantity: Int?
    var unit: String?
    var displayOrder: Int
    var isPurchased: Bool = false
    var needsDuplicateReview: Bool = false
    var storageLocation: String?
    var list: PantryList?
    var store: GroceryStore?

    init(
        id: UUID = UUID(),
        name: String,
        quantity: Int? = nil,
        unit: String? = nil,
        displayOrder: Int = 0,
        isPurchased: Bool = false,
        needsDuplicateReview: Bool = false,
        storageLocation: String? = nil,
        list: PantryList? = nil,
        store: GroceryStore? = nil
    ) {
        self.id = id
        self.name = name
        self.quantity = quantity
        self.unit = unit
        self.displayOrder = displayOrder
        self.isPurchased = isPurchased
        self.needsDuplicateReview = needsDuplicateReview
        self.storageLocation = storageLocation
        self.list = list
        self.store = store
    }
}

struct PantryListRecord: Identifiable, Equatable, Hashable, Sendable {
    let id: UUID
    var name: String
    var displayOrder: Int
    var isKitchen: Bool
    var isUnifiedGrocery: Bool
    var itemCount: Int
}

struct GroceryStoreRecord: Identifiable, Equatable, Hashable, Sendable {
    let id: UUID
    var name: String
    var displayOrder: Int
    var itemCount: Int
}

struct PantryItemRecord: Identifiable, Equatable, Sendable {
    let id: UUID
    var listID: UUID
    var name: String
    var quantity: Int?
    var unit: String?
    var displayOrder: Int
    var storeID: UUID?
    var storeName: String?
    var needsDuplicateReview: Bool
    var storageLocation: PantryLocation?

    var displayName: String {
        let amount = quantity.map(String.init)
        let parts = [amount, unit?.isEmpty == false ? unit : nil, name]
        return parts.compactMap { $0 }.joined(separator: " ")
    }
}

enum DefaultSwipeAction: String, CaseIterable, Identifiable {
    case move
    case delete
    case none

    var id: String { rawValue }

    var title: String {
        switch self {
        case .move: "Move"
        case .delete: "Delete"
        case .none: "No default"
        }
    }
}
