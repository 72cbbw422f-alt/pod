import SwiftUI

enum PoddyPose: Int {
    case discover = 0
    case inbox = 1
    case library = 2
    case queue = 3
    case settings = 4
    case downloads = 5
    case saved = 6
    case history = 7
    case newPodcasts = 8
}

struct PoddyMascotView: View {
    let pose: PoddyPose
    var size: CGFloat = 48

    private var column: Int { pose.rawValue % 3 }
    private var row: Int { pose.rawValue / 3 }

    var body: some View {
        Image("PoddyPoses")
            .resizable()
            .interpolation(.high)
            .frame(width: size * 3, height: size * 3)
            .offset(x: -CGFloat(column) * size, y: -CGFloat(row) * size)
            .frame(width: size, height: size)
            .clipped()
            .accessibilityHidden(true)
    }
}
