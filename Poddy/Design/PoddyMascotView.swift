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
        // Until all nine individually rendered pose assets are committed,
        // use the clean transparent master rather than referencing missing assets.
        "PoddyMascotClean"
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
