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

    private let frameCount: CGFloat = 10

    var body: some View {
        GeometryReader { geometry in
            Image("PoddyPoses")
                .resizable()
                .interpolation(.high)
                .frame(width: geometry.size.width * frameCount, height: geometry.size.height)
                .offset(x: -geometry.size.width * CGFloat(pose.rawValue), y: 0)
                .frame(width: geometry.size.width, height: geometry.size.height, alignment: .leading)
                .clipped()
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
