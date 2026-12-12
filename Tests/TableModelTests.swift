import XCTest
@testable import Fieldnotes

#if canImport(UIKit)
import UIKit
#endif

final class TableModelTests: XCTestCase {
    // MARK: - TableModel

    func testInitializerPadsRaggedRowsAndHeader() {
        let table = TableModel(
            header: ["Name", "Count"],
            rows: [["Ridge"], ["River", "3", "extra"]]
        )

        XCTAssertEqual(table.columnCount, 3)
        XCTAssertEqual(table.header, ["Name", "Count", ""])
        XCTAssertEqual(table.rows, [["Ridge", "", ""], ["River", "3", "extra"]])
        XCTAssertTrue(table.showsHeader)
    }

    func testEmptyTableNormalizesToOneCell() {
        let table = TableModel(header: [], rows: [], showsHeader: false)

        XCTAssertEqual(table.columnCount, 1)
        XCTAssertEqual(table.header, [""])
        XCTAssertEqual(table.rows, [[""]])
        XCTAssertFalse(table.showsHeader)
    }

    func testInsertAndDeleteRows() {
        var table = TableModel(header: ["A", "B"], rows: [["1", "2"]])

        table.insertRow(at: 0)
        XCTAssertEqual(table.rowCount, 2)
        XCTAssertEqual(table.rows[0], ["", ""])

        table.insertRow()
        XCTAssertEqual(table.rowCount, 3)
        XCTAssertEqual(table.rows[2], ["", ""])

        table.deleteRow(at: 1)
        XCTAssertEqual(table.rows, [["", ""], ["", ""]])

        table.deleteRow(at: 0)
        table.deleteRow(at: 0)
        XCTAssertEqual(table.rowCount, 1)
    }

    func testInsertAndDeleteColumnsKeepHeaderAndRowsAligned() {
        var table = TableModel(
            header: ["A", "B"],
            rows: [["1", "2"], ["3", "4"]]
        )

        table.insertColumn(at: 1)
        XCTAssertEqual(table.columnCount, 3)
        XCTAssertEqual(table.header, ["A", "", "B"])
        XCTAssertEqual(table.rows, [["1", "", "2"], ["3", "", "4"]])

        table.deleteColumn(at: 0)
        XCTAssertEqual(table.header, ["", "B"])
        XCTAssertEqual(table.rows, [["", "2"], ["", "4"]])

        table.deleteColumn(at: 0)
        table.deleteColumn(at: 0)
        XCTAssertEqual(table.columnCount, 1)
        XCTAssertEqual(table.header, [""])
        XCTAssertEqual(table.rows, [[""], [""]])
    }

    func testCellEditsIgnoreInvalidIndices() {
        var table = TableModel(header: ["A"], rows: [["1"]])

        table.setHeaderCell("H", at: 0)
        table.setCell("C", atRow: 0, column: 0)
        table.setHeaderCell("ignored", at: 4)
        table.setCell("ignored", atRow: 9, column: 0)
        table.setCell("ignored", atRow: 0, column: 9)

        XCTAssertEqual(table.headerCell(at: 0), "H")
        XCTAssertEqual(table.cell(atRow: 0, column: 0), "C")
        XCTAssertEqual(table.headerCell(at: 4), "")
        XCTAssertEqual(table.cell(atRow: 9, column: 0), "")
    }

    func testCodableRoundTripPreservesEverything() throws {
        let table = TableModel(
            header: ["Name", "Count"],
            rows: [["Ridge", "3"], ["River", "1"]],
            showsHeader: false
        )

        let data = try table.jsonData(prettyPrinted: true)
        let decoded = try TableModel.decode(from: data)

        XCTAssertEqual(decoded, table)
        XCTAssertFalse(decoded.showsHeader)
    }

    func testDecodingLegacyJSONNormalizesMissingFields() throws {
        let json = #"{"header":["A"],"rows":[["1","2","3"]]}"#
        let table = try TableModel.decode(from: Data(json.utf8))

        XCTAssertEqual(table.columnCount, 3)
        XCTAssertEqual(table.header, ["A", "", ""])
        XCTAssertTrue(table.showsHeader)
    }

    func testAttachmentCodecRoundTripsWithFieldnotesType() throws {
        let table = TableModel(header: ["A"], rows: [["1"]])
        let payload = try TableAttachmentCodec.attachment(for: table)

        XCTAssertEqual(payload.typeIdentifier, "com.fieldnotes.table")
        XCTAssertEqual(payload.filename, "Table.fieldtable")
        XCTAssertEqual(try TableAttachmentCodec.table(from: payload.data), table)
    }

    // MARK: - List formatting

    private func fullRange(of text: String) -> NSRange {
        NSRange(location: 0, length: (text as NSString).length)
    }

    func testBulletedListAddsAndRemovesPrefixes() {
        let text = "One\nTwo"
        let bulleted = ListFormatting.togglingList(
            in: text,
            selection: fullRange(of: text),
            style: .bulleted
        )
        XCTAssertEqual(bulleted, "•\tOne\n•\tTwo")

        let plain = ListFormatting.togglingList(
            in: bulleted,
            selection: fullRange(of: bulleted),
            style: .bulleted
        )
        XCTAssertEqual(plain, text)
    }

    func testNumberedListRenumbersAfterInsertion() {
        let text = "1.\tFirst\nSecond\n7.\tThird"
        let second = (text as NSString).range(of: "Second")

        let result = ListFormatting.togglingList(
            in: text,
            selection: second,
            style: .numbered
        )

        XCTAssertEqual(result, "1.\tFirst\n2.\tSecond\n3.\tThird")
    }

    func testNumberedListRenumbersAfterRemoval() {
        let text = "1.\tFirst\n2.\tSecond\n3.\tThird"
        let second = (text as NSString).range(of: "2.\tSecond")

        let result = ListFormatting.togglingList(
            in: text,
            selection: second,
            style: .numbered
        )

        XCTAssertEqual(result, "1.\tFirst\nSecond\n1.\tThird")
    }

    func testSwitchingListStyleReplacesThePrefix() {
        let text = "•\tOne\n•\tTwo"
        let result = ListFormatting.togglingList(
            in: text,
            selection: fullRange(of: text),
            style: .numbered
        )

        XCTAssertEqual(result, "1.\tOne\n2.\tTwo")
    }

    func testListStyleDetection() {
        XCTAssertEqual(ListFormatting.style(of: "•\tItem"), .bulleted)
        XCTAssertEqual(ListFormatting.style(of: "12.\tItem"), .numbered)
        XCTAssertNil(ListFormatting.style(of: "Item"))
        XCTAssertNil(ListFormatting.style(of: "12. Item"))
    }

    #if canImport(UIKit)
    func testAttributedListTogglePreservesFontAndAppliesIndent() {
        let text = "One\nTwo"
        let storage = NSMutableAttributedString(
            string: text,
            attributes: [.font: UIFont.systemFont(ofSize: 17)]
        )

        ListFormatting.toggle(.bulleted, in: storage, selection: fullRange(of: text))

        XCTAssertEqual(storage.string, "•\tOne\n•\tTwo")
        let font = storage.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
        XCTAssertEqual(font?.pointSize, 17)
        let style = storage.attribute(
            .paragraphStyle,
            at: 0,
            effectiveRange: nil
        ) as? NSParagraphStyle
        XCTAssertEqual(style?.headIndent, ListFormatting.listIndent)

        ListFormatting.toggle(
            .bulleted,
            in: storage,
            selection: fullRange(of: storage.string)
        )
        XCTAssertEqual(storage.string, text)
        let plainStyle = storage.attribute(
            .paragraphStyle,
            at: 0,
            effectiveRange: nil
        ) as? NSParagraphStyle
        XCTAssertEqual(plainStyle?.headIndent, 0)
    }
    #endif

    // MARK: - Math expressions

    private func assertMath(
        _ expression: String,
        equals expected: Double,
        accuracy: Double = 0.000_001,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let value = try XCTUnwrap(
            MathExpression.evaluate(expression),
            "Expected \(expression) to evaluate",
            file: file,
            line: line
        )
        XCTAssertEqual(value, expected, accuracy: accuracy, file: file, line: line)
    }

    func testMathPrecedenceAndAssociativity() throws {
        try assertMath("2 + 3 * 4", equals: 14)
        try assertMath("(2 + 3) * 4", equals: 20)
        try assertMath("8 / 2 / 2", equals: 2)
        try assertMath("2 ^ 3 ^ 2", equals: 512)
        try assertMath("-2 ^ 2", equals: -4)
        try assertMath("2 ^ -2", equals: 0.25)
        try assertMath("--3", equals: 3)
    }

    func testMathPercentagesAndDecimals() throws {
        try assertMath("50%", equals: 0.5)
        try assertMath("200 * 10%", equals: 20)
        try assertMath(".5 + 1.5", equals: 2)
        try assertMath("1e2 + 1", equals: 101)
    }

    func testMathFunctions() throws {
        try assertMath("sqrt(9)", equals: 3)
        try assertMath("abs(-4)", equals: 4)
        try assertMath("log(1000)", equals: 3)
        try assertMath("ln(1)", equals: 0)
        try assertMath("sin(0)", equals: 0)
        try assertMath("cos(0)", equals: 1)
        try assertMath("tan(0)", equals: 0)
        try assertMath("SQRT(16)", equals: 4)
    }

    func testMathInvalidInputReturnsNil() {
        let invalid = [
            "",
            "2 +",
            "(2 + 3",
            "2 ** 3",
            "foo(2)",
            "sqrt()",
            "1 2",
            "2 + $",
            "sqrt(-1)",
            "1 / 0"
        ]
        for expression in invalid {
            XCTAssertNil(
                MathExpression.evaluate(expression),
                "\(expression) should not evaluate"
            )
        }
    }

    func testMathNotesControllerFindsTrailingExpression() {
        XCTAssertEqual(
            MathNotesController.formattedResult(in: "Distance = 2 * 21"),
            "42"
        )
        XCTAssertEqual(MathNotesController.formattedResult(in: "2 + 3 ="), "5")
        XCTAssertNil(MathNotesController.formattedResult(in: "No math here"))
        XCTAssertNil(MathNotesController.formattedResult(in: "Total = "))
        XCTAssertNil(MathNotesController.formattedResult(in: "Total = 2 +"))
        XCTAssertNil(MathNotesController.formattedResult(in: "threshold >= 2"))
    }

    func testMathFormattingDropsTrailingZeroAndUsesDotDecimal() {
        XCTAssertEqual(MathNotesController.format(42), "42")
        XCTAssertEqual(MathNotesController.format(0.5), "0.5")
        XCTAssertEqual(MathNotesController.format(1.0 / 3.0), "0.3333333333")
    }
}
