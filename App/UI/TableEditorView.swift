import Foundation

#if canImport(SwiftUI)
import SwiftUI
#endif

// MARK: - Table model

/// The data behind a table attachment: an optional header row plus a grid of
/// text cells. The header and every row always share `columnCount` cells, so
/// callers can index the model without bounds checks.
struct TableModel: Codable, Equatable {
    /// Header labels, one per column. The text is kept even while
    /// `showsHeader` is off so turning the header back on restores it.
    private(set) var header: [String]

    /// Body rows, each with exactly `columnCount` cells.
    private(set) var rows: [[String]]

    /// Whether the header row is displayed and edited.
    var showsHeader: Bool

    static let minimumColumnCount = 1
    static let minimumRowCount = 1

    init(
        header: [String] = ["", ""],
        rows: [[String]] = [["", ""]],
        showsHeader: Bool = true
    ) {
        self.header = header
        self.rows = rows
        self.showsHeader = showsHeader
        normalize()
    }

    /// Number of columns in the normalized grid.
    var columnCount: Int {
        max(header.count, Self.minimumColumnCount)
    }

    /// Number of body rows. The header is not counted.
    var rowCount: Int {
        rows.count
    }

    // MARK: Cells

    func headerCell(at column: Int) -> String {
        header.indices.contains(column) ? header[column] : ""
    }

    func cell(atRow row: Int, column: Int) -> String {
        guard rows.indices.contains(row), rows[row].indices.contains(column) else {
            return ""
        }
        return rows[row][column]
    }

    mutating func setHeaderCell(_ value: String, at column: Int) {
        guard header.indices.contains(column) else { return }
        header[column] = value
    }

    mutating func setCell(_ value: String, atRow row: Int, column: Int) {
        guard rows.indices.contains(row), rows[row].indices.contains(column) else {
            return
        }
        rows[row][column] = value
    }

    // MARK: Structure

    /// Inserts an empty body row. `index` is clamped to the valid range; the
    /// default appends after the last row.
    mutating func insertRow(at index: Int? = nil) {
        let position = min(max(index ?? rows.count, 0), rows.count)
        rows.insert(Array(repeating: "", count: columnCount), at: position)
    }

    /// Removes a body row. The table always keeps one editable row.
    mutating func deleteRow(at index: Int) {
        guard rows.indices.contains(index) else { return }
        rows.remove(at: index)
        if rows.count < Self.minimumRowCount {
            rows = [Array(repeating: "", count: columnCount)]
        }
    }

    /// Inserts an empty column into the header and every row. `index` is
    /// clamped to the valid range; the default appends on the right.
    mutating func insertColumn(at index: Int? = nil) {
        let position = min(max(index ?? columnCount, 0), columnCount)
        header.insert("", at: position)
        for row in rows.indices {
            rows[row].insert("", at: position)
        }
    }

    /// Removes a column. The table always keeps one editable column.
    mutating func deleteColumn(at index: Int) {
        guard (0..<columnCount).contains(index) else { return }
        guard columnCount > Self.minimumColumnCount else {
            header[0] = ""
            for row in rows.indices {
                rows[row][0] = ""
            }
            return
        }
        header.remove(at: index)
        for row in rows.indices {
            rows[row].remove(at: index)
        }
    }

    /// Pads the header and every row to the widest stored line and guarantees
    /// at least one row and one column.
    mutating func normalize() {
        let widestRow = rows.map(\.count).max() ?? 0
        let columns = max(Self.minimumColumnCount, max(header.count, widestRow))

        if header.count < columns {
            header.append(contentsOf: Array(repeating: "", count: columns - header.count))
        }
        if rows.isEmpty {
            rows = [Array(repeating: "", count: columns)]
        }
        for index in rows.indices where rows[index].count < columns {
            rows[index].append(
                contentsOf: Array(repeating: "", count: columns - rows[index].count)
            )
        }
    }

    // MARK: JSON

    func jsonData(prettyPrinted: Bool = false) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = prettyPrinted ? [.prettyPrinted, .sortedKeys] : []
        return try encoder.encode(self)
    }

    static func decode(from data: Data) throws -> TableModel {
        try JSONDecoder().decode(TableModel.self, from: data)
    }

    // MARK: Codable

    private enum CodingKeys: String, CodingKey {
        case header
        case rows
        case showsHeader
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        header = try container.decodeIfPresent([String].self, forKey: .header) ?? [""]
        rows = try container.decodeIfPresent([[String]].self, forKey: .rows) ?? [[""]]
        showsHeader = try container.decodeIfPresent(Bool.self, forKey: .showsHeader) ?? true
        normalize()
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(header, forKey: .header)
        try container.encode(rows, forKey: .rows)
        try container.encode(showsHeader, forKey: .showsHeader)
    }
}

// MARK: - Attachment codec

/// Stores tables as note attachments. The Fieldnotes-specific
/// `com.fieldnotes.table` type identifier lets the note detail view route an
/// attachment back to `TableEditorView`.
enum TableAttachmentCodec {
    static let typeIdentifier = "com.fieldnotes.table"
    static let fileExtension = "fieldtable"

    static var filename: String {
        "Table.\(fileExtension)"
    }

    static func data(for table: TableModel) throws -> Data {
        try table.jsonData(prettyPrinted: true)
    }

    static func table(from data: Data) throws -> TableModel {
        try TableModel.decode(from: data)
    }

    /// Everything `NotebookStore.addAttachment` needs for one table.
    static func attachment(for table: TableModel) throws -> (
        data: Data,
        filename: String,
        typeIdentifier: String
    ) {
        (try data(for: table), filename, typeIdentifier)
    }
}

// MARK: - Table editor

#if canImport(SwiftUI)
/// An editable grid for one table attachment. Edits stay local while the
/// editor is open and are reported through `onSave` when Done is tapped.
struct TableEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model: TableModel
    @FocusState private var focusedCell: Cell?

    private let onSave: (TableModel) -> Void

    /// Identifies one editable cell. A row of `-1` is the header row.
    private struct Cell: Hashable {
        var row: Int
        var column: Int
    }

    init(model: TableModel, onSave: @escaping (TableModel) -> Void) {
        _model = State(initialValue: model)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            ScrollView([.horizontal, .vertical]) {
                VStack(alignment: .leading, spacing: 14) {
                    grid
                    controls
                }
                .padding(16)
            }
            .background(Color.secondary.opacity(0.06))
            .navigationTitle("Table")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        onSave(model)
                        dismiss()
                    }
                }
            }
        }
    }

    private var grid: some View {
        Grid(alignment: .center, horizontalSpacing: -1, verticalSpacing: -1) {
            if model.showsHeader {
                GridRow {
                    ForEach(0..<model.columnCount, id: \.self) { column in
                        headerCell(column)
                    }
                    Color.clear
                        .frame(width: 32, height: 36)
                }
            }

            ForEach(0..<model.rowCount, id: \.self) { row in
                GridRow {
                    ForEach(0..<model.columnCount, id: \.self) { column in
                        cellField(row: row, column: column)
                    }
                    deleteRowButton(row)
                }
            }
        }
    }

    private func headerCell(_ column: Int) -> some View {
        HStack(spacing: 4) {
            TextField(
                "Header",
                text: Binding(
                    get: { model.headerCell(at: column) },
                    set: { model.setHeaderCell($0, at: column) }
                )
            )
            .font(.subheadline.weight(.semibold))
            .textFieldStyle(.plain)
            .focused($focusedCell, equals: Cell(row: -1, column: column))
            .submitLabel(.next)
            .onSubmit {
                focusNext(after: Cell(row: -1, column: column))
            }

            if model.columnCount > TableModel.minimumColumnCount {
                Button {
                    deleteColumn(column)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Delete column \(column + 1)")
            }
        }
        .padding(.horizontal, 8)
        .frame(width: 150, height: 36)
        .background(Color.secondary.opacity(0.12))
        .overlay(cellBorder)
        .contextMenu {
            Button("Delete Column", role: .destructive) {
                deleteColumn(column)
            }
        }
        .accessibilityLabel("Header, column \(column + 1)")
    }

    private func cellField(row: Int, column: Int) -> some View {
        TextField(
            "",
            text: Binding(
                get: { model.cell(atRow: row, column: column) },
                set: { model.setCell($0, atRow: row, column: column) }
            )
        )
        .textFieldStyle(.plain)
        .padding(.horizontal, 8)
        .frame(width: 150, height: 36)
        .overlay(cellBorder)
        .focused($focusedCell, equals: Cell(row: row, column: column))
        .submitLabel(.next)
        .onSubmit {
            focusNext(after: Cell(row: row, column: column))
        }
        .contextMenu {
            Button("Delete Row", role: .destructive) {
                model.deleteRow(at: row)
            }
            Button("Delete Column", role: .destructive) {
                deleteColumn(column)
            }
        }
        .accessibilityLabel("Row \(row + 1), column \(column + 1)")
    }

    private func deleteRowButton(_ row: Int) -> some View {
        Button {
            model.deleteRow(at: row)
        } label: {
            Image(systemName: "trash")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 32, height: 36)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Delete row \(row + 1)")
    }

    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Button {
                    addRow()
                } label: {
                    Label("Add Row", systemImage: "plus")
                }
                Button {
                    addColumn()
                } label: {
                    Label("Add Column", systemImage: "plus.square")
                }
                Spacer()
            }
            .buttonStyle(.bordered)

            Toggle("Header Row", isOn: $model.showsHeader)
                .font(.subheadline)

            Text("\(model.rowCount) × \(model.columnCount) table")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var cellBorder: some View {
        Rectangle()
            .stroke(Color.secondary.opacity(0.3), lineWidth: 0.5)
    }

    private func addRow() {
        let newRow = model.rowCount
        model.insertRow()
        focusedCell = Cell(row: newRow, column: 0)
    }

    private func addColumn() {
        let newColumn = model.columnCount
        model.insertColumn()
        focusedCell = model.showsHeader
            ? Cell(row: -1, column: newColumn)
            : Cell(row: 0, column: newColumn)
    }

    private func deleteColumn(_ column: Int) {
        model.deleteColumn(at: column)
        focusedCell = nil
    }

    private func focusNext(after cell: Cell) {
        let nextColumn = cell.column + 1
        if nextColumn < model.columnCount {
            focusedCell = Cell(row: cell.row, column: nextColumn)
        } else if cell.row == -1, model.rowCount > 0 {
            focusedCell = Cell(row: 0, column: 0)
        } else if cell.row + 1 < model.rowCount {
            focusedCell = Cell(row: cell.row + 1, column: 0)
        } else {
            focusedCell = nil
        }
    }
}
#endif
