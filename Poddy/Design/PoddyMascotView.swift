import SwiftUI

enum PoddyPose: String {
    case discover
    case inbox
    case library
    case queue
    case settings
    case downloads
    case saved
    case history
    case newPodcasts
}

struct PoddyMascotView: View {
    let pose: PoddyPose
    var size: CGFloat = 88

    var body: some View {
        Image("Poddy-\(pose.rawValue)")
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
