import SwiftUI
import TargetsCore

/// How many marks of each kind there are. In the empty corner south-west of the country.
struct TargetsLegend: View {
    let layout: MarkerLayout
    let withoutPoint: Int
    @Environment(\.l10n) private var l10n

    var body: some View {
        let counts = Self.counts(layout)
        VStack(alignment: .leading, spacing: 3) {
            // The corner has room for four rows.
            HStack(alignment: .top, spacing: 12) {
                ForEach(Array(stride(from: 0, to: counts.count, by: 4)), id: \.self) { start in
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(counts[start..<min(start + 4, counts.count)], id: \.family) { item in
                            HStack(spacing: 6) {
                                MiniMark(kind: item.kind)
                                Text(verbatim: String(item.count)).font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(Color(Palette.ink))
                            }
                        }
                    }
                }
            }
            if withoutPoint > 0 {
                Text(verbatim: l10n("\(withoutPoint) more without a point")).font(.system(size: 12)).foregroundStyle(Color(Palette.dim))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(counts, withoutPoint, l10n))
        .accessibilityHidden(counts.isEmpty && withoutPoint == 0)
    }

    struct Count: Equatable { var family: TargetFamily; var kind: TargetKind; var count: Int }

    /// One mark is one report, so these are not numbers of aircraft.
    static func counts(_ layout: MarkerLayout) -> [Count] {
        TargetFamily.allCases.compactMap { family in
            let markers = layout.markers.filter { TargetFamily($0.kind) == family }
            guard let first = markers.first else { return nil }
            let kind: TargetKind = family == .missile ? .missile : first.kind
            return Count(family: family, kind: kind, count: markers.reduce(0) { $0 + $1.count })
        }
    }

    static func total(_ layout: MarkerLayout) -> Int { layout.markers.reduce(0) { $0 + $1.count } + layout.withoutPoint.count }

    static func spoken(_ counts: [Count], _ withoutPoint: Int, _ l10n: L10n) -> String {
        let parts = counts.map { l10n.count($0.count, $0.family) } + (withoutPoint > 0 ? [l10n("\(withoutPoint) more without an exact place")] : [])
        return l10n("Targets, approximate, data from NEPTUN: \(parts.joined(separator: ", "))")
    }
}

/// The type, like on the map.
struct MiniMark: View {
    let kind: TargetKind
    var size: CGFloat = 16

    var body: some View {
        if kind == .uav {
            Image(nsImage: MarkerPainter.strikeDrone(size: size)).frame(width: size, height: size).accessibilityHidden(true)
        } else {
            disc
        }
    }

    private var disc: some View {
        let fill = kind.isFast ? Palette.markerPaper : Palette.markerInk, ink = kind.isFast ? Palette.markerInk : Palette.markerPaper
        return Image(kind.icon).resizable().frame(width: size * 0.7, height: size * 0.7)
            .rotationEffect(kind == .missile || kind == .ballistic ? .degrees(45) : .zero)
            .foregroundStyle(Color(ink)).frame(width: size, height: size)
            .background(Color(fill), in: .circle).overlay(Circle().strokeBorder(Color(ink), lineWidth: 1.25))
            .accessibilityHidden(true)
    }
}

/// What is known about the mark under the pointer.
struct TargetCard: View {
    static let width: CGFloat = 226
    let kind: TargetKind
    let content: TargetCardContent
    /// The middle of the mark.
    let point: CGPoint

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 9) {
                MiniMark(kind: kind, size: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: content.title).font(.system(size: 13.5, weight: .semibold))
                    Text(verbatim: content.place).font(.system(size: 12)).foregroundStyle(Color(Palette.dim))
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            ForEach(content.rows, id: \.name) { row in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: row.name).foregroundStyle(Color(Palette.dim))
                    Spacer(minLength: 0)
                    Text(verbatim: row.value).fontWeight(.medium).multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 12)).monospacedDigit()
            }
            if let note = content.note { Text(verbatim: note).font(.system(size: 12)).foregroundStyle(Color(Palette.dim)) }
        }
        .foregroundStyle(Color(Palette.ink))
        .padding(.vertical, 11).padding(.horizontal, 13)
        .frame(width: Self.width)
        .background { RoundedRectangle(cornerRadius: 14).fill(Color(Palette.status)).shadow(color: .black.opacity(0.3), radius: 14, y: 8) }
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color(Palette.border)))
        .visualEffect { [point] view, geometry in
            let size = geometry.size, map = MapShapes.size
            let x = point.x > map.width / 2 ? point.x - 22 - size.width : point.x + 22
            return view.offset(x: min(max(x, 0), map.width - size.width), y: min(max(point.y - size.height / 2, 0), map.height - size.height))
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore).accessibilityLabel(content.spoken)
    }
}
