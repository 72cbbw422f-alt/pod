import SwiftUI

enum SampleEpisodes {
    static let all: [Episode] = [
        Episode(podcast: "Rättegångspodden", title: "Polisen som försvann", subtitle: "#446 · Del 1", duration: 56 * 60, artworkSymbol: "scales", artworkTint: "charcoal"),
        Episode(podcast: "P3 Dokumentär", title: "Flygkapningen i Malmö", subtitle: "En dokumentär i två delar", duration: 49 * 60, artworkSymbol: "waveform", artworkTint: "teal"),
        Episode(podcast: "Spår", title: "Mysteriet i skogen", subtitle: "Säsong 9 · Avsnitt 3", duration: 42 * 60, artworkSymbol: "eye", artworkTint: "black"),
        Episode(podcast: "Techpodden", title: "Apples nästa steg", subtitle: "Veckans tekniknyheter", duration: 38 * 60, artworkSymbol: "waveform.path", artworkTint: "blue"),
        Episode(podcast: "P1 Dokumentär", title: "Människorna bakom rubrikerna", subtitle: "En berättelse om Sverige", duration: 51 * 60, artworkSymbol: "mic", artworkTint: "orange")
    ]
}
