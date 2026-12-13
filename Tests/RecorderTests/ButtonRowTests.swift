import XCTest
@testable import Recorder

final class ButtonRowTests: XCTestCase {
    /// However many buttons the row holds, they are all one width and fill it, on one line or two.
    func testEveryButtonGetsAnEqualShare() {
        let row = EvenRow()
        for width in [500.0, 640, 950, 1300] {
            for count in 1...20 {
                let (columns, rows, cell) = row.grid(count, width)
                XCTAssertGreaterThanOrEqual(columns * rows, count, "\(count) in \(width)")
                XCTAssertLessThanOrEqual(rows, 2, "\(count) in \(width)")
                XCTAssertEqual(cell * Double(columns) + row.spacing * Double(columns - 1), width, accuracy: 0.001, "\(count) in \(width)")
            }
        }
        XCTAssertEqual(row.grid(12, 950).rows, 1, "the editor's buttons are one line in a window of 1184")
        XCTAssertEqual(row.grid(12, 620).rows, 2, "and two in the smallest one")
    }
}
