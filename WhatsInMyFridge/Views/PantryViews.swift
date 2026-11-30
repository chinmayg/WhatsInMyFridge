import SwiftUI

private enum PantryTab: Hashable {
    case kitchen
    case lists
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
                .tabItem { Label("Lists", systemImage: "basket") }
                .tag(PantryTab.lists)
        }
        .tint(.green)
        .task { await store.load() }
    }
}

private struct KitchenView: View {
    @Environment(PantryStore.self) private var store
    @State private var searchText = ""
    @State private var isAddingItem = false
    @State private var editingItem: PantryItemRecord?
    @State private var itemToMove: PantryItemRecord?
    @State private var isSettingsPresented = false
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
                ToolbarItem(placement: .topBarLeading) {
                    Button { isSettingsPresented = true } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
                ToolbarItem(placement: .topBarTrailing) { EditButton() }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { isAddingItem = true } label: {
                        Label("Add item", systemImage: "plus")
                    }
                }
            }
            .searchable(text: $searchText, prompt: "Search kitchen")
            .onChange(of: searchText) { _, value in
                Task { await store.loadItems(search: value) }
            }
            .sheet(isPresented: $isAddingItem) {
                if let kitchen {
                    ItemEditorSheet(list: kitchen, item: nil)
                }
            }
            .sheet(item: $editingItem) { item in
                if let kitchen { ItemEditorSheet(list: kitchen, item: item) }
            }
            .sheet(isPresented: $isSettingsPresented) { SettingsSheet() }
            .confirmationDialog(
                "Move \(itemToMove?.name ?? "item") to…",
                isPresented: Binding(
                    get: { itemToMove != nil },
                    set: { if !$0 { itemToMove = nil } }
                ),
                titleVisibility: .visible
            ) {
                ForEach(store.groceryLists) { list in
                    Button(list.name) {
                        guard let itemToMove else { return }
                        Task { await store.moveItem(id: itemToMove.id, to: list.id) }
                        self.itemToMove = nil
                    }
                }
                Button("Cancel", role: .cancel) { itemToMove = nil }
            }
            .storeErrorAlert(store: store)
            .task {
                await store.load()
                if let kitchen { await store.selectList(kitchen.id) }
            }
        }
    }

    @ViewBuilder
    private func itemList(for list: PantryListRecord) -> some View {
        if store.items.isEmpty {
            ContentUnavailableView {
                Label(searchText.isEmpty ? "Your kitchen is empty" : "No matching items", systemImage: "refrigerator")
            } description: {
                Text(searchText.isEmpty ? "Add what you have on hand to keep track of it." : "Try a different search.")
            } actions: {
                if searchText.isEmpty {
                    Button("Add an item") { isAddingItem = true }
                        .buttonStyle(.borderedProminent)
                }
            }
        } else {
            List {
                Section {
                    ForEach(store.items) { item in
                        Button { editingItem = item } label: {
                            ItemRow(item: item)
                        }
                            .buttonStyle(.plain)
                            .accessibilityHint("Edit item")
                            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                Button { editingItem = item } label: {
                                    Label("Edit", systemImage: "pencil")
                                }.tint(.blue)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                trailingActions(for: item)
                            }
                    }
                    .onMove { source, destination in
                        var reordered = store.items
                        reordered.move(fromOffsets: source, toOffset: destination)
                        Task { await store.reorderItems(reordered) }
                    }
                } header: {
                    Text("On hand")
                }
            }
            .listStyle(.insetGrouped)
        }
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
        Button { itemToMove = item } label: {
            Label("Move", systemImage: "folder")
        }.tint(.orange)
    }

    private func deleteButton(_ item: PantryItemRecord) -> some View {
        Button(role: .destructive) {
            Task { await store.deleteItem(id: item.id) }
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }
}

private struct GroceryListsView: View {
    @Environment(PantryStore.self) private var store
    @State private var searchText = ""
    @State private var isAddingList = false
    @State private var isSettingsPresented = false
    @State private var selectedList: PantryListRecord?
    @State private var listToEdit: PantryListRecord?
    @State private var listToDelete: PantryListRecord?

    private var filteredLists: [PantryListRecord] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return store.groceryLists }
        return store.groceryLists.filter { $0.name.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if filteredLists.isEmpty {
                    ContentUnavailableView {
                        Label(searchText.isEmpty ? "No grocery lists yet" : "No matching lists", systemImage: "basket")
                    } description: {
                        Text(searchText.isEmpty ? "Create a list for your next grocery trip." : "Try a different search.")
                    } actions: {
                        if searchText.isEmpty {
                            Button("Create a list") { isAddingList = true }
                                .buttonStyle(.borderedProminent)
                        }
                    }
                } else {
                    List {
                        Section {
                            ForEach(filteredLists) { list in
                                Button { selectedList = list } label: {
                                    HStack(spacing: 14) {
                                        Image(systemName: "list.bullet")
                                            .font(.title3)
                                            .foregroundStyle(.green)
                                            .frame(width: 30)
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(list.name)
                                                .font(.body.weight(.medium))
                                                .foregroundStyle(.primary)
                                            Text(list.itemCount == 1 ? "1 item" : "\(list.itemCount) items")
                                                .font(.subheadline)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                    .padding(.vertical, 5)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                    Button { listToEdit = list } label: {
                                        Label("Rename", systemImage: "pencil")
                                    }.tint(.blue)
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button(role: .destructive) { listToDelete = list } label: {
                                        Label("Delete", systemImage: "trash")
                                    }
                                }
                            }
                            .onMove { source, destination in
                                guard searchText.isEmpty else { return }
                                var reordered = filteredLists
                                reordered.move(fromOffsets: source, toOffset: destination)
                                Task { await store.reorderLists(reordered) }
                            }
                        } header: {
                            Text("Your lists")
                        }
                    }
                    .listStyle(.insetGrouped)
                    .toolbar { EditButton() }
                }
            }
            .navigationTitle("Grocery Lists")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { isSettingsPresented = true } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("Settings")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { isAddingList = true } label: {
                        Label("Add list", systemImage: "plus")
                    }
                }
            }
            .searchable(text: $searchText, prompt: "Search lists")
            .navigationDestination(item: $selectedList) { list in
                GroceryListDetailView(list: list)
            }
            .sheet(isPresented: $isAddingList) { ListEditorSheet(list: nil) }
            .sheet(item: $listToEdit) { list in ListEditorSheet(list: list) }
            .sheet(isPresented: $isSettingsPresented) { SettingsSheet() }
            .confirmationDialog(
                "Delete \(listToDelete?.name ?? "list") and all its items?",
                isPresented: Binding(
                    get: { listToDelete != nil },
                    set: { if !$0 { listToDelete = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("Delete list and items", role: .destructive) {
                    guard let listToDelete else { return }
                    Task {
                        do { try await store.deleteList(id: listToDelete.id) }
                        catch { store.errorMessage = error.localizedDescription }
                        self.listToDelete = nil
                    }
                }
                Button("Cancel", role: .cancel) { listToDelete = nil }
            } message: {
                Text("This can’t be undone.")
            }
            .storeErrorAlert(store: store)
            .task { await store.load() }
        }
    }
}

private struct GroceryListDetailView: View {
    @Environment(PantryStore.self) private var store
    let list: PantryListRecord
    @State private var searchText = ""
    @State private var isAddingItem = false
    @State private var editingItem: PantryItemRecord?
    @State private var itemToMove: PantryItemRecord?
    @AppStorage("groceryDefaultAction") private var defaultAction = DefaultSwipeAction.move.rawValue

    var body: some View {
        Group {
            if store.items.isEmpty {
                ContentUnavailableView {
                    Label(searchText.isEmpty ? "This list is empty" : "No matching items", systemImage: "basket")
                } description: {
                    Text(searchText.isEmpty ? "Add items you want to pick up." : "Try a different search.")
                } actions: {
                    if searchText.isEmpty {
                        Button("Add an item") { isAddingItem = true }
                            .buttonStyle(.borderedProminent)
                    }
                }
            } else {
                List {
                    Section {
                        ForEach(store.items) { item in
                            Button { editingItem = item } label: {
                                ItemRow(item: item)
                            }
                                .buttonStyle(.plain)
                                .accessibilityHint("Edit item")
                                .swipeActions(edge: .leading, allowsFullSwipe: false) {
                                    Button { editingItem = item } label: {
                                        Label("Edit", systemImage: "pencil")
                                    }.tint(.blue)
                                }
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    trailingActions(for: item)
                                }
                        }
                        .onMove { source, destination in
                            var reordered = store.items
                            reordered.move(fromOffsets: source, toOffset: destination)
                            Task { await store.reorderItems(reordered) }
                        }
                    } header: {
                        Text("To buy")
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .navigationTitle(list.name)
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) { EditButton() }
            ToolbarItem(placement: .topBarTrailing) {
                Button { isAddingItem = true } label: {
                    Label("Add item", systemImage: "plus")
                }
            }
        }
        .searchable(text: $searchText, prompt: "Search items")
        .onChange(of: searchText) { _, value in
            Task { await store.loadItems(search: value) }
        }
        .sheet(isPresented: $isAddingItem) { ItemEditorSheet(list: list, item: nil) }
        .sheet(item: $editingItem) { item in ItemEditorSheet(list: list, item: item) }
        .confirmationDialog(
            "Move \(itemToMove?.name ?? "item") to…",
            isPresented: Binding(
                get: { itemToMove != nil },
                set: { if !$0 { itemToMove = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let kitchen = store.kitchen {
                Button(kitchen.name) {
                    guard let itemToMove else { return }
                    Task { await store.moveItem(id: itemToMove.id, to: kitchen.id) }
                    self.itemToMove = nil
                }
            }
            ForEach(store.groceryLists.filter { $0.id != list.id }) { destination in
                Button(destination.name) {
                    guard let itemToMove else { return }
                    Task { await store.moveItem(id: itemToMove.id, to: destination.id) }
                    self.itemToMove = nil
                }
            }
            Button("Cancel", role: .cancel) { itemToMove = nil }
        }
        .storeErrorAlert(store: store)
        .task { await store.selectList(list.id) }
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
        Button { itemToMove = item } label: {
            Label("Move", systemImage: "folder")
        }.tint(.orange)
    }

    private func deleteButton(_ item: PantryItemRecord) -> some View {
        Button(role: .destructive) {
            Task { await store.deleteItem(id: item.id) }
        } label: {
            Label("Delete", systemImage: "trash")
        }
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

private struct ItemEditorSheet: View {
    @Environment(PantryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let list: PantryListRecord
    let item: PantryItemRecord?

    @State private var name: String
    @State private var quantity: String
    @State private var unit: String
    @State private var validationMessage: String?

    init(list: PantryListRecord, item: PantryItemRecord?) {
        self.list = list
        self.item = item
        _name = State(initialValue: item?.name ?? "")
        _quantity = State(initialValue: item?.quantity.map(String.init) ?? "")
        _unit = State(initialValue: item?.unit ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Item") {
                    TextField("Name", text: $name)
                        .textInputAutocapitalization(.words)
                    TextField("Quantity (optional)", text: $quantity)
                        .keyboardType(.numberPad)
                    TextField("Unit (optional)", text: $unit)
                        .textInputAutocapitalization(.never)
                }

                if let validationMessage {
                    Text(validationMessage)
                        .foregroundStyle(.red)
                        .font(.footnote)
                }
            }
            .navigationTitle(item == nil ? "Add Item" : "Edit Item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save)
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        let cleanQuantity = quantity.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsedQuantity: Int?
        if cleanQuantity.isEmpty {
            parsedQuantity = nil
        } else if let value = Int(cleanQuantity) {
            parsedQuantity = value
        } else {
            validationMessage = "Enter a whole number greater than zero, or leave quantity blank."
            return
        }

        Task {
            do {
                try await store.saveItem(
                    id: item?.id,
                    listID: list.id,
                    name: name,
                    quantity: parsedQuantity,
                    unit: unit
                )
                dismiss()
            } catch {
                validationMessage = error.localizedDescription
            }
        }
    }
}

private struct ListEditorSheet: View {
    @Environment(PantryStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let list: PantryListRecord?
    @State private var name: String
    @State private var validationMessage: String?

    init(list: PantryListRecord?) {
        self.list = list
        _name = State(initialValue: list?.name ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("List") {
                    TextField("List name", text: $name)
                        .textInputAutocapitalization(.words)
                }
                if let validationMessage {
                    Text(validationMessage).foregroundStyle(.red).font(.footnote)
                }
            }
            .navigationTitle(list == nil ? "New List" : "Rename List")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.medium])
    }

    private func save() {
        Task {
            do {
                try await store.saveList(id: list?.id, name: name)
                dismiss()
            } catch {
                validationMessage = error.localizedDescription
            }
        }
    }
}

private struct SettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("kitchenDefaultAction") private var kitchenAction = DefaultSwipeAction.move.rawValue
    @AppStorage("groceryDefaultAction") private var groceryAction = DefaultSwipeAction.move.rawValue

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    actionPicker("Default swipe action", selection: $kitchenAction)
                } header: {
                    Text("Kitchen items")
                } footer: {
                    Text("Choose which action appears first when you swipe an item.")
                }
                Section("Grocery list items") {
                    actionPicker("Default swipe action", selection: $groceryAction)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func actionPicker(_ title: String, selection: Binding<String>) -> some View {
        Picker(title, selection: selection) {
            ForEach(DefaultSwipeAction.allCases) { action in
                Text(action.title).tag(action.rawValue)
            }
        }
    }
}

private extension View {
    func storeErrorAlert(store: PantryStore) -> some View {
        alert(
            "Something went wrong",
            isPresented: Binding(
                get: { store.errorMessage != nil },
                set: { if !$0 { store.errorMessage = nil } }
            )
        ) {
            Button("OK") { store.errorMessage = nil }
        } message: {
            Text(store.errorMessage ?? "Please try again.")
        }
    }
}
