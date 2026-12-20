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
        let symbols: [String]
    }

    private static let categories: [Category] = [
        Category(id: "time", title: String(localized: "Time"), symbols: [
            "timer", "stopwatch", "alarm", "clock", "deskclock", "hourglass", "hourglass.bottomhalf.filled",
            "hourglass.tophalf.filled", "calendar", "calendar.badge.clock", "bell", "bell.badge", "metronome",
            "gauge.with.needle", "timelapse", "clock.arrow.circlepath",
        ]),
        Category(id: "cooking", title: String(localized: "Cooking"), symbols: [
            "fork.knife", "cup.and.saucer", "mug", "frying.pan", "oven", "stove", "cooktop", "microwave",
            "refrigerator", "takeoutbag.and.cup.and.straw", "birthday.cake", "carrot", "fish", "leaf", "flame",
            "wineglass", "waterbottle", "popcorn",
        ]),
        Category(id: "sport", title: String(localized: "Sport"), symbols: [
            "figure.run", "figure.walk", "figure.strengthtraining.traditional", "figure.core.training", "figure.yoga",
            "figure.pool.swim", "figure.outdoor.cycle", "figure.boxing", "figure.jumprope", "figure.hiking",
            "figure.cooldown", "figure.highintensity.intervaltraining", "figure.mind.and.body", "figure.rower",
            "figure.stairs", "figure.skiing.downhill", "dumbbell", "sportscourt", "soccerball", "basketball",
            "tennis.racket", "bicycle", "heart", "bolt.heart",
        ]),
        Category(id: "work", title: String(localized: "Work"), symbols: [
            "briefcase", "laptopcomputer", "desktopcomputer", "keyboard", "phone", "envelope", "doc.text", "folder",
            "chart.bar", "person.2", "video", "mic", "paintbrush", "hammer", "wrench.and.screwdriver", "lightbulb",
            "checklist", "list.bullet.clipboard",
        ]),
        Category(id: "study", title: String(localized: "Study"), symbols: [
            "book", "books.vertical", "graduationcap", "pencil", "highlighter", "brain.head.profile", "brain",
            "text.book.closed", "character.book.closed", "globe", "function", "music.note", "pianokeys", "guitars",
            "studentdesk",
        ]),
        Category(id: "rest", title: String(localized: "Sleep & Wellness"), symbols: [
            "bed.double", "moon", "moon.zzz", "zzz", "sun.max", "sunrise", "sunset", "powersleep", "lungs", "drop",
            "pills", "cross.case", "wind", "sparkles", "eye",
        ]),
        Category(id: "home", title: String(localized: "Home & Life"), symbols: [
            "house", "washer", "dryer", "sofa", "shower", "bathtub", "tree", "pawprint", "dog", "cat", "car", "bus",
            "tram", "airplane", "cart", "bag", "gift", "gamecontroller", "tv", "headphones", "camera",
            "theatermasks", "party.popper",
        ]),
        Category(id: "other", title: String(localized: "Other"), symbols: [
            "star", "flag", "bolt", "target", "scope", "trophy", "medal", "hare", "tortoise", "repeat",
            "arrow.triangle.2.circlepath", "play.circle", "checkmark.circle",
        ]),
    ]

    private var filtered: [Category] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !needle.isEmpty else { return Self.categories }
        return Self.categories.compactMap { category in
            if category.title.lowercased().contains(needle) { return category }
            let matches = category.symbols.filter { $0.replacingOccurrences(of: ".", with: " ").contains(needle) }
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
                            ForEach(category.symbols, id: \.self) { symbol in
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

    private func cell(_ symbol: String) -> some View {
        let selected = symbol == selection
        return Button {
            selection = symbol
            dismiss()
        } label: {
            Image(systemName: symbol)
                .symbolRenderingMode(.hierarchical)
                .font(.title2)
                .foregroundStyle(selected ? Color.white : tint)
                .frame(width: cellSize, height: cellSize)
                .background(selected ? tint : tint.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: symbol.replacingOccurrences(of: ".", with: " ")))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
