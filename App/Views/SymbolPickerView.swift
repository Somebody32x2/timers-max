import SwiftUI

/// Searchable grid of curated SF Symbols for timers.
struct SymbolPickerView: View {
    @Binding var selection: String
    var tint: Color

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @ScaledMetric(relativeTo: .title2) private var cellSize: CGFloat = 52

    private struct Category: Identifiable {
        let id: String
        let title: String
        let symbols: [Symbol]
    }

    private struct Symbol: Identifiable {
        /// SF Symbol name.
        let id: String
        /// What VoiceOver reads; also matched by search.
        let label: String

        init(_ id: String, _ label: String.LocalizationValue) {
            self.id = id
            self.label = String(localized: label, comment: "Name of an icon in the symbol picker")
        }
    }

    private static let categories: [Category] = [
        Category(id: "time", title: String(localized: "Time"), symbols: [
            Symbol("timer", "Timer"), Symbol("stopwatch", "Stopwatch"), Symbol("alarm", "Alarm clock"),
            Symbol("clock", "Clock"), Symbol("deskclock", "Desk clock"), Symbol("hourglass", "Hourglass"),
            Symbol("hourglass.bottomhalf.filled", "Hourglass, bottom full"),
            Symbol("hourglass.tophalf.filled", "Hourglass, top full"), Symbol("calendar", "Calendar"),
            Symbol("calendar.badge.clock", "Calendar with clock"), Symbol("bell", "Bell"),
            Symbol("bell.badge", "Bell with badge"), Symbol("metronome", "Metronome"),
            Symbol("gauge.with.needle", "Gauge"), Symbol("timelapse", "Time lapse"),
            Symbol("clock.arrow.circlepath", "Clock with circular arrow"),
        ]),
        Category(id: "cooking", title: String(localized: "Cooking"), symbols: [
            Symbol("fork.knife", "Fork and knife"), Symbol("cup.and.saucer", "Cup and saucer"), Symbol("mug", "Mug"),
            Symbol("frying.pan", "Frying pan"), Symbol("oven", "Oven"), Symbol("stove", "Stove"),
            Symbol("cooktop", "Cooktop"), Symbol("microwave", "Microwave"), Symbol("refrigerator", "Refrigerator"),
            Symbol("takeoutbag.and.cup.and.straw", "Takeout food"), Symbol("birthday.cake", "Birthday cake"),
            Symbol("carrot", "Carrot"), Symbol("fish", "Fish"), Symbol("leaf", "Leaf"), Symbol("flame", "Flame"),
            Symbol("wineglass", "Wine glass"), Symbol("waterbottle", "Water bottle"), Symbol("popcorn", "Popcorn"),
        ]),
        Category(id: "sport", title: String(localized: "Sport"), symbols: [
            Symbol("figure.run", "Jogging"), Symbol("figure.walk", "Walking"),
            Symbol("figure.strengthtraining.traditional", "Strength training"),
            Symbol("figure.core.training", "Core training"), Symbol("figure.yoga", "Yoga"),
            Symbol("figure.pool.swim", "Swimming"), Symbol("figure.outdoor.cycle", "Outdoor cycling"),
            Symbol("figure.boxing", "Boxing"), Symbol("figure.jumprope", "Jump rope"),
            Symbol("figure.hiking", "Hiking"), Symbol("figure.cooldown", "Cooling down"),
            Symbol("figure.highintensity.intervaltraining", "High-intensity interval training"),
            Symbol("figure.mind.and.body", "Meditation"), Symbol("figure.rower", "Rowing"),
            Symbol("figure.stairs", "Climbing stairs"), Symbol("figure.skiing.downhill", "Downhill skiing"),
            Symbol("dumbbell", "Dumbbell"), Symbol("sportscourt", "Sports field"),
            Symbol("soccerball", "Soccer ball"), Symbol("basketball", "Basketball"),
            Symbol("tennis.racket", "Tennis racket"), Symbol("bicycle", "Bicycle"), Symbol("heart", "Heart"),
            Symbol("bolt.heart", "Heart with lightning"),
        ]),
        Category(id: "work", title: String(localized: "Work"), symbols: [
            Symbol("briefcase", "Briefcase"), Symbol("laptopcomputer", "Laptop"),
            Symbol("desktopcomputer", "Desktop computer"), Symbol("keyboard", "Keyboard"), Symbol("phone", "Phone"),
            Symbol("envelope", "Envelope"), Symbol("doc.text", "Document"), Symbol("folder", "Folder"),
            Symbol("chart.bar", "Bar chart"), Symbol("person.2", "Two people"), Symbol("video", "Video camera"),
            Symbol("mic", "Microphone"), Symbol("paintbrush", "Paintbrush"), Symbol("hammer", "Hammer"),
            Symbol("wrench.and.screwdriver", "Tools"), Symbol("lightbulb", "Light bulb"),
            Symbol("checklist", "Checklist"), Symbol("list.bullet.clipboard", "Clipboard"),
        ]),
        Category(id: "study", title: String(localized: "Study"), symbols: [
            Symbol("book", "Book"), Symbol("books.vertical", "Books"), Symbol("graduationcap", "Graduation cap"),
            Symbol("pencil", "Pencil"), Symbol("highlighter", "Highlighter"),
            Symbol("brain.head.profile", "Head with brain"), Symbol("brain", "Brain"),
            Symbol("text.book.closed", "Textbook"), Symbol("character.book.closed", "Language book"),
            Symbol("globe", "Globe"), Symbol("function", "Math function"), Symbol("music.note", "Music note"),
            Symbol("pianokeys", "Piano keys"), Symbol("guitars", "Guitars"), Symbol("studentdesk", "School desk"),
        ]),
        Category(id: "rest", title: String(localized: "Sleep & Wellness"), symbols: [
            Symbol("bed.double", "Bed"), Symbol("moon", "Moon"), Symbol("moon.zzz", "Sleeping moon"),
            Symbol("zzz", "Sleep"), Symbol("sun.max", "Sun"), Symbol("sunrise", "Sunrise"),
            Symbol("sunset", "Sunset"), Symbol("powersleep", "Power nap"), Symbol("lungs", "Lungs"),
            Symbol("drop", "Water drop"), Symbol("pills", "Pills"), Symbol("cross.case", "First aid kit"),
            Symbol("wind", "Wind"), Symbol("sparkles", "Sparkles"), Symbol("eye", "Eye"),
        ]),
        Category(id: "home", title: String(localized: "Home & Life"), symbols: [
            Symbol("house", "House"), Symbol("washer", "Washing machine"), Symbol("dryer", "Dryer"),
            Symbol("sofa", "Sofa"), Symbol("shower", "Shower"), Symbol("bathtub", "Bathtub"), Symbol("tree", "Tree"),
            Symbol("pawprint", "Paw print"), Symbol("dog", "Dog"), Symbol("cat", "Cat"), Symbol("car", "Car"),
            Symbol("bus", "Bus"), Symbol("tram", "Tram"), Symbol("airplane", "Airplane"),
            Symbol("cart", "Shopping cart"), Symbol("bag", "Shopping bag"), Symbol("gift", "Gift"),
            Symbol("gamecontroller", "Game controller"), Symbol("tv", "Television"),
            Symbol("headphones", "Headphones"), Symbol("camera", "Camera"), Symbol("theatermasks", "Theater masks"),
            Symbol("party.popper", "Party popper"),
        ]),
        Category(id: "other", title: String(localized: "Other"), symbols: [
            Symbol("star", "Star"), Symbol("flag", "Flag"), Symbol("bolt", "Lightning bolt"),
            Symbol("target", "Target"), Symbol("scope", "Crosshairs"), Symbol("trophy", "Trophy"),
            Symbol("medal", "Medal"), Symbol("hare", "Hare"), Symbol("tortoise", "Tortoise"),
            Symbol("repeat", "Repeat arrows"), Symbol("arrow.triangle.2.circlepath", "Circular arrows"),
            Symbol("play.circle", "Play button"), Symbol("checkmark.circle", "Check mark"),
        ]),
    ]

    private var filtered: [Category] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return Self.categories }
        return Self.categories.compactMap { category in
            if category.title.localizedStandardContains(needle) { return category }
            let matches = category.symbols.filter {
                $0.label.localizedStandardContains(needle)
                    || $0.id.replacingOccurrences(of: ".", with: " ").localizedStandardContains(needle)
            }
            return matches.isEmpty ? nil : Category(id: category.id, title: category.title, symbols: matches)
        }
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                ForEach(filtered) { category in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(category.title)
                            .font(.headline)
                            .accessibilityAddTraits(.isHeader)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: cellSize), spacing: 10)], spacing: 10) {
                            ForEach(category.symbols) { symbol in
                                cell(symbol)
                            }
                        }
                    }
                }
            }
            .padding()
        }
        .overlay {
            if filtered.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .searchable(text: $query, prompt: Text("Search symbols"))
        .navigationTitle("Symbol")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func cell(_ symbol: Symbol) -> some View {
        let selected = symbol.id == selection
        return Button {
            selection = symbol.id
            dismiss()
        } label: {
            Image(systemName: symbol.id)
                .symbolRenderingMode(.hierarchical)
                .font(.title2)
                .foregroundStyle(selected ? Color.white : tint)
                .frame(width: cellSize, height: cellSize)
                .background(selected ? tint : tint.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: symbol.label))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
