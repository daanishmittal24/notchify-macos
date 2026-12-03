import SwiftUI

@main
struct NotchShapeChecks {
    static func main() {
        let shape = NotchShape(topCornerRadius: 19, bottomCornerRadius: 24)
        let sizes: [CGSize] = [.init(width: 800, height: 320), .init(width: 200, height: 18),
                               .init(width: 24, height: 48), .zero]
        for size in sizes {
            let bounds = CGRect(origin: CGPoint(x: 5, y: 3), size: size)
            let path = shape.path(in: bounds)
            if bounds.isEmpty {
                precondition(path.isEmpty)
            } else {
                precondition(bounds.contains(path.boundingRect))
                precondition(path.boundingRect.width == bounds.width)
                precondition(path.boundingRect.height == bounds.height)
            }
        }
        print("Notch corner checks passed")
    }
}
