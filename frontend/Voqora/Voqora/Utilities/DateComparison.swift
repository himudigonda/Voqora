import Foundation

extension Date {
    /// Xcode 27.2 links Date.>= weakly; macOS 27.2 Foundation lacks it, so calling it jumps to null.
    nonisolated static func >= (lhs: Date, rhs: Date) -> Bool {
        !(lhs < rhs)
    }
}
