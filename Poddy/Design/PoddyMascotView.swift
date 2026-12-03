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
    var size: CGFloat = 88

    var body: some View {
        Image("PoddyPoses")
            .resizable()
            .interpolation(.high)
            .frame(width: size * 9, height: size)
            .offset(x: -size * CGFloat(pose.rawValue))
            .frame(width: size, height: size, alignment: .leading)
            .clipped()
            .accessibilityHidden(true)
    }
}
