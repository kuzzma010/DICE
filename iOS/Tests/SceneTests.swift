import XCTest
import simd
@testable import DICE

final class SceneTests: XCTestCase {
    func testAllRestingFacesReadBackAtEveryHeading() {
        for face in 1...6 {
            XCTAssertEqual(Ivory.faces[face - 1], -Ivory.faces[6 - face])
            for degree in 0..<360 {
                let angle = Float(degree) * .pi / 180
                let pose = Ivory.orientation(for: face, heading: angle)
                XCTAssertEqual(Ivory.reading(pose), face)
                XCTAssertEqual(pose.act(Ivory.faces[face - 1]).y, 1, accuracy: 0.00001)
            }
        }
    }
}
