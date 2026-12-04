import SwiftUI
import UIKit

private enum PantryTab: Hashable {
    case kitchen
    case groceries
}

private enum StoreFilter: Hashable {
    case all
    case unassigned
    case store(UUID)
}

private struct PendingGroceryAdd: Identifiable {
    let id = UUID()
    let name: String
    let quantity: Int?
    let unit: String?
    let storeID: UUID?
    let matches: [PantryItemRecord]

    var canMerge: Bool {
        let units = Set((matches.map { $0.unit ?? "" } + [unit ?? ""])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        let quantities = matches.map(\.quantity) + [quantity]
        return units.count == 1 && (quantities.allSatisfy { $0 != nil } || quantities.allSatisfy { $0 == nil })
    }

    var resultingQuantity: Int? {
        guard canMerge else { return nil }
        let quantities = matches.compactMap(\.quantity) + [quantity].compactMap { $0 }
        return quantities.isEmpty ? nil : quantities.reduce(0, +)
    }

    var resultingDisplay: String {
        guard let resultingQuantity else { return "No quantity" }
        return "\(resultingQuantity)\(unit.map { " \($0)" } ?? "")"
    }
}

private struct PendingInventoryMove: Identifiable {
    let id = UUID()
    let item: PantryItemRecord
    let location: PantryLocation
    let matches: [PantryItemRecord]

    var canMerge: Bool {
        let units = Set((matches.map { $0.unit ?? "" } + [item.unit ?? ""])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
        let quantities = matches.map(\.quantity) + [item.quantity]
        return units.count == 1 && (quantities.allSatisfy { $0 != nil } || quantities.allSatisfy { $0 == nil })
    }

    var resultingDisplay: String {
        guard canMerge else { return "No quantity" }
        let quantities = matches.compactMap(\.quantity) + [item.quantity].compactMap { $0 }
        guard !quantities.isEmpty else { return "No quantity" }
        return "\(quantities.reduce(0, +))\(item.unit.map { " \($0)" } ?? "")"
    }
}

struct PantryRootView: View {
    @Environment(PantryStore.self) private var store
    @State private var selectedTab: PantryTab = .kitchen

    var body: some View {
        TabView(selection: $selectedTab) {
            KitchenView()
                .tabItem { Label("Kitchen", systemImage: "refrigerator") }
                .tag(PantryTab.kitchen)

            GroceryListsView()
                .tabItem { Label("Groceries", systemImage: "basket") }
                .tag(PantryTab.groceries)
        }
        .tint(.green)
        .task { await store.load() }
    }
}

private struct KitchenView: View {
    @Environment(PantryStore.self) private var store
    @State private var searchText = ""
    @State private var isSearchPresented = false
    @State private var isAddingItem = false
    @State private var isSelectingItems = false
    @State private var selectedItemIDs: Set<UUID> = []
    @State private var editingItem: PantryItemRecord?
    @State private var itemToMove: PantryItemRecord?
    @State private var pendingInventoryMove: PendingInventoryMove?
    @AppStorage("kitchenDefaultAction") private var defaultAction = DefaultSwipeAction.move.rawValue

    private var kitchen: PantryListRecord? { store.kitchen }

    var body: some View {
        NavigationStack {
            Group {
                if let kitchen {
                    itemList(for: kitchen)
                } else {
                    ProgressView("Preparing your kitchen…")
                }
            }
            .navigationTitle("Kitchen")
            .toolbar {
                if !isSelectingItems { ToolbarItem(placement: .topBarTrailing) { EditButton() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isSelectingItems ? "Done" : "Select") {
                        isSelectingItems.toggle()
                        if !isSelectingItems { selectedItemIDs.removeAll() }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    SearchToggleButton(isPresented: $isSearchPresented)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { isAddingItem = true } label: { Label("Add item", systemImage: "plus") }
                }
                if isSelectingItems {
                    ToolbarItemGroup(placement: .bottomBar) {
                        Text("\(selectedItemIDs.count) selected").foregroundStyle(.secondary)
                        Spacer()
                        Menu {
                            if let groceryList = store.groceryList {
                                Button("Groceries") { moveSelectedItems(to: groceryList.id) }
                            }
                        } label: {
                            Label("Move to Groceries", systemImage: "basket")
                        }
                        .disabled(selectedItemIDs.isEmpty || store.groceryList == nil)
                    }
                }
            }
            .sheet(isPresented: $isAddingItem) {
                if let kitchen {
                    ItemEditorSheet(list: kitchen, item: nil, stores: [], showsStorePicker: false) { name, quantity, unit, _ in
                        try await store.saveItem(id: nil, listID: kitchen.id, name: name, quantity: quantity, unit: unit, storageLocation: .pantry)
                        return nil
                    } onMergeDuplicate: { _ in
                    } onAddSeparately: { _ in
                    }
                }
            }
            .sheet(item: $editingItem) { item in
                if let kitchen {
                    ItemEditorSheet(list: kitchen, item: item, stores: [], showsStorePicker: false) { name, quantity, unit, _ in
                        try await store.saveItem(id: item.id, listID: kitchen.id, name: name, quantity: quantity, unit: unit, storageLocation: item.storageLocation ?? .pantry)
                        return nil
                    } onMergeDuplicate: { _ in
                    } onAddSeparately: { _ in
                    }
                }
            }
            .confirmationDialog(
                "Move \(itemToMove?.name ?? "item") to Groceries?",
                isPresented: Binding(get: { itemToMove != nil }, set: { if !$0 { itemToMove = nil } }),
                titleVisibility: .visible
            ) {
                if let groceryList = store.groceryList {
                    Button("Move to Groceries") {
                        guard let itemToMove else { return }
                        Task { await store.moveItems(ids: [itemToMove.id], to: groceryList.id) }
                        self.itemToMove = nil
                    }
                }
                Button("Cancel", role: .cancel) { itemToMove = nil }
            }
            .confirmationDialog(
                inventoryMoveTitle,
                isPresented: Binding(get: { pendingInventoryMove != nil }, set: { if !$0 { pendingInventoryMove = nil } }),
                titleVisibility: .visible
            ) {
                if let pendingInventoryMove {
                    if pendingInventoryMove.canMerge {
                        Button("Merge — \(pendingInventoryMove.resultingDisplay)") {
                            Task {
                                await store.mergeInventoryItems(
                                    ids: [pendingInventoryMove.item.id] + pendingInventoryMove.matches.map(\.id),
                                    listID: pendingInventoryMove.item.listID,
                                    location: pendingInventoryMove.location
                                )
                                self.pendingInventoryMove = nil
                            }
                        }
                    }
                    Button("Keep separate") {
                        Task { await store.setStorageLocation(id: pendingInventoryMove.item.id, location: pendingInventoryMove.location) }
                        self.pendingInventoryMove = nil
                    }
                    Button("Cancel", role: .cancel) { self.pendingInventoryMove = nil }
                }
            } message: {
                Text(inventoryMoveMessage)
            }
            .storeErrorAlert(store: store)
            .task { await store.load() }
        }
    }

    private func itemList(for list: PantryListRecord) -> some View {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let allItems = store.items(in: list.id)
        let visibleItems = query.isEmpty ? allItems : allItems.filter { $0.name.localizedCaseInsensitiveContains(query) }

        return List {
            if isSearchPresented { SearchFieldRow(text: $searchText, prompt: "Search kitchen") }
            Section {
                QuickAddRow { name in
                    Task {
                        do { try await store.saveItem(id: nil, listID: list.id, name: name, quantity: nil, unit: nil, storageLocation: .pantry) }
                        catch { store.errorMessage = error.localizedDescription }
                    }
                }
            } header: { Text("Quick add") }

            if visibleItems.isEmpty {
                ContentUnavailableView {
                    Label(query.isEmpty ? "Your kitchen is empty" : "No matching items", systemImage: "refrigerator")
                } description: {
                    Text(query.isEmpty ? "Add what you have on hand to keep track of it." : "Try a different search.")
                } actions: {
                    if query.isEmpty { Button("Add details") { isAddingItem = true } }
                }
            } else {
                ForEach(PantryLocation.allCases) { location in
                    let itemsAtLocation = visibleItems.filter { ($0.storageLocation ?? .pantry) == location }
                    if !itemsAtLocation.isEmpty {
                    Section(location.title) {
                    ForEach(itemsAtLocation) { item in
                        if isSelectingItems {
                            SelectionItemRow(item: item, isSelected: selectedItemIDs.contains(item.id)) {
                                toggleSelection(item.id)
                            }
                        } else {
                            HStack(spacing: 8) {
                            Button { editingItem = item } label: { ItemRow(item: item) }
                                .buttonStyle(.plain)
                                .accessibilityHint("Edit item")
                            Spacer(minLength: 0)
                            Menu {
                                ForEach(PantryLocation.allCases.filter { $0 != location }) { destination in
                                    Button(destination.title) { Task { await requestLocationChange(item, to: destination) } }
                                }
                            } label: {
                                Image(systemName: "location")
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                            }
                            .accessibilityLabel("Move \(item.name) to another kitchen section")
                            }
                                .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                    Button { editingItem = item } label: { Label("Edit", systemImage: "pencil") }.tint(.blue)
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) { trailingActions(for: item) }
                        }
                    }
                    .onMove { source, destination in
                        guard query.isEmpty else { return }
                        var reordered = itemsAtLocation
                        reordered.move(fromOffsets: source, toOffset: destination)
                        Task { await store.reorderItems(in: list.id, reordered) }
                    }
                }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private var inventoryMoveTitle: String {
        guard let pendingInventoryMove else { return "Similar item found" }
        return "\(pendingInventoryMove.item.name) is already in \(pendingInventoryMove.location.title)"
    }

    private var inventoryMoveMessage: String {
        guard let pendingInventoryMove else { return "Choose whether to merge or keep both items." }
        let current = pendingInventoryMove.matches.map(\.displayName).joined(separator: ", ")
        if pendingInventoryMove.canMerge {
            return "Current: \(current). Merging will make the quantity \(pendingInventoryMove.resultingDisplay)."
        }
        return "Current: \(current). Units or quantities don’t match, so these items should stay separate."
    }

    private func requestLocationChange(_ item: PantryItemRecord, to location: PantryLocation) async {
        guard let kitchen else { return }
        do {
            let matches = try await store.findInventoryDuplicates(name: item.name, listID: kitchen.id, location: location, excluding: item.id)
            if matches.isEmpty {
                await store.setStorageLocation(id: item.id, location: location)
            } else {
                pendingInventoryMove = PendingInventoryMove(item: item, location: location, matches: matches)
            }
        } catch { store.errorMessage = error.localizedDescription }
    }

    @ViewBuilder
    private func trailingActions(for item: PantryItemRecord) -> some View {
        let action = DefaultSwipeAction(rawValue: defaultAction) ?? .move
        if action == .delete {
            deleteButton(item)
            moveButton(item)
        } else {
            moveButton(item)
            deleteButton(item)
        }
    }

    private func moveButton(_ item: PantryItemRecord) -> some View {
        Button { itemToMove = item } label: { Label("Move", systemImage: "basket") }.tint(.orange)
    }

    private func deleteButton(_ item: PantryItemRecord) -> some View {
        Button(role: .destructive) { Task { await store.deleteItem(id: item.id) } } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    private func toggleSelection(_ id: UUID) {
        if selectedItemIDs.contains(id) { selectedItemIDs.remove(id) }
        else { selectedItemIDs.insert(id) }
    }

    private func moveSelectedItems(to listID: UUID) {
        let ids = Array(selectedItemIDs)
        Task {
            await store.moveItems(ids: ids, to: listID)
            selectedItemIDs.removeAll()
            isSelectingItems = false
        }
    }
}

private struct GroceryListsView: View {
    @Environment(PantryStore.self) private var store
    @State private var searchText = ""
    @State private var isSearchPresented = false
    @State private var isSelectingItems = false
    @State private var selectedItemIDs: Set<UUID> = []
    @State private var selectedFilter: StoreFilter = .all
    @State private var isAddingItem = false
    @State private var editingItem: PantryItemRecord?
    @State private var pendingAdd: PendingGroceryAdd?
    @State private var isManagingStores = false
    @State private var isReviewingDuplicates = false
    @State private var movedItemForUndo: PantryItemRecord?
    @State private var undoToken = UUID()
    @AppStorage("groceryDefaultAction") private var defaultAction = DefaultSwipeAction.move.rawValue

    private var groceryList: PantryListRecord? { store.groceryList }

    var body: some View {
        NavigationStack {
            Group {
                if let groceryList {
                    groceryContent(for: groceryList)
                } else {
                    ProgressView("Preparing your grocery list…")
                }
            }
            .navigationTitle("Groceries")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { OpenSettingsButton() }
                if !isSelectingItems { ToolbarItem(placement: .topBarTrailing) { EditButton() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isSelectingItems ? "Done" : "Select") {
                        isSelectingItems.toggle()
                        if !isSelectingItems { selectedItemIDs.removeAll() }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    SearchToggleButton(isPresented: $isSearchPresented)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { isManagingStores = true } label: { Image(systemName: "storefront") }
                        .accessibilityLabel("Manage stores")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { isAddingItem = true } label: { Label("Add item", systemImage: "plus") }
                }
                if isSelectingItems {
                    ToolbarItemGroup(placement: .bottomBar) {
                        Text("\(selectedItemIDs.count) selected").foregroundStyle(.secondary)
                        Spacer()
                        Menu {
                            Button("Unassigned") { assignSelected(to: nil) }
                            ForEach(store.stores) { destination in
                                Button(destination.name) { assignSelected(to: destination.id) }
                            }
                        } label: {
                            Label("Store", systemImage: "tag")
                        }
                        .disabled(selectedItemIDs.isEmpty)
                    }
                }
            }
            .sheet(isPresented: $isAddingItem) {
                if let groceryList {
                    ItemEditorSheet(
                        list: groceryList,
                        item: nil,
                        stores: store.stores,
                        showsStorePicker: true,
                        defaultStoreID: storeIDForQuickAdd
                    ) { name, quantity, unit, storeID in
                        try await prepareGroceryAdd(name: name, quantity: quantity, unit: unit, storeID: storeID, listID: groceryList.id)
                    } onMergeDuplicate: { pending in
                        try await store.mergeAddedItem(ids: pending.matches.map(\.id), listID: groceryList.id, name: pending.name, quantity: pending.quantity, unit: pending.unit, storeID: pending.storeID)
                    } onAddSeparately: { pending in
                        try await store.saveItem(id: nil, listID: groceryList.id, name: pending.name, quantity: pending.quantity, unit: pending.unit, storeID: pending.storeID)
                    }
                }
            }
            .sheet(item: $editingItem) { item in
                if let groceryList {
                    ItemEditorSheet(list: groceryList, item: item, stores: store.stores, showsStorePicker: true) { name, quantity, unit, storeID in
                        try await store.saveItem(id: item.id, listID: groceryList.id, name: name, quantity: quantity, unit: unit, storeID: storeID)
                        return nil
                    } onMergeDuplicate: { _ in
                    } onAddSeparately: { _ in
                    }
                }
            }
            .sheet(isPresented: $isManagingStores) { StoreManagementSheet() }
            .sheet(isPresented: $isReviewingDuplicates) { DuplicateReviewSheet() }
            .confirmationDialog(
                duplicatePromptTitle,
                isPresented: Binding(get: { pendingAdd != nil }, set: { if !$0 { pendingAdd = nil } }),
                titleVisibility: .visible
            ) {
                if let pendingAdd {
                    if pendingAdd.canMerge {
                        Button("Merge — \(pendingAdd.resultingDisplay)") {
                            Task { await mergePendingAdd(pendingAdd) }
                        }
                    }
                    Button("Add separately") {
                        Task { await savePendingSeparately(pendingAdd) }
                    }
                    Button("Cancel", role: .cancel) { self.pendingAdd = nil }
                }
            } message: {
                Text(duplicatePromptMessage)
            }
            .storeErrorAlert(store: store)
            .onChange(of: isSearchPresented) { _, presented in
                if !presented { searchText = "" }
            }
            .onChange(of: store.stores) { _, stores in
                if case let .store(id) = selectedFilter, !stores.contains(where: { $0.id == id }) {
                    selectedFilter = .all
                }
            }
            .task {
                await store.load()
                if let groceryList { await store.loadItems(in: groceryList.id) }
            }
        }
    }

    private var duplicatePromptTitle: String {
        guard let pendingAdd else { return "Similar item found" }
        return "\(pendingAdd.name) is already in \(pendingAdd.matches.first?.storeName ?? "Unassigned")"
    }

    private var duplicatePromptMessage: String {
        guard let pendingAdd else { return "Choose whether to merge or add this item separately." }
        let current = pendingAdd.matches.map(\.displayName).joined(separator: ", ")
        if pendingAdd.canMerge {
            return "Current: \(current). Merging will make the quantity \(pendingAdd.resultingDisplay)."
        }
        return "Current: \(current). The units or quantities don’t match, so these items can’t be combined safely."
    }

    private func groceryContent(for list: PantryListRecord) -> some View {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let searchedItems = query.isEmpty
            ? store.items(in: list.id)
            : store.items(in: list.id).filter { $0.name.localizedCaseInsensitiveContains(query) }
        let filteredItems = searchedItems.filter(matchesSelectedStore)
        let activeItems = filteredItems

        return List {
            if isSearchPresented { SearchFieldRow(text: $searchText, prompt: "Search groceries") }
            StoreFilterRow(selection: $selectedFilter, stores: store.stores)

            Section {
                QuickAddRow { name in
                    Task {
                        do {
                            if let pending = try await prepareGroceryAdd(
                                name: name,
                                quantity: nil,
                                unit: nil,
                                storeID: storeIDForQuickAdd,
                                listID: list.id
                            ) { pendingAdd = pending }
                        } catch { store.errorMessage = error.localizedDescription }
                    }
                }
            } header: { Text("Quick add") }

            if !store.duplicateReviewGroups.isEmpty {
                Section {
                    Button { isReviewingDuplicates = true } label: {
                        Label("Review \(store.duplicateReviewGroups.count) possible duplicate groups", systemImage: "square.stack.3d.up")
                    }
                }
            }

            if activeItems.isEmpty {
                ContentUnavailableView {
                    Label(query.isEmpty ? "No items for this view" : "No matching items", systemImage: "basket")
                } description: {
                    Text(query.isEmpty ? "Add an item or choose another store filter." : "Try a different search.")
                }
            } else {
                Section("To buy") {
                    ForEach(activeItems) { item in
                        if isSelectingItems {
                            SelectionItemRow(item: item, isSelected: selectedItemIDs.contains(item.id)) {
                                toggleSelection(item.id)
                            }
                        } else {
                            groceryItemRow(item)
                        }
                    }
                    .onMove { source, destination in
                        guard query.isEmpty, selectedFilter == .all else { return }
                        var reordered = activeItems
                        reordered.move(fromOffsets: source, toOffset: destination)
                        Task { await store.reorderItems(in: list.id, reordered) }
                    }
                }
            }

        }
        .listStyle(.insetGrouped)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let movedItemForUndo {
                HStack {
                    Text("Moved \(movedItemForUndo.name) to Needs put away")
                        .lineLimit(1)
                    Spacer()
                    Button("Undo") {
                        guard let groceryList else { return }
                        let item = movedItemForUndo
                        self.movedItemForUndo = nil
                        Task { await store.undoPurchasedMove(item, to: groceryList.id) }
                    }
                    .fontWeight(.semibold)
                }
                .padding(.horizontal)
                .padding(.vertical, 12)
                .background(.bar)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    private var storeIDForQuickAdd: UUID? {
        if case let .store(id) = selectedFilter { return id }
        return nil
    }

    private func matchesSelectedStore(_ item: PantryItemRecord) -> Bool {
        switch selectedFilter {
        case .all: true
        case .unassigned: item.storeID == nil
        case let .store(id): item.storeID == id
        }
    }

    private func groceryItemRow(_ item: PantryItemRecord) -> some View {
        HStack(spacing: 12) {
            Button {
                guard let kitchen = store.kitchen else { return }
                Task {
                    if await store.movePurchasedItem(id: item.id, to: kitchen.id) {
                        withAnimation { movedItemForUndo = item }
                        let token = UUID()
                        undoToken = token
                        try? await Task.sleep(for: .seconds(5))
                        if undoToken == token { withAnimation { movedItemForUndo = nil } }
                    }
                }
            } label: {
                Image(systemName: "circle")
                    .font(.title3)
                    .foregroundStyle(Color.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Move \(item.name) to Kitchen")

            Button { editingItem = item } label: {
                Text(item.displayName)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let storeName = item.storeName { StoreBadge(name: storeName) }
        }
        .padding(.vertical, 5)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            let action = DefaultSwipeAction(rawValue: defaultAction) ?? .move
            if action == .delete {
                deleteButton(item)
            } else {
                Button { editingItem = item } label: { Label("Edit", systemImage: "pencil") }.tint(.blue)
            }
            if action == .delete {
                Button { editingItem = item } label: { Label("Edit", systemImage: "pencil") }.tint(.blue)
            } else {
                deleteButton(item)
            }
        }
    }

    @ViewBuilder
    private func deleteButton(_ item: PantryItemRecord) -> some View {
        Button(role: .destructive) { Task { await store.deleteItem(id: item.id) } } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    private func toggleSelection(_ id: UUID) {
        if selectedItemIDs.contains(id) { selectedItemIDs.remove(id) }
        else { selectedItemIDs.insert(id) }
    }

    private func assignSelected(to storeID: UUID?) {
        let ids = Array(selectedItemIDs)
        Task {
            await store.assignItems(ids: ids, to: storeID)
            selectedItemIDs.removeAll()
            isSelectingItems = false
        }
    }

    private func prepareGroceryAdd(name: String, quantity: Int?, unit: String?, storeID: UUID?, listID: UUID) async throws -> PendingGroceryAdd? {
        let matches = try await store.findDuplicateItems(name: name, listID: listID, storeID: storeID)
        if matches.isEmpty {
            try await store.saveItem(id: nil, listID: listID, name: name, quantity: quantity, unit: unit, storeID: storeID)
            return nil
        } else {
            return PendingGroceryAdd(name: name, quantity: quantity, unit: unit, storeID: storeID, matches: matches)
        }
    }

    private func mergePendingAdd(_ pending: PendingGroceryAdd) async {
        guard let groceryList else { return }
        do {
            try await store.mergeAddedItem(
                ids: pending.matches.map(\.id),
                listID: groceryList.id,
                name: pending.name,
                quantity: pending.quantity,
                unit: pending.unit,
                storeID: pending.storeID
            )
        } catch { store.errorMessage = error.localizedDescription }
        pendingAdd = nil
    }

    private func savePendingSeparately(_ pending: PendingGroceryAdd) async {
        guard let groceryList else { return }
        do {
            try await store.saveItem(id: nil, listID: groceryList.id, name: pending.name, quantity: pending.quantity, unit: pending.unit, storeID: pending.storeID)
        } catch { store.errorMessage = error.localizedDescription }
        pendingAdd = nil
    }
}

private struct StoreFilterRow: View {
    @Binding var selection: StoreFilter
    let stores: [GroceryStoreRecord]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", filter: .all)
                chip("Unassigned", filter: .unassigned)
                ForEach(stores) { store in chip(store.name, filter: .store(store.id)) }
            }
            .padding(.vertical, 3)
        }
        .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
        .listRowSeparator(.hidden)
    }

    private func chip(_ title: String, filter: StoreFilter) -> some View {
        let isSelected = selection == filter
        return Button { selection = filter } label: {
            Text(title)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 13)
                .padding(.vertical, 8)
                .foregroundStyle(isSelected ? .white : .primary)
                .background(isSelected ? Color.green : Color(uiColor: .secondarySystemGroupedBackground), in: Capsule())
                .overlay(Capsule().strokeBorder(isSelected ? Color.clear : Color(uiColor: .separator).opacity(0.35)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct StoreBadge: View {
    let name: String

    var body: some View {
        Text(name)
            .font(.caption.weight(.medium))
            .lineLimit(1)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .foregroundStyle(.green)
            .background(Color.green.opacity(0.12), in: Capsule())
            .accessibilityLabel("Store: \(name)")
    }
}

private struct StoreManagementSheet: View {
    @Environment(PantryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var isAddingStore = false
    @State private var storeToEdit: GroceryStoreRecord?
    @State private var storeToDelete: GroceryStoreRecord?

    var body: some View {
        NavigationStack {
            List {
                if store.stores.isEmpty {
                    ContentUnavailableView("No stores yet", systemImage: "storefront", description: Text("Add stores to organize your grocery list."))
                }
                ForEach(store.stores) { groceryStore in
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(groceryStore.name)
                            Text("\(groceryStore.itemCount) items")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { storeToEdit = groceryStore } label: {
                            Image(systemName: "pencil")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Rename \(groceryStore.name)")
                    }
                    .swipeActions {
                        Button(role: .destructive) { storeToDelete = groceryStore } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
                .onMove { source, destination in
                    var reordered = store.stores
                    reordered.move(fromOffsets: source, toOffset: destination)
                    Task { await store.reorderStores(reordered) }
                }
            }
            .navigationTitle("Stores")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) { Button { isAddingStore = true } label: { Image(systemName: "plus") } }
            }
            .sheet(isPresented: $isAddingStore) { StoreEditorSheet(store: nil) }
            .sheet(item: $storeToEdit) { groceryStore in StoreEditorSheet(store: groceryStore) }
            .confirmationDialog(
                "Delete \(storeToDelete?.name ?? "store")?",
                isPresented: Binding(get: { storeToDelete != nil }, set: { if !$0 { storeToDelete = nil } }),
                titleVisibility: .visible
            ) {
                Button("Delete store", role: .destructive) {
                    guard let storeToDelete else { return }
                    Task { await store.deleteStore(id: storeToDelete.id) }
                    self.storeToDelete = nil
                }
                Button("Cancel", role: .cancel) { storeToDelete = nil }
            } message: {
                Text("Items assigned to this store will become Unassigned.")
            }
            .storeErrorAlert(store: store)
        }
        .presentationDetents([.medium, .large])
    }
}

private struct StoreEditorSheet: View {
    @Environment(PantryStore.self) private var storeManager
    @Environment(\.dismiss) private var dismiss
    let store: GroceryStoreRecord?
    @State private var name: String
    @State private var errorMessage: String?

    init(store: GroceryStoreRecord?) {
        self.store = store
        _name = State(initialValue: store?.name ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Store name", text: $name)
                    .textInputAutocapitalization(.words)
                if let errorMessage { Text(errorMessage).foregroundStyle(.red).font(.footnote) }
            }
            .navigationTitle(store == nil ? "Add Store" : "Rename Store")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
            }
        }
        .presentationDetents([.medium])
    }

    private func save() {
        Task {
            do {
                try await storeManager.saveStore(id: store?.id, name: name)
                dismiss()
            } catch { errorMessage = error.localizedDescription }
        }
    }
}

private struct DuplicateReviewSheet: View {
    @Environment(PantryStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    private var group: DuplicateReviewGroup? { store.duplicateReviewGroups.first }

    var body: some View {
        NavigationStack {
            Group {
                if let group {
                    List {
                        Section("\(group.storeName) · \(group.itemName)") {
                            ForEach(group.items) { item in
                                HStack {
                                    Text(item.displayName)
                                    Spacer()
                                    Text("\(item.quantity.map(String.init) ?? "No quantity")\(item.unit.map { " \($0)" } ?? "")")
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        Section {
                            if group.canMerge {
                                Text("Merge will set the quantity to \(group.proposedQuantity.map(String.init) ?? "No quantity")\(group.unit.map { " \($0)" } ?? "").")
                            } else {
                                Text("These entries use different units or have incomplete quantities, so they should stay separate.")
                            }
                        }
                    }
                    .safeAreaInset(edge: .bottom) {
                        HStack {
                            Button("Keep separate") { Task { await store.resolveDuplicateReview(group, merge: false) } }
                                .buttonStyle(.bordered)
                            Spacer()
                            Button("Merge") { Task { await store.resolveDuplicateReview(group, merge: true) } }
                                .buttonStyle(.borderedProminent)
                                .disabled(!group.canMerge)
                        }
                        .padding()
                        .background(.bar)
                    }
                } else {
                    ContentUnavailableView("All reviewed", systemImage: "checkmark.circle", description: Text("Possible duplicates have been handled."))
                }
            }
            .navigationTitle("Review duplicates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .storeErrorAlert(store: store)
    }
}

private struct SelectionItemRow: View {
    let item: PantryItemRecord
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(isSelected ? .green : .secondary)
                ItemRow(item: item)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.displayName), \(isSelected ? "selected" : "not selected")")
    }
}

private struct ItemRow: View {
    let item: PantryItemRecord

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "circle")
                .font(.title3)
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text(item.displayName)
                .font(.body)
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 5)
        .accessibilityElement(children: .combine)
    }
}

private struct SearchFieldRow: View {
    @Binding var text: String
    @FocusState private var isFocused: Bool
    let prompt: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField(prompt, text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused($isFocused)
            if !text.isEmpty {
                Button { text = ""; isFocused = true } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .accessibilityLabel("Clear search")
            }
        }
        .onAppear { isFocused = true }
    }
}

private struct QuickAddRow: View {
    @State private var name = ""
    @FocusState private var isFocused: Bool
    let onAdd: (String) -> Void

    var body: some View {
        HStack(spacing: 12) {
            TextField("Add an item", text: $name)
                .textInputAutocapitalization(.words)
                .submitLabel(.done)
                .focused($isFocused)
                .onSubmit(addItem)
            Button(action: addItem) {
                Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(.green)
            }
            .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityLabel("Add item")
        }
    }

    private func addItem() {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return }
        onAdd(cleanName)
        name = ""
        isFocused = true
    }
}

private struct ItemEditorSheet: View {
    @Environment(PantryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let list: PantryListRecord
    let item: PantryItemRecord?
    let stores: [GroceryStoreRecord]
    let showsStorePicker: Bool
    let defaultStoreID: UUID?
    let onSave: (String, Int?, String?, UUID?) async throws -> PendingGroceryAdd?
    let onMergeDuplicate: (PendingGroceryAdd) async throws -> Void
    let onAddSeparately: (PendingGroceryAdd) async throws -> Void

    @State private var name: String
    @State private var quantity: String
    @State private var unit: String
    @State private var storeID: UUID?
    @State private var validationMessage: String?
    @State private var pendingDuplicate: PendingGroceryAdd?

    init(
        list: PantryListRecord,
        item: PantryItemRecord?,
        stores: [GroceryStoreRecord],
        showsStorePicker: Bool,
        defaultStoreID: UUID? = nil,
        onSave: @escaping (String, Int?, String?, UUID?) async throws -> PendingGroceryAdd?,
        onMergeDuplicate: @escaping (PendingGroceryAdd) async throws -> Void,
        onAddSeparately: @escaping (PendingGroceryAdd) async throws -> Void
    ) {
        self.list = list
        self.item = item
        self.stores = stores
        self.showsStorePicker = showsStorePicker
        self.defaultStoreID = defaultStoreID
        self.onSave = onSave
        self.onMergeDuplicate = onMergeDuplicate
        self.onAddSeparately = onAddSeparately
        _name = State(initialValue: item?.name ?? "")
        _quantity = State(initialValue: item?.quantity.map(String.init) ?? "")
        _unit = State(initialValue: item?.unit ?? "")
        _storeID = State(initialValue: item?.storeID ?? defaultStoreID)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Item") {
                    TextField("Name", text: $name).textInputAutocapitalization(.words)
                    TextField("Quantity (optional)", text: $quantity).keyboardType(.numberPad)
                    TextField("Unit (optional)", text: $unit).textInputAutocapitalization(.never)
                    if showsStorePicker {
                        Picker("Store", selection: $storeID) {
                            Text("Unassigned").tag(UUID?.none)
                            ForEach(stores) { groceryStore in
                                Text(groceryStore.name).tag(Optional(groceryStore.id))
                            }
                        }
                    }
                }
                if let validationMessage { Text(validationMessage).foregroundStyle(.red).font(.footnote) }
            }
            .navigationTitle(item == nil ? "Add Item" : "Edit Item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).fontWeight(.semibold) }
            }
        }
        .presentationDetents([.medium, .large])
        .storeErrorAlert(store: store)
        .confirmationDialog(
            pendingDuplicate.map { "\($0.name) is already in \($0.matches.first?.storeName ?? "Unassigned")" } ?? "Similar item found",
            isPresented: Binding(get: { pendingDuplicate != nil }, set: { if !$0 { pendingDuplicate = nil } }),
            titleVisibility: .visible
        ) {
            if let pendingDuplicate {
                if pendingDuplicate.canMerge {
                    Button("Merge — \(pendingDuplicate.resultingDisplay)") {
                        finishDuplicate(pendingDuplicate, merge: true)
                    }
                }
                Button("Add separately") { finishDuplicate(pendingDuplicate, merge: false) }
                Button("Cancel", role: .cancel) { self.pendingDuplicate = nil }
            }
        } message: {
            Text(duplicateMessage)
        }
    }

    private func save() {
        let cleanQuantity = quantity.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedQuantity: Int?
        if cleanQuantity.isEmpty {
            parsedQuantity = nil
        } else if let value = Int(cleanQuantity), value > 0 {
            parsedQuantity = value
        } else {
            validationMessage = "Enter a whole number greater than zero, or leave quantity blank."
            return
        }
        Task {
            do {
                if let duplicate = try await onSave(name, parsedQuantity, unit, storeID) {
                    pendingDuplicate = duplicate
                } else {
                    dismiss()
                }
            } catch { validationMessage = error.localizedDescription }
        }
    }

    private var duplicateMessage: String {
        guard let pendingDuplicate else { return "Choose how to handle the duplicate." }
        let current = pendingDuplicate.matches.map(\.displayName).joined(separator: ", ")
        if pendingDuplicate.canMerge {
            return "Current: \(current). Merging will make the quantity \(pendingDuplicate.resultingDisplay)."
        }
        return "Current: \(current). The units or quantities don’t match, so these items can’t be combined safely."
    }

    private func finishDuplicate(_ pending: PendingGroceryAdd, merge: Bool) {
        Task {
            do {
                if merge { try await onMergeDuplicate(pending) }
                else { try await onAddSeparately(pending) }
                pendingDuplicate = nil
                dismiss()
            } catch { validationMessage = error.localizedDescription }
        }
    }
}

private struct OpenSettingsButton: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        Button {
            guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
            openURL(url)
        } label: { Image(systemName: "gearshape") }
        .accessibilityLabel("Settings")
    }
}

private struct SearchToggleButton: View {
    @Binding var isPresented: Bool

    var body: some View {
        Button { isPresented.toggle() } label: {
            Image(systemName: isPresented ? "xmark" : "magnifyingglass")
        }
        .accessibilityLabel(isPresented ? "Close search" : "Search")
    }
}

private extension View {
    func storeErrorAlert(store: PantryStore) -> some View {
        alert(
            "Something went wrong",
            isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })
        ) {
            Button("OK") { store.errorMessage = nil }
        } message: {
            Text(store.errorMessage ?? "Please try again.")
        }
    }
}
