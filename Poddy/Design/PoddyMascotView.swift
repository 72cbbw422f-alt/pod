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

    var body: some View {
        GeometryReader { proxy in
            Image("PoddyPoses")
                .resizable()
                .interpolation(.high)
                .frame(width: proxy.size.width * 9, height: proxy.size.height)
                .offset(x: -proxy.size.width * CGFloat(pose.rawValue))
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .leading)
                .clipped()
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
