import Foundation
import SwiftData

@Model
final class PantryList {
    var id: UUID
    var name: String
    var displayOrder: Int
    var isKitchen: Bool

    @Relationship(deleteRule: .cascade, inverse: \PantryItem.list)
    var items: [PantryItem] = []

    init(
        id: UUID = UUID(),
        name: String,
        displayOrder: Int = 0,
        isKitchen: Bool = false
    ) {
        self.id = id
        self.name = name
        self.displayOrder = displayOrder
        self.isKitchen = isKitchen
    }
}

@Model
final class PantryItem {
    var id: UUID
    var name: String
    var quantity: Int?
    var unit: String?
    var displayOrder: Int
    var list: PantryList?

    init(
        id: UUID = UUID(),
        name: String,
        quantity: Int? = nil,
        unit: String? = nil,
        displayOrder: Int = 0,
        list: PantryList? = nil
    ) {
        self.id = id
        self.name = name
        self.quantity = quantity
        self.unit = unit
        self.displayOrder = displayOrder
        self.list = list
    }
}

struct PantryListRecord: Identifiable, Equatable, Hashable, Sendable {
    let id: UUID
    var name: String
    var displayOrder: Int
    var isKitchen: Bool
    var itemCount: Int
}

struct PantryItemRecord: Identifiable, Equatable, Sendable {
    let id: UUID
    var listID: UUID
    var name: String
    var quantity: Int?
    var unit: String?
    var displayOrder: Int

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
