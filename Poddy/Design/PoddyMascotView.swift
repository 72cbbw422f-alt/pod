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

    private var assetName: String {
        pose.rawValue
    }

    var body: some View {
        Image(assetName)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}
